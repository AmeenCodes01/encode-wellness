// RealtimeVoice.swift: live AI voice for DrowsyGuard (OpenAI Realtime over WebRTC).
//
// Setup (once):
//   1. Xcode > File > Add Package Dependencies > https://github.com/stasel/WebRTC  (add "WebRTC" to the app target)
//   2. Info.plist: NSMicrophoneUsageDescription = "Your co-driver needs to hear you."
//
// Use (e.g. in your drive view model):
//   let voice = RealtimeVoice()
//   voice.onState = { state in ... }                       // "connecting" | "speaking" | "listening" | "ended" | "error: …"
//   voice.onDriverSaid = { text, responseMs in
//       // POST /drives/{id}/turn  {userText: text, responseMs: responseMs, signals: {...}}
//       // if suggestRest == true -> voice.say("(system) Tell the driver there is a cafe 5 minutes ahead, suggest a break.")
//   }
//   try await voice.connect(clientSecret: drive.realtime.clientSecret)   // from POST /drives
//   ...
//   voice.disconnect()                                     // on End Drive, then POST /drives/{id}/end
//
// Not compiled here (no Xcode on this machine). If an API name differs in your WebRTC version, fix that line only.

import AVFoundation
import Foundation
import WebRTC

final class RealtimeVoice: NSObject {
    var onState: ((String) -> Void)?
    var onDriverSaid: ((_ text: String, _ responseMs: Int) -> Void)?
    var onDriverStartedSpeaking: (() -> Void)?  // main queue; used by the silence watchdog

    private static let factory: RTCPeerConnectionFactory = {
        RTCInitializeSSL()
        return RTCPeerConnectionFactory(encoderFactory: RTCDefaultVideoEncoderFactory(),
                                        decoderFactory: RTCDefaultVideoDecoderFactory())
    }()

    private var pc: RTCPeerConnection?
    private var events: RTCDataChannel?
    private var mic: RTCAudioTrack?
    private var aiFinishedAt: Date?     // when the AI stopped talking
    private var driverStartedAt: Date?  // when the driver started talking

    // MARK: connect / disconnect

    func connect(clientSecret: String) async throws {
        emit("connecting")
        try configureAudioSession()

        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        guard let pc = Self.factory.peerConnection(with: config, constraints: constraints, delegate: self) else {
            throw VoiceError.setup("could not create peer connection")
        }
        self.pc = pc

        // Mic up. The AI's audio comes back on a remote track that WebRTC plays automatically.
        let mic = Self.factory.audioTrack(with: Self.factory.audioSource(with: constraints), trackId: "mic")
        pc.add(mic, streamIds: ["drowsyguard"])
        self.mic = mic

        // JSON events (transcripts, speaking state) travel on this channel. The name is what OpenAI expects.
        events = pc.dataChannel(forLabel: "oai-events", configuration: RTCDataChannelConfiguration())
        events?.delegate = self

        let offer = try await pc.offer(for: constraints)
        try await pc.setLocalDescription(offer)

        var req = URLRequest(url: URL(string: "https://api.openai.com/v1/realtime/calls")!)
        req.httpMethod = "POST"
        req.setValue("Bearer \(clientSecret)", forHTTPHeaderField: "Authorization")
        req.setValue("application/sdp", forHTTPHeaderField: "Content-Type")
        req.httpBody = Data(offer.sdp.utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw VoiceError.setup("OpenAI returned \(status): \(String(decoding: data, as: UTF8.self))")
        }
        try await pc.setRemoteDescription(RTCSessionDescription(type: .answer, sdp: String(decoding: data, as: UTF8.self)))
    }

    func disconnect() {
        events?.close()
        pc?.close()
        events = nil
        pc = nil
        mic = nil
        emit("ended")
    }

    /// Make the AI say something now (e.g. a rest-stop suggestion). The backend already set the persona.
    func say(_ instruction: String) {
        send(["type": "conversation.item.create",
              "item": ["type": "message", "role": "user",
                       "content": [["type": "input_text", "text": instruction]]]])
        send(["type": "response.create"])
    }

    /// Give the AI context without making it reply (e.g. "the app just warned the driver").
    func note(_ text: String) {
        send(["type": "conversation.item.create",
              "item": ["type": "message", "role": "user",
                       "content": [["type": "input_text", "text": text]]]])
    }

    /// Stop the AI mid-sentence so a safety alert can play.
    func interrupt() {
        send(["type": "response.cancel"])
        send(["type": "output_audio_buffer.clear"])  // WebRTC: drop audio already queued for playback
    }

    /// Mute the mic while the app speaks an alert, so the AI doesn't hear and answer it.
    func setMicMuted(_ muted: Bool) {
        mic?.isEnabled = !muted
    }

    // MARK: helpers

    private func configureAudioSession() throws {
        let config = RTCAudioSessionConfiguration.webRTC()
        config.category = AVAudioSession.Category.playAndRecord.rawValue
        config.categoryOptions = [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        config.mode = AVAudioSession.Mode.videoChat.rawValue
        RTCAudioSessionConfiguration.setWebRTC(config)

        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try session.setConfiguration(config)
        try session.setActive(true)
        Self.routeToSpeakerIfNeeded()
    }

    static func routeToSpeakerIfNeeded() {
        let session = RTCAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs.map(\.portType)
        guard outputs.isEmpty || outputs.contains(.builtInReceiver) else { return }
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.overrideOutputAudioPort(.speaker)
    }

    private func send(_ event: [String: Any]) {
        guard let events, events.readyState == .open,
              let data = try? JSONSerialization.data(withJSONObject: event) else { return }
        events.sendData(RTCDataBuffer(data: data, isBinary: false))
    }

    private func emit(_ state: String) {
        DispatchQueue.main.async { self.onState?(state) }
    }

    private func handle(_ event: [String: Any]) {
        switch event["type"] as? String {
        case "output_audio_buffer.started", "response.created":
            emit("speaking")
        case "output_audio_buffer.stopped", "response.done":
            aiFinishedAt = Date()
            emit("listening")
        case "input_audio_buffer.speech_started":
            driverStartedAt = Date()
            DispatchQueue.main.async { self.onDriverStartedSpeaking?() }
        case "conversation.item.input_audio_transcription.completed":
            let text = (event["transcript"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var ms = 0
            if let a = aiFinishedAt, let d = driverStartedAt { ms = max(0, Int(d.timeIntervalSince(a) * 1000)) }
            DispatchQueue.main.async { self.onDriverSaid?(text, ms) }
        case "error":
            emit("error: \((event["error"] as? [String: Any])?["message"] as? String ?? "unknown")")
        default:
            break
        }
    }

    enum VoiceError: Error { case setup(String) }
}

// MARK: - Data channel

extension RealtimeVoice: RTCDataChannelDelegate {
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .open {
            send(["type": "session.update",
                  "session": ["type": "realtime",
                              "audio": ["input": [
                                  "noise_reduction": ["type": "far_field"],
                                  "turn_detection": ["type": "server_vad",
                                                     "threshold": 0.75,
                                                     "prefix_padding_ms": 300,
                                                     "silence_duration_ms": 800,
                                                     "create_response": true,
                                                     "interrupt_response": false]]]]])
            send(["type": "response.create"])  // AI greets the driver and asks the first question
        }
    }

    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        guard let event = try? JSONSerialization.jsonObject(with: buffer.data) as? [String: Any] else { return }
        handle(event)
    }
}

// MARK: - Peer connection (only the state change matters here)

extension RealtimeVoice: RTCPeerConnectionDelegate {
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        if newState == .connected || newState == .completed {
            DispatchQueue.main.async { Self.routeToSpeakerIfNeeded() }
        }
        if newState == .failed || newState == .disconnected {
            emit("error: connection lost")  // call POST /drives/{id}/realtime-token and connect() again
        }
    }
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) {}
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        if let track = rtpReceiver.track as? RTCAudioTrack {
            track.source.volume = 3
        }
        DispatchQueue.main.async { Self.routeToSpeakerIfNeeded() }
    }
}
