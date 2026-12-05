import SwiftUI
import UIKit

struct SettingsScreen: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    var onPeople: () -> Void
    var onEmergency: () -> Void
    var onSignedOut: () -> Void

    @AppStorage("language") private var language = "English (UK)"
    @AppStorage("textSizeIndex") private var textSizeIndex = 0
    @State private var sheet: Sheet?
    @State private var source: InterestSource? = .ownInput
    @State private var pastedReply = ""
    @State private var topics: Set<String> = []
    @State private var confirmDelete = false

    enum Sheet: String, Identifiable {
        case topics, language, textSize
        var id: String { rawValue }
    }

    var body: some View {
        SettingsView(
            topicsCount: app.profile.topics.count,
            friendsCount: app.profile.friendPhones.count,
            hasEmergencyContact: app.profile.emergencyPhone != nil,
            language: language,
            textSizeName: DG.textSizes[min(textSizeIndex, DG.textSizes.count - 1)].0,
            onTopics: {
                topics = Set(app.profile.topics)
                sheet = .topics
            },
            onPeople: {
                dismiss()
                onPeople()
            },
            onLanguage: { sheet = .language },
            onTextSize: { sheet = .textSize },
            onPermissions: {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            },
            onDeleteData: { confirmDelete = true },
            onBack: { dismiss() },
            onEmergency: {
                dismiss()
                onEmergency()
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DG.bg.ignoresSafeArea())
        .buttonStyle(.plain)
        .confirmationDialog("Delete your data on this phone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                app.signOut()
                onSignedOut()
            }
        }
        .sheet(item: $sheet) { item in
            Group {
            switch item {
            case .topics:
                InterestsView(source: $source, promptText: Topics.aiPrompt, pastedReply: $pastedReply,
                              allTopics: Array(Set(Topics.all).union(topics)).sorted(), selected: $topics,
                              isVoiceListening: false,
                              onCopyPrompt: { UIPasteboard.general.string = Topics.aiPrompt },
                              onVoiceTapped: {}, onBack: { sheet = nil },
                              onContinue: {
                                  app.profile.topics = Array(topics).sorted()
                                  Task { await app.updateSettings() }
                                  sheet = nil
                              }, showsVoice: false)
            case .language:
                LanguageView(selected: $language) { sheet = nil }
            case .textSize:
                TextSizeView(size: Binding(
                    get: { DG.textSizes[min(textSizeIndex, DG.textSizes.count - 1)].1 },
                    set: { value in textSizeIndex = DG.textSizes.firstIndex(where: { $0.1 == value }) ?? 0 }
                ), onBack: { sheet = nil }, onContinue: { sheet = nil })
            }
            }
            .buttonStyle(.plain)
        }
    }
}
