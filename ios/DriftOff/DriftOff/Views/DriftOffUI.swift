// DrowsyGuardUI.swift  (app name is a placeholder: change AppInfo.name)
// UI ONLY for iOS 18 SwiftUI. Every view displays the data it is given and reports
// taps through closures. No networking, storage, permissions, speech, HealthKit,
// MapKit or alert logic lives here: the developers wire those in.
// See UI_HANDOFF.md for the full spec. Not compiled by the author: build and fix
// any small syntax issues in Xcode.

import SwiftUI

// MARK: - UI-only types (what the app tells a screen to show)

enum AppInfo { static let name = "DriftOff" }

/// The drive screen shows exactly one of these. The app decides which.
enum DriveDisplayState: Equatable {
    case good(servicesText: String)                 // e.g. "Services in 18 mi"
    case checkIn(servicesText: String)              // e.g. "Services in 9 mi"
    case takeABreak(stopText: String)               // e.g. "Cafe 5 min ahead"
}

/// Optional notice bar on the drive screen. The app decides when to show it.
enum DriveNotice: Equatable {
    case autoStarted                     // drive began without the button
    case lowBattery(percent: Int)
    case weakSignal                      // quiz may pause
    var text: String {
        switch self {
        case .autoStarted: return "Looks like you're driving. Started for you."
        case .lowBattery(let p): return "Battery \(p)%. Plug in your phone"
        case .weakSignal: return "Weak signal, quiz paused"
        }
    }
    var icon: String {
        switch self {
        case .autoStarted: return "car.fill"
        case .lowBattery: return "battery.25percent"
        case .weakSignal: return "antenna.radiowaves.left.and.right.slash"
        }
    }
}

enum LoadState: Equatable { case loading, loaded, failed(message: String) }

struct DriveSummary { let minutes: Int; let breaks: Int; let checkIns: Int; let questions: Int }

// MARK: - Design tokens

enum DG {
    // "Moonrise" look, used across the WHOLE app
    static let bg        = Color(hex: 0x1E1238)       // deep violet (also Drive: Good)
    static let surface   = Color(hex: 0x2D1D52)
    static let surface2  = Color(hex: 0x3F2F63)       // avatars, borders
    static let divider   = Color(hex: 0x33245A)
    static let border    = Color(hex: 0x3F2F63)
    static let ring      = Color(hex: 0x5B4A86)       // "Off" ring, unselected card outline
    static let text      = Color(hex: 0xF8F1FB)
    static let muted     = Color(hex: 0xC3B4DA)
    static let secondary = Color(hex: 0xC3B4DA)
    static let accent    = Color(hex: 0xFFC4DD)       // baby pink: primary, selected, Start Drive, Check-in screen
    static let onColor   = Color(hex: 0x1E1238)       // text on pink, rose, green
    static let green     = Color(hex: 0x7EE3B8)       // services, Available, Driving now, call, switch on
    static let breakBg   = Color(hex: 0xF06CA8)       // rose: Take a break screen, End Drive on Good
    static let danger    = Color(hex: 0xF06CA8)
    static let bannerBg  = Color(hex: 0x2D1D52)
    static let bannerLine = Color(hex: 0x3F2F63)
    static let radius: CGFloat = 16          // cards, rows
    static let buttonRadius: CGFloat = 32    // pill-shaped buttons
    static let minTap: CGFloat = 44
    static let pad: CGFloat = 24

    static let languages = ["English (UK)", "English (US)", "English (India)", "Español", "Français",
                            "Deutsch", "Português", "العربية", "हिन्दी", "বাংলা", "中文", "日本語", "Русский"]
    static let textSizes: [(String, DynamicTypeSize)] = [("Default", .large), ("Large", .xLarge),
                                                         ("Larger", .xxLarge), ("Largest", .xxxLarge)]
    static let sleepinessLabels = ["Extremely alert", "Very alert", "Alert", "Rather alert", "Neither alert nor sleepy",
                                   "Some signs of sleepiness", "Sleepy, no effort to stay awake",
                                   "Sleepy, some effort to stay awake", "Very sleepy, fighting sleep"]
}

/// Fonts: Nunito Sans 400/600/800 for text; Fraunces (SOFT 100, weight 800–900) for titles and big words.
/// Bundle the TTFs and list them under UIAppFonts. Use a static Fraunces instance with SOFT=100 (or set the axis). Check PostScript names.
enum AppFont {
    static func regular(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font { .custom("NunitoSans-Regular", size: size, relativeTo: style) }
    static func semibold(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font { .custom("NunitoSans-SemiBold", size: size, relativeTo: style) }
    static func bold(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font { .custom("NunitoSans-ExtraBold", size: size, relativeTo: style) }
    static func wordmark(_ size: CGFloat) -> Font { .system(size: size, weight: .black, design: .rounded) }
    static func title(_ size: CGFloat) -> Font { .custom("Fraunces72ptSuperSoft-Black", size: size, relativeTo: .largeTitle) }
    /// Fixed size (ignores Dynamic Type), for the drive screen.
    static func fixed(_ size: CGFloat) -> Font { .custom("NunitoSans-ExtraBold", fixedSize: size) }
    static func fixedTitle(_ size: CGFloat) -> Font { .custom("Fraunces72ptSuperSoft-Black", fixedSize: size) }
}

// MARK: - Onboarding aliases (same Moonrise look as the rest of the app)

enum MR {
    static let bg = DG.bg, surface = DG.surface, surface2 = DG.surface2, divider = DG.divider, ring = DG.ring
    static let text = DG.text, muted = DG.muted, accent = DG.accent, onAccent = DG.onColor, green = DG.green
}

extension EnvironmentValues { @Entry var moonrise: Bool = false }

/// Resolves colours for shared components (one Moonrise palette app-wide).
struct Palette {
    let bg, surface, surface2, border, text, muted, accent, onAccent, green: Color
    let buttonRadius: CGFloat
    static func of(_ moon: Bool) -> Palette {
        Palette(bg: DG.bg, surface: DG.surface, surface2: DG.surface2, border: DG.border, text: DG.text, muted: DG.muted,
                accent: DG.accent, onAccent: DG.onColor, green: DG.green, buttonRadius: DG.buttonRadius)
    }
}

struct MoonMark: View {
    var size: CGFloat = 22
    var body: some View {
        Image(systemName: "moon.fill").font(.system(size: size)).foregroundStyle(MR.accent).accessibilityHidden(true)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}

// MARK: - Components

struct PrimaryButton: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let title: String
    var height: CGFloat = 64
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(AppFont.bold(20, relativeTo: .title3))
                .frame(maxWidth: .infinity, minHeight: height)
                .background(t.accent).foregroundStyle(t.onAccent)
                .clipShape(RoundedRectangle(cornerRadius: t.buttonRadius))
        }
        .disabled(!enabled).opacity(enabled ? 1 : 0.45)
    }
}

struct SecondaryButton: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let title: String
    var systemImage: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let systemImage { Image(systemName: systemImage) }
                Text(title)
            }
            .font(AppFont.bold(20, relativeTo: .title3)).foregroundStyle(t.accent)
            .frame(maxWidth: .infinity, minHeight: 56)
            .overlay(RoundedRectangle(cornerRadius: t.buttonRadius).stroke(t.accent, lineWidth: 2))
        }
    }
}

struct Chip: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let label: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(selected ? AppFont.bold(17) : AppFont.semibold(17))
                .padding(.horizontal, 16).frame(minHeight: 48)
                .background(selected ? t.accent : t.surface)
                .foregroundStyle(selected ? t.onAccent : t.text)
                .overlay(Capsule().stroke(selected ? t.accent : t.border, lineWidth: 2))
                .clipShape(Capsule())
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct Avatar: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let name: String
    var body: some View {
        Text(String(name.prefix(1))).font(AppFont.semibold(17, relativeTo: .headline)).foregroundStyle(t.text)
            .frame(width: 40, height: 40).background(t.surface2).clipShape(Circle())
            .accessibilityHidden(true)
    }
}

/// Status dot. The label always shows next to it.
/// Driving now = glowing green 14pt dot, Available = solid green dot, Off = hollow #5A616B ring.
struct Stud: View {
    let friend: Friend
    var body: some View {
        Group {
            if friend.driving {
                Circle().fill(DG.green).shadow(color: DG.green, radius: 6)
            } else if friend.available {
                Circle().fill(DG.green)
            } else {
                Circle().strokeBorder(DG.ring, lineWidth: 2)
            }
        }
        .frame(width: 14, height: 14).accessibilityHidden(true)
    }
}

func statusLabel(_ f: Friend) -> String { f.driving ? "Driving now" : (f.available ? "Available" : "Off") }

struct SwitchRow: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(AppFont.semibold(17, relativeTo: .headline)).foregroundStyle(t.text)
                if let subtitle { Text(subtitle).font(AppFont.regular(13, relativeTo: .footnote)).foregroundStyle(t.muted) }
            }
        }
        .tint(DG.green).padding(14).frame(minHeight: 64)
        .background(t.surface).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct EmptyStateView: View {
    @Environment(\.moonrise) private var moon
    private var t: Palette { .of(moon) }
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: 12) {
            Text(message).font(AppFont.regular(17)).foregroundStyle(t.muted).multilineTextAlignment(.center)
            if let actionTitle, let action { SecondaryButton(title: actionTitle, action: action) }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 16)
    }
}

struct ErrorBanner: View {
    let message: String
    let onRetry: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DG.accent).accessibilityHidden(true)
            Text(message).font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(DG.text)
            Spacer()
            Button("Try again", action: onRetry).font(AppFont.bold(15, relativeTo: .subheadline))
                .foregroundStyle(DG.accent).frame(minHeight: DG.minTap)
        }
        .padding(.horizontal, 14).background(DG.surface).clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

/// Wrapping row for chips and tiles.
struct FlowLayout: Layout {
    var spacing: CGFloat = 10
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = arrange(width: bounds.width, subviews: subviews)
        for (i, p) in r.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), proposal: .unspecified)
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var pts: [CGPoint] = []; var x: CGFloat = 0; var y: CGFloat = 0; var rowH: CGFloat = 0; var maxX: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            pts.append(CGPoint(x: x, y: y)); x += sz.width + spacing
            rowH = max(rowH, sz.height); maxX = max(maxX, x - spacing)
        }
        return (pts, CGSize(width: maxX, height: y + rowH))
    }
}

// MARK: - Onboarding shell (step dots, back, title)

struct OnboardingScaffold<Content: View>: View {
    let step: Int                 // 1...5
    var total: Int = 6
    let title: String
    var subtitle: String? = nil
    var onBack: (() -> Void)? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                MoonMark()
                if let onBack {
                    Button(action: onBack) { Image(systemName: "chevron.left").frame(width: DG.minTap, height: DG.minTap) }
                        .foregroundStyle(MR.muted).accessibilityLabel("Back")
                }
                HStack(spacing: 6) {
                    ForEach(1...total, id: \.self) { i in
                        Capsule().fill(i <= step ? MR.accent : MR.surface2).frame(height: 6)
                    }
                }
                .accessibilityHidden(true)
                Text("Step \(step) of \(total)").font(AppFont.semibold(15, relativeTo: .subheadline)).foregroundStyle(MR.muted)
            }
            Text(title).font(AppFont.title(34)).foregroundStyle(MR.text).accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(AppFont.regular(17)).foregroundStyle(MR.muted) }
            content
        }
        .padding(DG.pad).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(MR.bg.ignoresSafeArea())
        .tint(DG.accent)
    }
}

// MARK: - 1. Language

struct LanguageView: View {
    @Binding var selected: String
    let onContinue: () -> Void
    var body: some View {
        OnboardingScaffold(step: 1, title: "Choose your language",
                           subtitle: "The app will talk to you in this language.") {
            HStack(spacing: 10) { MoonMark(size: 26); Text(AppInfo.name).font(AppFont.wordmark(22)).foregroundStyle(MR.text) }
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(DG.languages, id: \.self) { lang in
                        let on = lang == selected
                        Button { selected = lang } label: {
                            Text(lang).font(on ? AppFont.bold(17) : AppFont.semibold(17))
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(on ? MR.accent : MR.surface)
                                .foregroundStyle(on ? MR.onAccent : MR.text)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? MR.accent : MR.surface2, lineWidth: 2))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            PrimaryButton(title: "Continue", action: onContinue)
        }
    }
}

// MARK: - 2. Text size (applies app-wide except the drive screen)

struct TextSizeView: View {
    @Binding var size: DynamicTypeSize
    let onBack: () -> Void
    let onContinue: () -> Void
    var body: some View {
        OnboardingScaffold(step: 2, title: "How big should text be?",
                           subtitle: "You can change this later in Settings. The drive screen always uses extra-large text.",
                           onBack: onBack) {
            HStack(spacing: 8) {
                ForEach(Array(DG.textSizes.enumerated()), id: \.offset) { i, item in
                    let on = item.1 == size
                    Button { size = item.1 } label: {
                        Text("Aa").font(AppFont.fixed(CGFloat(16 + i * 5)))
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(on ? MR.accent : MR.surface)
                            .foregroundStyle(on ? MR.onAccent : MR.text)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel(item.0).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("PREVIEW").font(AppFont.bold(12, relativeTo: .caption)).foregroundStyle(MR.muted)
                Text("Sara is driving").font(AppFont.bold(20, relativeTo: .title3)).foregroundStyle(MR.text)
                Text("You'll see updates like this on your Home screen.").font(AppFont.regular(17)).foregroundStyle(MR.muted)
            }
            .dynamicTypeSize(size)
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            .background(MR.surface).clipShape(RoundedRectangle(cornerRadius: DG.radius))
            Spacer()
            PrimaryButton(title: "Continue", action: onContinue)
        }
    }
}

// MARK: - 3. Your interests (two equally prominent options)

enum InterestSource { case aiAssistant, ownInput }

struct InterestsView: View {
    @Binding var source: InterestSource?          // nil until the user picks a card
    let promptText: String                        // full prompt from UI_HANDOFF.md
    @Binding var pastedReply: String
    let allTopics: [String]                       // in AI mode: topics the app found; in own mode: the full list
    @Binding var selected: Set<String>
    let isVoiceListening: Bool
    let onCopyPrompt: () -> Void
    let onVoiceTapped: () -> Void
    let onBack: () -> Void
    let onContinue: () -> Void
    var showsVoice = true
    @State private var copied = false

    var body: some View {
        OnboardingScaffold(step: 4, title: "Your interests", subtitle: "Choose one. You can edit them later.", onBack: onBack) {
            HStack(spacing: 10) {
                sourceCard(.aiAssistant, icon: "sparkles", title: "Use my AI assistant", detail: "Copilot, Claude, ChatGPT…")
                sourceCard(.ownInput, icon: "pencil", title: "Add my own", detail: showsVoice ? "Speak or tap topics" : "Tap topics")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if source == .aiAssistant {
                        HStack(spacing: 12) {
                            Text("1. Copy our prompt into your AI. 2. Paste its reply below.")
                                .font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(MR.text.opacity(0.85))
                            Button { onCopyPrompt(); copied = true } label: {
                                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(AppFont.bold(15, relativeTo: .subheadline)).foregroundStyle(MR.accent)
                                    .padding(.horizontal, 14).frame(minHeight: DG.minTap)
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(MR.accent, lineWidth: 2))
                            }
                        }
                        .padding(12).background(MR.surface).clipShape(RoundedRectangle(cornerRadius: 14))
                        TextField("Paste your AI's reply here", text: $pastedReply, axis: .vertical)
                            .lineLimit(2...5).font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(MR.text)
                            .padding(14).frame(minHeight: 76, alignment: .topLeading)
                            .overlay(RoundedRectangle(cornerRadius: 14).stroke(MR.surface2, style: StrokeStyle(lineWidth: 2, dash: [6])))
                    }
                    if source == .ownInput && showsVoice {
                        Button(action: onVoiceTapped) {
                            Label(isVoiceListening ? "Listening… say “done” to finish" : "Answer by voice", systemImage: "mic.fill")
                                .font(AppFont.bold(20, relativeTo: .title3)).frame(maxWidth: .infinity, minHeight: 60)
                                .background(isVoiceListening ? MR.accent : .clear)
                                .foregroundStyle(isVoiceListening ? MR.onAccent : MR.accent)
                                .overlay(RoundedRectangle(cornerRadius: DG.radius).stroke(MR.accent, lineWidth: 2))
                                .clipShape(RoundedRectangle(cornerRadius: DG.radius))
                        }
                    }
                    if source != nil && !allTopics.isEmpty {
                        Text(source == .aiAssistant ? "We found these. Tap to add or remove." : "Tap topics you enjoy")
                            .font(AppFont.semibold(17, relativeTo: .headline)).foregroundStyle(MR.text)
                        FlowLayout(spacing: 8) {
                            ForEach(allTopics, id: \.self) { t in
                                Chip(label: t, selected: selected.contains(t)) {
                                    if selected.contains(t) { selected.remove(t) } else { selected.insert(t) }
                                }
                            }
                        }
                    }
                }
            }
            PrimaryButton(title: "Continue", enabled: !selected.isEmpty, action: onContinue)
        }
    }

    /// Both cards are the same size and weight: neither option is favoured.
    private func sourceCard(_ value: InterestSource, icon: String, title: String, detail: String) -> some View {
        let on = source == value
        return Button { source = value } label: {
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: icon).font(.title2)
                Text(title).font(AppFont.bold(17, relativeTo: .headline)).multilineTextAlignment(.leading)
                Text(detail).font(AppFont.regular(13, relativeTo: .footnote))
            }
            .padding(14).frame(maxWidth: .infinity, minHeight: 128, alignment: .leading)
            .background(on ? MR.accent : MR.surface)
            .foregroundStyle(on ? MR.onAccent : MR.text)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(on ? MR.accent : MR.ring, lineWidth: 2))
            .clipShape(RoundedRectangle(cornerRadius: DG.buttonRadius))
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - 4. Your people (friends + emergency contact)

struct PersonRow: Identifiable, Hashable {
    let name: String; let phone: String; let onApp: Bool
    var id: String { phone }
}

struct PeopleView: View {
    let picked: [PersonRow]
    let emergencyContact: PersonRow?
    let onAddFriends: () -> Void
    let onChooseEmergency: () -> Void
    let onBack: () -> Void
    let onContinue: () -> Void
    var body: some View {
        OnboardingScaffold(step: 5, title: "Your people",
                           subtitle: "We only use the numbers you pick, never your whole address book.", onBack: onBack) {
            SecondaryButton(title: "Add friends from Contacts", systemImage: "plus", action: onAddFriends)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if picked.isEmpty { EmptyStateView(message: "No friends added yet.") }
                    ForEach(picked) { c in
                        HStack(spacing: 14) {
                            Avatar(name: c.name)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.name).font(AppFont.semibold(17, relativeTo: .headline)).foregroundStyle(MR.text)
                                Text(c.onApp ? "On the app" : "Not on the app yet").font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(MR.muted)
                            }
                            Spacer()
                        }
                        .padding(12).background(MR.surface).clipShape(RoundedRectangle(cornerRadius: 14))
                        .accessibilityElement(children: .combine)
                    }
                    Text("EMERGENCY CONTACT").font(AppFont.bold(15, relativeTo: .subheadline)).foregroundStyle(MR.muted).padding(.top, 6)
                    Button(action: onChooseEmergency) {
                        HStack(spacing: 14) {
                            Image(systemName: "heart").font(.title3).foregroundStyle(MR.accent).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(emergencyContact?.name ?? "Choose emergency contact").font(AppFont.semibold(17, relativeTo: .headline)).foregroundStyle(MR.text)
                                Text(emergencyContact == nil ? "Someone we can offer to alert if you need help" : "Tap to change")
                                    .font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(MR.muted)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 64)
                        .background(MR.surface)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(MR.surface2, lineWidth: 2))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
            PrimaryButton(title: "Continue", action: onContinue)
        }
    }
}

// MARK: - 5. Your choices (separate opt-ins)

struct ChoicesView: View {
    @Binding var micOn: Bool
    @Binding var healthOn: Bool
    @Binding var locationOn: Bool
    @Binding var notificationsOn: Bool
    let onBack: () -> Void
    let onFinish: () -> Void
    var body: some View {
        OnboardingScaffold(step: 6, title: "Your choices",
                           subtitle: "Turn on each one separately. You can change them any time.", onBack: onBack) {
            ScrollView {
                VStack(spacing: 12) {
                    SwitchRow(title: "Microphone and Speech", subtitle: "To hear your answers. Audio stays on your phone.", isOn: $micOn)
                    SwitchRow(title: "Health (Apple Watch)", subtitle: "Sleep and heart rate. Only these numbers are shared.", isOn: $healthOn)
                    SwitchRow(title: "Location", subtitle: "To find services nearby. Not stored.", isOn: $locationOn)
                    SwitchRow(title: "Notifications", subtitle: "Only for friends you choose to follow.", isOn: $notificationsOn)
                    HStack(spacing: 12) {
                        MoonMark()
                        Text("One-time: add **Start Drive** to Control Center so you can start from the pull-down screen.")
                            .font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(MR.text)
                    }
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(MR.surface2, lineWidth: 2))
                    Text("Not a medical device. It can't tell for certain whether you're safe to drive.")
                        .font(AppFont.regular(13, relativeTo: .footnote)).foregroundStyle(MR.muted).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            PrimaryButton(title: "Finish setup", action: onFinish)
        }
    }
}

// MARK: - Home

struct HomeView: View {
    let friends: [Friend]
    let friendsState: LoadState
    @Binding var available: Bool
    @Binding var alertFriendIds: Set<String>    // per-friend "Alert me when X drives"
    let banner: InboxEvent?                          // show "X started driving" when non-nil
    let onDismissBanner: () -> Void
    let onStartDrive: () -> Void                // starts the drive directly (no pre-drive form)
    let onCall: (Friend) -> Void
    let onAddFriends: () -> Void
    let onRetryFriends: () -> Void
    let onSettings: () -> Void
    var onRemove: ((Friend) -> Void)? = nil
    @State private var editing = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HStack(spacing: 10) { MoonMark(size: 30); Text(AppInfo.name).font(AppFont.wordmark(36)).foregroundStyle(DG.text) }
                    Spacer()
                    Button(action: onSettings) {
                        Image(systemName: "gearshape.fill").frame(width: DG.minTap, height: DG.minTap)
                            .background(DG.surface).clipShape(Circle())
                    }
                    .foregroundStyle(DG.text).accessibilityLabel("Settings")
                }
                if let e = banner { FriendAlertBanner(event: e, onDismiss: onDismissBanner) }
                Button(action: onStartDrive) {
                    HStack {
                        Text("Start Drive").font(AppFont.title(32))
                        Spacer()
                        Image(systemName: "play.fill").font(.system(size: 24))
                            .frame(width: 60, height: 60).background(DG.onColor).foregroundStyle(DG.accent).clipShape(Circle())
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity, minHeight: 130)
                    .background(DG.accent).foregroundStyle(DG.onColor)
                    .clipShape(RoundedRectangle(cornerRadius: DG.buttonRadius))
                }
                SwitchRow(title: "Friends can reach me",
                          subtitle: available ? "You show as Available" : "You show as Off", isOn: $available)
                HStack(spacing: 8) {
                    Text("FRIENDS").font(AppFont.bold(15, relativeTo: .subheadline)).foregroundStyle(DG.muted).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if onRemove != nil && !friends.isEmpty {
                        Button(editing ? "Done" : "Edit") { editing.toggle() }
                            .font(AppFont.bold(15, relativeTo: .subheadline)).foregroundStyle(DG.muted)
                            .padding(.horizontal, 14).frame(minHeight: DG.minTap)
                    }
                    Button(action: onAddFriends) {
                        Label("Add", systemImage: "plus")
                            .font(AppFont.bold(15, relativeTo: .subheadline))
                            .padding(.horizontal, 14).frame(minHeight: DG.minTap)
                            .foregroundStyle(DG.onColor).background(DG.accent).clipShape(Capsule())
                    }
                    .accessibilityLabel("Add friends from Contacts")
                }
                switch friendsState {
                case .loading:
                    ProgressView().tint(DG.muted).frame(maxWidth: .infinity, minHeight: 64)
                case .failed(let message):
                    ErrorBanner(message: message, onRetry: onRetryFriends)
                case .loaded:
                    if friends.isEmpty {
                        EmptyStateView(message: "No friends yet.", actionTitle: "Add friends", action: onAddFriends)
                            .onAppear { editing = false }
                    }
                    ForEach(friends) { f in
                        HStack(spacing: 10) {
                        if editing, let onRemove {
                            Button { onRemove(f) } label: {
                                Image(systemName: "minus.circle.fill").font(.system(size: 26))
                                    .foregroundStyle(DG.danger).frame(width: DG.minTap, height: DG.minTap)
                            }
                            .accessibilityLabel("Remove \(f.name)")
                        }
                        FriendRow(friend: f, alertOn: Binding(
                            get: { alertFriendIds.contains(f.userId) },
                            set: { on in if on { alertFriendIds.insert(f.userId) } else { alertFriendIds.remove(f.userId) } }),
                                  onCall: { onCall(f) })
                        }
                        .contextMenu {
                            if let onRemove {
                                Button("Remove", systemImage: "trash", role: .destructive) { onRemove(f) }
                            }
                        }
                    }
                    if !friends.isEmpty {
                        SecondaryButton(title: "Add friends", systemImage: "plus", action: onAddFriends)
                            .padding(.top, 8)
                    }
                }
            }
            .padding(20)
        }
        .background(DG.bg)
    }
}

struct FriendRow: View {
    let friend: Friend
    @Binding var alertOn: Bool
    let onCall: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Stud(friend: friend)
            VStack(alignment: .leading, spacing: 2) {
                Text(friend.name).font(AppFont.semibold(18, relativeTo: .headline)).foregroundStyle(DG.text)
                Text(statusLabel(friend)).font(AppFont.regular(14, relativeTo: .subheadline)).foregroundStyle(DG.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button { alertOn.toggle() } label: {
                Image(systemName: alertOn ? "bell.fill" : "bell")
                    .frame(width: DG.minTap, height: DG.minTap)
                    .background(alertOn ? DG.accent : .clear)
                    .foregroundStyle(alertOn ? DG.onColor : DG.text)
                    .overlay(Circle().stroke(alertOn ? DG.accent : DG.border, lineWidth: 1.5))
                    .clipShape(Circle())
            }
            .accessibilityLabel("Alert me when \(friend.name) drives")
            .accessibilityValue(alertOn ? "On" : "Off")
            Button(action: onCall) {        // visible even while the friend is driving (product decision)
                Image(systemName: "phone.fill").frame(width: DG.minTap, height: DG.minTap)
                    .background(DG.green).foregroundStyle(DG.onColor).clipShape(Circle())
            }
            .accessibilityLabel("Call \(friend.name)")
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(DG.surface2).frame(height: 1) }
    }
}

struct FriendAlertBanner: View {
    let event: InboxEvent
    let onDismiss: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "car.fill").foregroundStyle(DG.green).accessibilityHidden(true)
            Text(event.type == .driveStarted ? "\(event.fromName) started driving" : "\(event.fromName) finished driving").font(AppFont.semibold(17, relativeTo: .headline))
            Spacer()
            Button(action: onDismiss) { Image(systemName: "xmark").frame(width: DG.minTap, height: DG.minTap) }
                .accessibilityLabel("Dismiss")
        }
        .padding(.leading, 16).padding(.vertical, 6)
        .background(DG.bannerBg).foregroundStyle(DG.text)
        .overlay(RoundedRectangle(cornerRadius: DG.radius).stroke(DG.bannerLine, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: DG.radius))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

// MARK: - Drive screen (one full-screen state; text fixed extra-large, ignores the text-size setting)

struct DriveView: View {
    let state: DriveDisplayState
    let elapsedText: String          // e.g. "Driving for 24 min"
    let spokenLine: String           // the line the app is speaking now, shown as a caption
    let micOn: Bool
    var notice: DriveNotice? = nil
    var onPassenger: () -> Void = {}   // only for .autoStarted
    let onTakeMeThere: () -> Void
    let onEndDrive: () -> Void
    var breakMap: AnyView? = nil
    var onDemoBreak: (() -> Void)? = nil

    private var bg: Color {
        switch state { case .good: return DG.bg; case .checkIn: return DG.accent; case .takeABreak: return DG.breakBg }
    }
    private var fg: Color { if case .good = state { return DG.text } else { return DG.onColor } }
    private var sub: Color { if case .good = state { return DG.muted } else { return DG.onColor } }
    private var word: String {
        switch state { case .good: return "Good"; case .checkIn: return "Check-in"; case .takeABreak: return "Take a break" }
    }
    private var icon: String {
        switch state { case .good: return "checkmark"; case .checkIn: return "bubble.left.fill"; case .takeABreak: return "cup.and.saucer.fill" }
    }
    private var detail: String {
        switch state { case .good(let s), .checkIn(let s): return s; case .takeABreak(let s): return s }
    }
    private var isBreak: Bool { if case .takeABreak = state { return true } else { return false } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(elapsedText).font(AppFont.fixed(17)).foregroundStyle(sub)
                    .onLongPressGesture(minimumDuration: 2) { onDemoBreak?() }
                Spacer()
                if micOn {
                    Label("Mic on", systemImage: "mic.fill").font(AppFont.fixed(14))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .foregroundStyle(isGood ? DG.green : bg)
                        .background(isGood ? DG.surface : DG.onColor).clipShape(Capsule())
                        .symbolEffect(.pulse, options: .repeating)
                }
            }
            if let notice {
                HStack(spacing: 12) {
                    Image(systemName: notice.icon).font(.title3).accessibilityHidden(true)
                    Text(notice.text).font(AppFont.fixed(17))
                    Spacer(minLength: 0)
                    if notice == .autoStarted {
                        Button("I'm a passenger", action: onPassenger)
                            .font(AppFont.fixed(15)).padding(.horizontal, 14).frame(minHeight: DG.minTap)
                            .background(DG.onColor).foregroundStyle(DG.text).clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.leading, 14).padding(.trailing, 8).frame(minHeight: 60)
                .background(DG.text).foregroundStyle(DG.onColor)
                .clipShape(RoundedRectangle(cornerRadius: DG.radius))
                .accessibilityElement(children: .contain)
            }
            Spacer()
            driveMotif.frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
            Text(word).font(AppFont.fixedTitle(isBreak ? 62 : 72)).minimumScaleFactor(0.6).lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.custom("NunitoSans-ExtraBold", fixedSize: 26)).foregroundStyle(isGood ? DG.green : sub)
            Label(spokenLine, systemImage: "speaker.wave.2.fill").font(.custom("NunitoSans-SemiBold", fixedSize: 15)).foregroundStyle(sub)
            if isBreak, let breakMap {
                breakMap
            }
            Spacer()
            if isBreak {
                Button(action: onTakeMeThere) {
                    Text("Take me there").font(AppFont.fixed(22))
                        .frame(maxWidth: .infinity, minHeight: 72)
                        .background(DG.onColor).foregroundStyle(DG.accent)
                        .clipShape(RoundedRectangle(cornerRadius: DG.buttonRadius))
                }
            }
            Text("If you feel tired, stop.").font(AppFont.fixed(17)).foregroundStyle(sub)
                .frame(maxWidth: .infinity)
            Button(action: onEndDrive) {
                Text("End Drive").font(AppFont.fixed(22))
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(isGood ? DG.danger : .clear)
                    .foregroundStyle(DG.onColor)
                    .overlay(RoundedRectangle(cornerRadius: DG.buttonRadius).stroke(isGood ? .clear : DG.onColor, lineWidth: 3))
                    .clipShape(RoundedRectangle(cornerRadius: DG.buttonRadius))
            }
        }
        .foregroundStyle(fg)
        .padding(DG.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(bg.ignoresSafeArea())
        // Fonts here use fixedSize, so the user's text-size choice does not apply
        .animation(.easeInOut(duration: 0.4), value: word)
        .persistentSystemOverlays(.hidden)
        .statusBarHidden(true)
    }
    private var isGood: Bool { if case .good = state { return true } else { return false } }

    /// Decorative icon per state (static, hidden from VoiceOver).
    @ViewBuilder private var driveMotif: some View {
        switch state {
        case .good:
            MoonMark(size: 64)
        case .checkIn:
            Image(systemName: icon).font(.system(size: 56, weight: .bold)).foregroundStyle(DG.onColor)
        case .takeABreak:
            Image(systemName: "cup.and.saucer.fill").font(.system(size: 60)).foregroundStyle(DG.onColor)
        }
    }
}

// MARK: - Drive ended

struct DriveSummaryView<Extra: View>: View {
    let summary: DriveSummary
    let onDone: () -> Void
    @ViewBuilder var extra: Extra
    var body: some View {
        VStack(spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Spacer().frame(height: 24)
                    Image(systemName: "checkmark.circle").font(.system(size: 60)).foregroundStyle(DG.green).accessibilityHidden(true)
                    Text("Drive ended").font(AppFont.title(34)).foregroundStyle(DG.text)
                    Text("Your friends now see you as available.").foregroundStyle(DG.muted)
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        stat("\(summary.minutes) min", "Driving time")
                        stat("\(summary.breaks)", summary.breaks == 1 ? "Break taken" : "Breaks taken")
                        stat("\(summary.checkIns)", "Check-ins")
                        stat("\(summary.questions)", "Questions answered")
                    }
                    extra
                }
            }
            PrimaryButton(title: "Done", action: onDone)
        }
        .padding(DG.pad).background(DG.bg)
    }
    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(AppFont.title(28)).foregroundStyle(DG.text)
            Text(label).font(AppFont.regular(15, relativeTo: .subheadline)).foregroundStyle(DG.muted)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(DG.surface).clipShape(RoundedRectangle(cornerRadius: DG.radius))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Settings

struct SettingsView: View {
    let topicsCount: Int
    let friendsCount: Int
    let hasEmergencyContact: Bool
    let language: String
    let textSizeName: String
    let onTopics: () -> Void
    let onPeople: () -> Void
    let onLanguage: () -> Void
    let onTextSize: () -> Void
    let onPermissions: () -> Void
    let onDeleteData: () -> Void
    let onBack: () -> Void
    var onEmergency: (() -> Void)? = nil
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: onBack) {
                    Label("Back", systemImage: "chevron.left")
                        .font(AppFont.semibold(17, relativeTo: .headline))
                        .foregroundStyle(DG.muted)
                        .frame(minHeight: DG.minTap)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("Settings").font(AppFont.title(34)).foregroundStyle(DG.text)
                    .padding(.bottom, 8)
                row("Topics", "\(topicsCount) chosen", icon: "sparkles", onTopics)
                row("Friends", "\(friendsCount)", icon: "person.2.fill", onPeople)
                row("Emergency contact", hasEmergencyContact ? "Set" : "Not set", icon: "heart.fill", onEmergency ?? onPeople)
                row("Language", language, icon: "globe", onLanguage)
                row("Text size", textSizeName, icon: "textformat.size", onTextSize)
                row("Permissions", "", icon: "lock.fill", onPermissions)
                row("Delete my data", "", icon: "trash.fill", tint: DG.danger, onDeleteData)
                    .padding(.top, 12)
                Text("Not a medical device. If you feel tired, stop somewhere safe and rest.")
                    .font(AppFont.regular(13, relativeTo: .footnote)).foregroundStyle(DG.muted)
                    .padding(.top, 8)
            }
            .padding(20)
        }
        .background(DG.bg)
    }
    private func row(_ title: String, _ value: String, icon: String, tint: Color = DG.text, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tint == DG.text ? DG.accent : tint)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(AppFont.semibold(17, relativeTo: .headline))
                    .foregroundStyle(tint)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value)
                        .font(AppFont.regular(15, relativeTo: .subheadline))
                        .foregroundStyle(DG.muted)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DG.muted)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 60)
            .background(DG.surface)
            .clipShape(RoundedRectangle(cornerRadius: DG.radius))
            .contentShape(RoundedRectangle(cornerRadius: DG.radius))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Previews (sample data only)

private let sampleFriends = [
    Friend(userId: "1", name: "Sara", phone: "+440000000001", available: true, driving: true),
    Friend(userId: "2", name: "Jonah", phone: "+440000000002", available: true, driving: false),
    Friend(userId: "3", name: "Priya", phone: "+440000000003", available: false, driving: false)
]

#Preview("1 Language") { LanguageView(selected: .constant("English (UK)"), onContinue: {}) }
#Preview("2 Text size") { TextSizeView(size: .constant(.xLarge), onBack: {}, onContinue: {}) }
#Preview("3 Interests") {
    InterestsView(source: .constant(.aiAssistant), promptText: "Based on what you know about me…", pastedReply: .constant(""),
                  allTopics: ["Football", "Bollywood", "Tennis"], selected: .constant(["Football"]), isVoiceListening: false,
                  onCopyPrompt: {}, onVoiceTapped: {}, onBack: {}, onContinue: {})
}
#Preview("4 People") {
    PeopleView(picked: [PersonRow(name: "Sara", phone: "1", onApp: true)], emergencyContact: nil,
               onAddFriends: {}, onChooseEmergency: {}, onBack: {}, onContinue: {})
}
#Preview("5 Choices") {
    ChoicesView(micOn: .constant(true), healthOn: .constant(true), locationOn: .constant(true),
                notificationsOn: .constant(false), onBack: {}, onFinish: {})
}
#Preview("Home") {
    HomeView(friends: sampleFriends, friendsState: .loaded, available: .constant(true),
             alertFriendIds: .constant(["1"]),
             banner: InboxEvent(id: "e1", type: .driveStarted, fromName: "Sara", at: .now),
             onDismissBanner: {}, onStartDrive: {}, onCall: { _ in }, onAddFriends: {}, onRetryFriends: {}, onSettings: {})
}
#Preview("Drive: Good") {
    DriveView(state: .good(servicesText: "Services in 18 mi"), elapsedText: "Driving for 24 min",
              spokenLine: "How sleepy do you feel right now, from 1, very alert, to 9, fighting sleep?", micOn: true, onTakeMeThere: {}, onEndDrive: {})
}
#Preview("Drive: Check-in") {
    DriveView(state: .checkIn(servicesText: "Services in 9 mi"), elapsedText: "Driving for 51 min",
              spokenLine: "Quick one: who won the 2023 Cricket World Cup?", micOn: true, onTakeMeThere: {}, onEndDrive: {})
}
#Preview("Drive: Take a break") {
    DriveView(state: .takeABreak(stopText: "Cafe 5 min ahead"), elapsedText: "Driving for 1 h 12 min",
              spokenLine: "Time for a break. There's a cafe 5 minutes ahead. Say 'take me there'.",
              micOn: true, onTakeMeThere: {}, onEndDrive: {})
}
#Preview("Drive: auto-started") {
    DriveView(state: .good(servicesText: "Services in 18 mi"), elapsedText: "Driving for 1 min",
              spokenLine: "Looks like you're driving, so I've started for you. If you're a passenger, tap I'm a passenger.",
              micOn: true, notice: .autoStarted, onTakeMeThere: {}, onEndDrive: {})
}
#Preview("Drive: low battery") {
    DriveView(state: .checkIn(servicesText: "Services in 9 mi"), elapsedText: "Driving for 40 min",
              spokenLine: "Your battery is low. Please plug in your phone. If you feel tired, stop.",
              micOn: true, notice: .lowBattery(percent: 12), onTakeMeThere: {}, onEndDrive: {})
}
#Preview("Drive ended") { DriveSummaryView(summary: DriveSummary(minutes: 42, breaks: 1, checkIns: 2, questions: 14), onDone: {}) { EmptyView() } }
#Preview("Settings") {
    SettingsView(topicsCount: 6, friendsCount: 3, hasEmergencyContact: true, language: "English (UK)", textSizeName: "Large",
                 onTopics: {}, onPeople: {}, onLanguage: {}, onTextSize: {}, onPermissions: {}, onDeleteData: {}, onBack: {})
}
