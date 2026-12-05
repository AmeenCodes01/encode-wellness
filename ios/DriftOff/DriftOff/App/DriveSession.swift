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
    var breakText = "Cafe 5 min ahead"
    var summary: DriveSummary?
    var answers: [AnswerSample] = []
    var history: [DriveRecord] = []
    var currentRecordId: UUID?

    static let servicesText = "Services ahead"
    static let placeholderStop = "Cafe 5 min ahead"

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
        if minutes >= 60 { return "Driving for \(minutes / 60) h \(minutes % 60) min" }
        return "Driving for \(minutes) min"
    }

    var navigatingTo: RestStop?

    func takeMeThere() {
        breaks += 1
        if let restStop {
            navigatingTo = restStop
        } else if let url = URL(string: "maps://?q=cafe") {
            UIApplication.shared.open(url)
        }
    }

    func announceNavigation(_ instruction: String) {
        if isRealtime {
            realtime?.say("(system) Navigation update. Tell the driver only this, in one short sentence: \(instruction).")
        } else {
            Task { await voice.speak(instruction) }
        }
    }

    func openInAppleMaps() {
        navigatingTo?.openDirections()
    }

    func arrivedAtStop() {
        navigatingTo = nil
        breakActive = false
        restOfferAt = nil
        if isRealtime {
            realtime?.say("(system) The driver arrived at the rest stop. Tell them to enjoy the break, stretch and get some fresh air, and that you'll be here when they continue.")
        }
    }

    private var demoTask: Task<Void, Never>?

    func demoBreak() {
        guard driveId != nil else { return }
        demoTask?.cancel()
        demoTask = Task {
            if isRealtime {
                await announceRestRealtime()
            } else {
                restStop = nil
                showBreak(nil)
                guard let location = await LocationProvider.shared.currentLocation(),
                      let stop = await RestStopFinder.nearest(to: location),
                      !Task.isCancelled, driveId != nil else { return }
                restStop = stop
                showBreak(stop)
            }
        }
    }

    func dismissSummary() {
        summary = nil
        isPresented = false
    }

    private func apply(_ turn: TurnResponse, answered: Bool, responseMs: Int) {
        if answered {
            questions += 1
            if responseMs > 0 {
                let minute = Date().timeIntervalSince(startedAt ?? Date()) / 60
                answers.append(AnswerSample(index: answers.count + 1, minute: minute, seconds: Double(responseMs) / 1000, alertness: turn.alertness))
            }
        }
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
            breakText = "\(stop.category.prefix(1).uppercased() + stop.category.dropFirst()) \(stop.etaMinutes) min ahead"
        } else {
            breakText = Self.placeholderStop
        }
    }

    private let voice = VoiceLoop()
    private let face = FaceAlertness()
    private var faceTask: Task<Void, Never>?
    private var realtime: RealtimeVoice?
    private var loopTask: Task<Void, Never>?
    private var lastRestOffer: Date?
    private var restOfferAt: Date?
    private var api: DriftOffAPI?
    private var reconnecting = false

    func start(api: DriftOffAPI) {
        guard loopTask == nil, driveId == nil else { return }
        self.api = api
        isPresented = true
        errorMessage = nil
        restStop = nil
        alertness = 1
        lastRestOffer = nil
        startedAt = Date()
        restOfferAt = nil
        navigatingTo = nil
        restStop = nil
        questions = 0
        checkIns = 0
        breaks = 0
        breakActive = false
        breakText = Self.placeholderStop
        summary = nil
        answers = []
        loopTask = Task { await begin(api: api) }
        face.start()  // no-op on phones without a TrueDepth camera
        faceTask = Task { await watchFace(api: api) }
    }

    func end(api: DriftOffAPI) async {
        loopTask?.cancel()
        loopTask = nil
        faceTask?.cancel()
        faceTask = nil
        face.stop()
        realtime?.onState = nil
        realtime?.onDriverSaid = nil
        realtime?.disconnect()
        realtime = nil
        voice.deactivateSession()
        demoTask?.cancel()
        demoTask = nil
        navigatingTo = nil
        restOfferAt = nil
        let elapsed = Date().timeIntervalSince(startedAt ?? Date()) / 60
        if driveId != nil {
            let record = DriveRecord(id: UUID(), endedAt: Date(), minutes: elapsed)
            history = DriveHistory.append(record)
            currentRecordId = record.id
        } else {
            history = DriveHistory.load()
            currentRecordId = nil
        }
        summary = DriveSummary(minutes: Int(elapsed.rounded()), breaks: breaks, checkIns: checkIns, questions: questions)
        if let driveId { try? await api.endDrive(driveId: driveId) }
        driveId = nil
        isRealtime = false
        phase = .idle
        currentLine = ""
        lastHeard = ""
        breakActive = false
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
            errorMessage = error.localizedDescription
            try? voice.activateSession()
            await say("I couldn't start the drive. Check the connection and try again.")
            phase = .idle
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
        case "speaking": phase = .speaking
        case "listening": phase = .listening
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
        if navigatingTo != nil, Self.isNavigationExit(text) {
            arrivedAtStop()
        } else if let offeredAt = restOfferAt {
            restOfferAt = nil
            if Date().timeIntervalSince(offeredAt) < 60, restStop != nil, Self.isYes(text) {
                realtime?.say("(system) The driver agreed. Say in one short sentence that the route is on screen and you'll read out the turns.")
                takeMeThere()
            }
        }
        do {
            let signals = await currentSignals()
            let turn = try await api.turn(driveId: driveId, userText: text, responseMs: responseMs, signals: signals)
            apply(turn, answered: !text.isEmpty, responseMs: responseMs)
            if turn.suggestRest, canOfferRest {
                lastRestOffer = Date()
                await announceRestRealtime()
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func announceRestRealtime() async {
        restStop = nil
        restOfferAt = nil
        showBreak(nil)
        guard let location = await LocationProvider.shared.currentLocation(),
              let stop = await RestStopFinder.nearest(to: location),
              driveId != nil else {
            realtime?.say("(system) Tell the driver they sound tired and should take a break at the next safe place to stop.")
            return
        }
        restStop = stop
        showBreak(stop)
        let minutes = stop.etaMinutes == 1 ? "1 minute" : "\(stop.etaMinutes) minutes"
        realtime?.say("(system) Tell the driver: there is a \(stop.category), \(stop.name), \(minutes) ahead, suggest a break. Ask if they want directions.")
        restOfferAt = Date()
    }

    private func runTextLoop(api: DriftOffAPI, driveId: String, firstLine: String) async {
        do {
            try voice.activateSession()
        } catch {
            errorMessage = error.localizedDescription
        }
        var line = firstLine
        var failures = 0
        while !Task.isCancelled {
            while navigatingTo != nil, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
            }
            await say(line)
            guard !Task.isCancelled else { break }
            phase = .listening
            let heard = await voice.listen()
            lastHeard = heard.text
            guard !Task.isCancelled else { break }
            phase = .thinking
            do {
                let signals = await currentSignals()
                let turn = try await api.turn(driveId: driveId, userText: heard.text, responseMs: heard.responseMs, signals: signals)
                failures = 0
                apply(turn, answered: !heard.text.isEmpty, responseMs: heard.responseMs)
                if turn.suggestRest, canOfferRest {
                    await offerRestSpoken()
                }
                line = turn.reply.isEmpty ? "Tell me more." : turn.reply
            } catch {
                failures += 1
                errorMessage = error.localizedDescription
                if failures >= 3 {
                    await say("I lost the connection. Drive safely, and stop if you feel tired.")
                    break
                }
                line = "Sorry, I missed that. Can you say it again?"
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
                apply(turn, answered: false, responseMs: 0)
                guard turn.suggestRest, canOfferRest else { continue }
                if isRealtime {
                    lastRestOffer = Date()
                    await announceRestRealtime()
                } else {
                    restStop = nil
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
        restStop = nil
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
            await say("Great. The route is on your screen now.")
            breaks += 1
            navigatingTo = stop
        } else {
            await say("Okay. Let's keep going, but please stop if you feel sleepy.")
        }
    }

    private func say(_ text: String) async {
        currentLine = text
        phase = .speaking
        await voice.speak(text)
    }

    private static let negations: Set<String> = ["no", "nope", "nah", "not", "dont", "don", "later", "keep", "continue"]

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .split(whereSeparator: { !$0.isLetter }).map(String.init))
    }

    static func isYes(_ text: String) -> Bool {
        let words = words(text)
        return !words.isDisjoint(with: ["yes", "yeah", "yep", "sure", "ok", "okay", "please", "alright"])
            && words.isDisjoint(with: negations)
    }

    static func isNavigationExit(_ text: String) -> Bool {
        let words = words(text)
        return !words.isDisjoint(with: ["arrived", "cancel", "here"]) || (words.contains("stop") && words.contains("navigation"))
    }

    static func isNo(_ text: String) -> Bool {
        !words(text).isDisjoint(with: negations)
    }
}
