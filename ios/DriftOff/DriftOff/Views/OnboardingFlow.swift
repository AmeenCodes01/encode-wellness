import SwiftUI
import UIKit

enum PickerTarget: String, Identifiable {
    case friends, emergency
    var id: String { rawValue }
}

enum Topics {
    static let all = ["Football", "Music", "Movies", "Tech", "History", "Science", "Travel", "Food",
                      "Gaming", "Geography", "Tennis", "Cricket", "Formula 1", "Podcasts", "Books", "Art"]

    static let aiPrompt = "Based on what you know about me, list 8 topics I enjoy talking about. Reply with only the topics, separated by commas."

    static func parse(_ reply: String) -> [String] {
        reply.split(whereSeparator: { ",\n;•".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "-*0123456789."))) }
            .filter { !$0.isEmpty && $0.count <= 30 }
    }
}

struct OnboardingFlow: View {
    @Environment(AppModel.self) private var app
    var onFinish: () -> Void

    @AppStorage("language") private var language = "English (UK)"
    @AppStorage("textSizeIndex") private var textSizeIndex = 0
    @State private var step = 1
    @State private var source: InterestSource? = .ownInput
    @State private var pastedReply = ""
    @State private var selected: Set<String> = []
    @State private var people: [PersonRow] = []
    @State private var emergency: PersonRow?
    @State private var picker: PickerTarget?
    @State private var micOn = false
    @State private var healthOn = false
    @State private var locationOn = false
    @State private var notificationsOn = false
    @State private var working = false
    @State private var invite: InviteMessage?

    var body: some View {
        @Bindable var app = app
        Group {
            switch step {
            case 1:
                LanguageView(selected: $language) { step = 2 }
            case 2:
                TextSizeView(size: textSize, onBack: { step = 1 }, onContinue: { step = 3 })
            case 3:
                AboutYouView(name: $app.profile.name, phone: $app.profile.phone, onBack: { step = 2 }, onContinue: { step = 4 })
            case 4:
                InterestsView(source: $source, promptText: Topics.aiPrompt, pastedReply: $pastedReply,
                              allTopics: topicChoices, selected: $selected, isVoiceListening: false,
                              onCopyPrompt: { UIPasteboard.general.string = Topics.aiPrompt },
                              onVoiceTapped: {}, onBack: { step = 3 }, onContinue: { step = 5 }, showsVoice: false)
            case 5:
                PeopleView(picked: people, emergencyContact: emergency,
                           onAddFriends: { picker = .friends }, onChooseEmergency: { picker = .emergency },
                           onBack: { step = 4 }, onContinue: { step = 6 })
            default:
                ChoicesView(micOn: $micOn, healthOn: $healthOn, locationOn: $locationOn, notificationsOn: $notificationsOn,
                            onBack: { step = 5 }, onFinish: { Task { await finish() } })
                    .overlay(alignment: .bottom) { finishOverlay }
            }
        }
        .dynamicTypeSize(DG.textSizes[min(textSizeIndex, DG.textSizes.count - 1)].1)
        .sheet(item: $picker) { target in
            ContactPicker { contacts in add(contacts, to: target) }
        }
        .sheet(item: $invite, onDismiss: onFinish) { message in
            MessageComposer(recipients: message.recipients, body: message.body(from: app.profile.name)) { _ in
                invite = nil
            }
            .ignoresSafeArea()
        }
        .onChange(of: pastedReply) {
            selected.formUnion(Topics.parse(pastedReply))
        }
        .onChange(of: micOn) {
            guard micOn else { return }
            Task { micOn = await VoiceLoop.requestPermissions() }
        }
        .onChange(of: healthOn) {
            guard healthOn else { return }
            Task { await HealthService.shared.requestAuthorization() }
        }
        .onChange(of: locationOn) {
            guard locationOn else { return }
            LocationProvider.shared.requestAuthorization()
        }
        .onAppear {
            selected = Set(app.profile.topics)
        }
    }

    @ViewBuilder private var finishOverlay: some View {
        if working {
            ProgressView().tint(DG.accent).padding(.bottom, 110)
        } else if let error = app.errorMessage {
            ErrorBanner(message: error) { Task { await finish() } }
                .padding(.horizontal, DG.pad).padding(.bottom, 100)
        }
    }

    private var topicChoices: [String] {
        let extra = Topics.parse(pastedReply).filter { !Topics.all.contains($0) }
        let custom = selected.filter { !Topics.all.contains($0) && !extra.contains($0) }.sorted()
        return extra + custom + Topics.all
    }

    private var textSize: Binding<DynamicTypeSize> {
        Binding(
            get: { DG.textSizes[min(textSizeIndex, DG.textSizes.count - 1)].1 },
            set: { value in textSizeIndex = DG.textSizes.firstIndex(where: { $0.1 == value }) ?? 0 }
        )
    }

    private func add(_ contacts: [PickedContact], to target: PickerTarget) {
        switch target {
        case .friends:
            let known = Set(people.map(\.phone))
            people += contacts.filter { !known.contains($0.phoneNumber) }
                .map { PersonRow(name: $0.name, phone: $0.phoneNumber, onApp: false) }
        case .emergency:
            guard let first = contacts.first else { return }
            emergency = PersonRow(name: first.name, phone: first.phoneNumber, onApp: false)
        }
    }

    private func finish() async {
        working = true
        defer { working = false }
        app.profile.topics = Array(selected).sorted()
        app.profile.friendPhones = people.map(\.phone)
        app.rememberNames(people.map { PickedContact(identifier: $0.phone, name: $0.name, phoneNumber: $0.phone) })
        app.profile.emergencyName = emergency?.name
        app.profile.emergencyPhone = emergency?.phone
        await app.completeOnboarding()
        guard app.isOnboarded else { return }
        if !people.isEmpty, MessageComposer.canSend {
            invite = InviteMessage(recipients: people.map(\.phone))
        } else {
            onFinish()
        }
    }
}
