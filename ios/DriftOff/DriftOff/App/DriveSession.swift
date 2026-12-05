import Foundation
import Observation
import UIKit

@MainActor
@Observable
final class DriveSession {
    enum Phase: String {
        case idle, starting, speaking, listening, thinking, offeringRest
    }

    var isPresented = false
    var phase: Phase = .idle
    var driveId: String?
    var isRealtime = false
    var currentLine = ""
    var lastHeard = ""
    var alertness: Double = 1
    var restStop: RestStop?
    var errorMessage: String?

    var restOfferCooldown: TimeInterval = 10 * 60
    var startedAt: Date?
    var questions = 0
    var checkIns = 0
    var breaks = 0
    var breakActive = false
    var breakText = DriveSession.placeholderStop
    var summary: DriveSummary?
    var microsleeps = 0
    var notice: DriveNotice?
    private var checkingIn = false

    /// Seconds of silence after the AI finishes before the driver counts as not answering.
    var silenceTimeout: TimeInterval = 12

    static let servicesText = "Services ahead"
    static let placeholderStop = "Next safe place"  // shown when Maps finds nothing; never invent a stop

    var displayState: DriveDisplayState {
        if breakActive { return .takeABreak(stopText: breakText) }
        return alertness >= 0.6 ? .good(servicesText: Self.servicesText) : .checkIn(servicesText: Self.servicesText)
    }

    var micOn: Bool { phase != .idle }

    var spokenLine: String {
        switch phase {
        case .starting: return "Connecting your co-driver…"
        case .speaking: return isRealtime ? "Speaking…" : currentLine
        case .listening: return "Listening…"
        case .thinking: return "Thinking…"
        case .offeringRest: return "Finding a stop nearby…"
        case .idle: return errorMessage ?? "Paused"
        }
    }

    func elapsedText(at date: Date) -> String {
        let minutes = Int(date.timeIntervalSince(startedAt ?? date) / 60)
        if minutes >= 60 { return "Driving · \(minutes / 60) h \(minutes % 60) min" }
        return "Driving · \(minutes) min"
    }

    func takeMeThere() {
        breaks += 1
        realtime?.note("(system) The driver accepted the break and is navigating to the stop. Keep the quick questions going until they arrive, and congratulate them when they've stopped.")
        if let restStop {
            restStop.openDirections()
        } else if let url = URL(string: "maps://?q=cafe") {
            UIApplication.shared.open(url)
        }
    }

    func dismissSummary() {
        summary = nil
        isPresented = false
    }

    private func apply(_ turn: TurnResponse, answered: Bool) {
        if answered { questions += 1 }
        let wasGood = alertness >= 0.6
        alertness = turn.alertness
        if turn.alertness >= 0.6 {
            breakActive = false
        } else if wasGood && !breakActive && !turn.suggestRest {
            checkIns += 1
        }
    }

    private func showBreak(_ stop: RestStop?) {
        breakActive = true
        if let stop {
            breakText = "\(stop.category.prefix(1).uppercased() + stop.category.dropFirst()) · \(stop.etaMinutes) min ahead"
        } else {
            breakText = Self.placeholderStop
        }
    }

    private let voice = VoiceLoop()
    private let face = FaceAlertness()
    private var faceTask: Task<Void, Never>?
    private let alerts = AlertSpeaker()
    private var silenceTask: Task<Void, Never>?
    private var silentMisses = 0
    private var microsleepTimes: [Date] = []
    private var lastWakeAlarm: Date?
    private var realtime: RealtimeVoice?
    private var loopTask: Task<Void, Never>?
    private var lastRestOffer: Date?
    private var api: DriftOffAPI?
    private var reconnecting = false

    /// Automatic check-in: "Hey, are you driving and feeling sleepy?" Returns true only on a yes.
    /// On no / "shut up" / "I'm on a train" it says nothing more and stays quiet for 2 hours.
    func askCheckIn() async -> Bool {
        guard driveId == nil, loopTask == nil, !checkingIn, !DriveLauncher.isSnoozed else { return false }
        checkingIn = true
        defer { checkingIn = false }
        do { try voice.activateSession() } catch { return false }
        let prompts = ["Hey, are you driving and feeling sleepy?", "Are you driving and sleepy? Just say yes or no."]
        for prompt in prompts {
            await voice.speak(prompt)
            let heard = await voice.listen()
            switch CheckInAnswer.classify(heard.text) {
            case .yes:
                return true
            case .no:
                DriveLauncher.snooze(hours: 2)
                voice.deactivateSession()
                return false
            case .unclear:
                continue  // ask once more
            }
        }
        DriveLauncher.snooze(hours: 0.5)  // no clear answer twice: probably not driving or phone in a pocket
        voice.deactivateSession()
        return false
    }

    /// "I'm a passenger" on an auto-started drive: end it quietly and don't check in again for 2 hours.
    func passenger(api: DriftOffAPI) async {
        DriveLauncher.snooze(hours: 2)
        await end(api: api)
        dismissSummary()
    }

    func start(api: DriftOffAPI, autoStarted: Bool = false) {
        guard loopTask == nil, driveId == nil else { return }
        self.api = api
        notice = autoStarted ? .autoStarted : nil
        isPresented = true
        errorMessage = nil
        restStop = nil
        alertness = 1
        lastRestOffer = nil
        startedAt = Date()
        questions = 0
        checkIns = 0
        breaks = 0
        breakActive = false
        breakText = Self.placeholderStop
        summary = nil
        microsleeps = 0
        microsleepTimes = []
        silentMisses = 0
        lastWakeAlarm = nil
        loopTask = Task { await begin(api: api) }
        face.onMicrosleep = { [weak self] in Task { @MainActor in await self?.handleMicrosleep() } }
        face.start()  // no-op on phones without a TrueDepth camera
        faceTask = Task { await watchFace(api: api) }
    }

    func end(api: DriftOffAPI) async {
        loopTask?.cancel()
        loopTask = nil
        faceTask?.cancel()
        faceTask = nil
        face.onMicrosleep = nil
        face.stop()
        cancelSilenceWatch()
        realtime?.onState = nil
        realtime?.onDriverSaid = nil
        realtime?.onDriverStartedSpeaking = nil
        realtime?.disconnect()
        realtime = nil
        voice.deactivateSession()
        let minutes = Int((Date().timeIntervalSince(startedAt ?? Date()) / 60).rounded())
        summary = DriveSummary(minutes: minutes, breaks: breaks, checkIns: checkIns, questions: questions)
        if let driveId { try? await api.endDrive(driveId: driveId) }
        driveId = nil
        isRealtime = false
        phase = .idle
        currentLine = ""
        lastHeard = ""
        breakActive = false
        notice = nil
    }

    private func begin(api: DriftOffAPI) async {
        phase = .starting
        do {
            let baseline = await HealthService.shared.baseline()
            let started = try await api.startDrive(baseline: baseline)
            driveId = started.driveId
            if let session = started.realtime, await connectRealtime(session) {
                loopTask = nil
                return
            }
            let opener = started.firstQuestion.isEmpty ? "Hi! Let's keep you sharp. What's the best thing that happened to you this week?" : started.firstQuestion
            await runTextLoop(api: api, driveId: started.driveId, firstLine: opener)
        } catch is CancellationError {
        } catch {
            // Can't start online: run the drive offline (camera, alarms, built-in questions); the loop keeps retrying.
            errorMessage = error.localizedDescription
            driveId = "offline"
            await runTextLoop(api: api, driveId: "offline", firstLine: "No signal, so I'll keep you company offline. " + OfflineQuiz.next())
        }
    }

    private func connectRealtime(_ session: Realtime) async -> Bool {
        let voice = RealtimeVoice()
        voice.onState = { [weak self] state in
            Task { @MainActor in self?.handleRealtimeState(state) }
        }
        voice.onDriverSaid = { [weak self] text, ms in
            Task { @MainActor in await self?.handleDriverSaid(text, responseMs: ms) }
        }
        voice.onDriverStartedSpeaking = { [weak self] in
            Task { @MainActor in self?.cancelSilenceWatch() }
        }
        do {
            try await voice.connect(clientSecret: session.clientSecret)
            realtime = voice
            isRealtime = true
            currentLine = "Your co-driver is on"
            return true
        } catch {
            voice.disconnect()
            errorMessage = "\(error)"
            return false
        }
    }

    private func handleRealtimeState(_ state: String) {
        switch state {
        case "connecting": phase = .starting
        case "speaking":
            phase = .speaking
            cancelSilenceWatch()
        case "listening":
            phase = .listening
            startSilenceWatch()
        case "ended": break
        default:
            if state.hasPrefix("error") {
                errorMessage = state
                if state.contains("connection lost") { Task { await reconnect() } }
            }
        }
    }

    private func reconnect() async {
        guard !reconnecting, let api, let driveId, realtime != nil else { return }
        reconnecting = true
        defer { reconnecting = false }
        realtime?.onState = nil
        realtime?.disconnect()
        realtime = nil
        if let session = try? await api.realtimeToken(driveId: driveId), await connectRealtime(session) { return }
        isRealtime = false
        loopTask = Task { await runTextLoop(api: api, driveId: driveId, firstLine: "We lost the live voice. Let's keep going. What's on your mind right now?") }
    }

    private func handleDriverSaid(_ text: String, responseMs: Int) async {
        guard let api, let driveId else { return }
        lastHeard = text
        if !text.isEmpty { silentMisses = 0 }
        do {
            let signals = await currentSignals()
            let turn = try await api.turn(driveId: driveId, userText: text, responseMs: responseMs, signals: signals)
            apply(turn, answered: !text.isEmpty)
            if turn.suggestRest, canOfferRest {
                lastRestOffer = Date()
                await announceRestRealtime()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The app itself speaks the break message (exact words, real stop from Maps), then the AI follows up.
    private func announceRestRealtime() async {
        showBreak(nil)
        var line = "Time for a break. Please stop at the next safe place."
        if let location = await LocationProvider.shared.currentLocation(),
           let stop = await RestStopFinder.nearest(to: location) {
            restStop = stop
            showBreak(stop)
            let minutes = stop.etaMinutes == 1 ? "1 minute" : "\(stop.etaMinutes) minutes"
            line = "Time for a break. There's a \(stop.category), \(stop.name), \(minutes) ahead."
        }
        // Conversation items stay in the AI's context, so this changes its behaviour for the rest of the drive.
        await criticalAlert(line, followUp: "(system) The app has told the driver to stop for a break: \"\(line)\" From now on: keep the quiz going with quick, easy questions so they stay awake until they get there, and after every answer or two remind them about the stop and ask whether they've pulled over yet. Never talk them out of stopping. Don't change the place or the distance.")
    }

    // MARK: Safety alerts (decided and spoken by the app, not the AI)

    /// Stop the AI, speak `text` word for word with the on-device voice, then let the AI continue.
    private func criticalAlert(_ text: String, followUp: String? = nil) async {
        cancelSilenceWatch()
        realtime?.interrupt()
        realtime?.setMicMuted(true)  // the AI must not hear the alert and answer it
        currentLine = text
        await alerts.speak(text)
        realtime?.setMicMuted(false)
        if let followUp { realtime?.say(followUp) } else { startSilenceWatch() }
    }

    /// Eyes shut > 1.5 s: wake the driver now, then score it. Two within 5 minutes means take a break.
    private func handleMicrosleep() async {
        guard driveId != nil else { return }
        if let lastWakeAlarm, Date().timeIntervalSince(lastWakeAlarm) < 10 { return }
        lastWakeAlarm = Date()
        microsleeps += 1
        microsleepTimes = microsleepTimes.filter { Date().timeIntervalSince($0) < 5 * 60 } + [Date()]
        alertness = min(alertness, 0.5)  // show Check-in straight away; the backend score follows
        if microsleepTimes.count >= 2 {
            await takeBreakNow()
        } else {
            await criticalAlert("Hey! Eyes open! Are you okay?",
                                followUp: "(system) The driver's eyes just closed for a few seconds. Check on them warmly and ask a very quick, easy question.")
        }
        await sendSignalsNow()
    }

    /// Break flow that doesn't wait for the backend (microsleeps, repeated silence).
    private func takeBreakNow() async {
        lastRestOffer = Date()
        if isRealtime {
            await announceRestRealtime()
        } else {
            showBreak(nil)
            await alerts.speak("You seem very tired. Please stop at the next safe place.")
        }
    }

    private func sendSignalsNow() async {
        guard let api, let driveId else { return }
        if let turn = try? await api.signals(driveId: driveId, signals: await currentSignals()) {
            apply(turn, answered: false)
        }
    }

    // MARK: Silence watchdog (live voice only; the text loop has its own answer timeout)

    private func startSilenceWatch() {
        guard isRealtime, driveId != nil, !alerts.isSpeaking else { return }
        silenceTask?.cancel()
        let timeout = silenceTimeout
        silenceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled else { return }
            await self?.handleSilence()
        }
    }

    private func cancelSilenceWatch() {
        silenceTask?.cancel()
        silenceTask = nil
    }

    /// No answer after the AI asked something: score it as a missed answer and escalate.
    private func handleSilence() async {
        guard let api, let driveId else { return }
        silentMisses += 1
        if let turn = try? await api.turn(driveId: driveId, userText: "", responseMs: Int(silenceTimeout * 1000),
                                          signals: await currentSignals()) {
            apply(turn, answered: false)
        }
        if silentMisses >= 2, canOfferRest {
            silentMisses = 0
            await takeBreakNow()
        } else {
            await criticalAlert("Hey! Are you still with me?",
                                followUp: "(system) The driver didn't answer. Ask them a very quick, easy question to check they're awake.")
        }
    }

    private func runTextLoop(api: DriftOffAPI, driveId: String, firstLine: String) async {
        do {
            try voice.activateSession()
        } catch {
            errorMessage = error.localizedDescription
        }
        var line = firstLine
        var driveId = driveId
        var failures = driveId == "offline" ? 1 : 0  // offline intro already said
        while !Task.isCancelled {
            await say(line)
            guard !Task.isCancelled else { break }
            phase = .listening
            let heard = await voice.listen()
            lastHeard = heard.text
            guard !Task.isCancelled else { break }
            phase = .thinking
            do {
                if driveId == "offline" {
                    // Poll for network once per question: try to start the drive for real.
                    let started = try await api.startDrive(baseline: await HealthService.shared.baseline())
                    driveId = started.driveId
                    self.driveId = started.driveId
                    failures = 0
                    if let session = started.realtime {
                        voice.deactivateSession()
                        if await connectRealtime(session) {
                            loopTask = nil
                            return
                        }
                        try? voice.activateSession()
                    }
                    line = "We're back online. " + (started.firstQuestion.isEmpty ? "What's on your mind right now?" : started.firstQuestion)
                    continue
                }
                let signals = await currentSignals()
                let turn = try await api.turn(driveId: driveId, userText: heard.text, responseMs: heard.responseMs, signals: signals)
                failures = 0
                apply(turn, answered: !heard.text.isEmpty)
                if turn.suggestRest, canOfferRest {
                    await offerRestSpoken()
                }
                line = turn.reply.isEmpty ? "Tell me more." : turn.reply
            } catch let error where driveId != "offline" && !(error is URLError) {
                // Server error (e.g. drive lost after a restart): original behaviour, give up after 3.
                failures += 1
                errorMessage = error.localizedDescription
                if failures >= 3 {
                    await say("I lost the connection. Drive safely, and stop if you feel tired.")
                    break
                }
                line = "Sorry, I missed that. Can you say it again?"
            } catch {
                // No network: keep the driver engaged with built-in questions and score on the phone.
                failures += 1
                errorMessage = error.localizedDescription
                let answered = !heard.text.isEmpty
                if answered { questions += 1 }
                let score: Double = answered ? (heard.responseMs < 4000 ? 1 : 0.6) : 0
                alertness = (0.6 * alertness + 0.4 * score)
                if alertness < 0.4, canOfferRest {
                    lastRestOffer = Date()
                    showBreak(nil)
                    await alerts.speak("You seem tired. Please stop at the next safe place.")
                }
                line = (failures == 1 ? "No signal, so I'll keep you company offline. " : OfflineQuiz.react(answered: answered) + " ")
                    + OfflineQuiz.next()
            }
        }
        if !Task.isCancelled { phase = .idle }
    }

    /// Watch data plus the camera's last-60-second summary (camera fields stay nil if it isn't running).
    private func currentSignals() async -> Signals {
        var signals = await HealthService.shared.current()
        if let f = face.snapshot() {
            signals.perclos = f.perclos
            signals.longBlinks = f.longBlinks
            signals.yawns = f.yawns
        }
        return signals
    }

    /// Every 15 s, send the camera summary so alertness moves even while the driver is quiet.
    private func watchFace(api: DriftOffAPI) async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(15))
            guard !Task.isCancelled, let driveId, face.snapshot() != nil else { continue }
            do {
                let turn = try await api.signals(driveId: driveId, signals: await currentSignals())
                apply(turn, answered: false)
                guard turn.suggestRest, canOfferRest else { continue }
                if isRealtime {
                    lastRestOffer = Date()
                    await announceRestRealtime()
                } else {
                    showBreak(nil)  // the text loop speaks the offer on its next turn
                }
            } catch {
                // a missed camera update is harmless; the next one comes in 15 s
            }
        }
    }

    private var canOfferRest: Bool {
        guard let lastRestOffer else { return true }
        return Date().timeIntervalSince(lastRestOffer) > restOfferCooldown
    }

    private func offerRestSpoken() async {
        lastRestOffer = Date()
        phase = .offeringRest
        showBreak(nil)
        guard let location = await LocationProvider.shared.currentLocation(),
              let stop = await RestStopFinder.nearest(to: location) else {
            await say("You sound tired. Please take a break at the next safe place.")
            return
        }
        restStop = stop
        showBreak(stop)
        let minutes = stop.etaMinutes == 1 ? "1 minute" : "\(stop.etaMinutes) minutes"
        await say("There's a \(stop.category), \(stop.name), \(minutes) ahead. Want to stop there?")
        phase = .listening
        let answer = await voice.listen()
        if Self.isYes(answer.text) {
            await say("Great. Opening directions now.")
            takeMeThere()
        } else {
            await say("Okay. Let's keep going, but please stop if you feel sleepy.")
        }
    }

    private func say(_ text: String) async {
        currentLine = text
        phase = .speaking
        await voice.speak(text)
    }

    static func isYes(_ text: String) -> Bool {
        let words = Set(text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
        return !words.isDisjoint(with: ["yes", "yeah", "yep", "sure", "ok", "okay", "please", "alright", "stop"])
            && !words.contains("no")
    }
}
