import GestureCore
import StoreKit
import SwiftUI

/// Answers from the first-launch questions. Stored on the device only.
struct OnboardingProfile: Codable, Equatable {
    var experience: String?
    var goals: Set<String> = []
    var genres: Set<String> = []
    var source: String?
    /// The first chord the player made during onboarding, e.g. "C major".
    var firstChord: String?

    private static let storageKey = "handtone.onboardingProfile.v1"

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: OnboardingProfile.storageKey)
        }
    }

    static func load() -> OnboardingProfile? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(OnboardingProfile.self, from: data)
    }

    /// Where the plan starts: the warm-up for beginners, Twinkle for players.
    var startSongID: String {
        experience == "yes" ? "twinkle" : "first-chords"
    }

    /// The song the 7-day plan builds toward, chosen from the music they said they love.
    var goalSongID: String {
        if genres.contains("worship") { return "amazing-grace" }
        if genres.contains("classical") { return "ode-to-joy" }
        if genres.contains("lofi") || genres.contains("film") { return "canon" }
        if experience == "yes" { return "midnight-walk" }
        return "saints"
    }
}

/// First launch: a few questions, the camera, a real first chord, a plan built from the answers,
/// and a rating request. The paywall follows (see `RootView`).
struct OnboardingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.requestReview) private var requestReview

    enum Step: Int, CaseIterable {
        case welcome, experience, goals, genres, source, compare, camera, setup, firstChord, building, plan, rating
    }

    @State private var step: Step = .welcome
    @State private var forward = true
    @State private var profile = OnboardingProfile()

    var body: some View {
        ZStack {
            if step == .firstChord {
                FirstChordStep(chordName: $profile.firstChord, onContinue: next)
                    .transition(.opacity)
            } else {
                Theme.cream.ignoresSafeArea()
                VStack(spacing: 0) {
                    if showsHeader {
                        header
                    }
                    page
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                            removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity)))
                }
            }
        }
        .animation(.easeInOut(duration: 0.3), value: step)
        .onChange(of: model.cameraAccess) { _, access in
            if step == .camera && access == .authorized {
                next()
            }
        }
    }

    // MARK: Navigation

    private var showsHeader: Bool {
        step != .welcome && step != .building
    }

    private var progress: Double {
        Double(step.rawValue) / Double(Step.allCases.count - 1)
    }

    private func next() {
        guard var target = Step(rawValue: step.rawValue + 1) else {
            model.completeOnboarding(profile)
            return
        }
        if target == .camera && model.cameraAccess == .authorized {
            target = .setup
        }
        forward = true
        step = target
    }

    private func back() {
        guard var target = Step(rawValue: step.rawValue - 1) else { return }
        if target == .building { target = .firstChord }
        if target == .camera && model.cameraAccess == .authorized { target = .compare }
        forward = false
        step = target
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(step.rawValue > Step.experience.rawValue - 1 ? 1 : 0)

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.sand)
                    Capsule().fill(Theme.ink)
                        .frame(width: geometry.size.width * progress)
                }
            }
            .frame(height: 4)
            .animation(.easeInOut(duration: 0.3), value: progress)

            Color.clear.frame(width: 36, height: 36)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
    }

    // MARK: Pages

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome:
            WelcomePage(onStart: next)
        case .experience:
            QuestionPage(
                title: "Have you ever played an instrument?",
                subtitle: "Handtone works for complete beginners and for players.",
                options: [
                    Option(id: "never", icon: "sparkles", title: "Never — I'm brand new"),
                    Option(id: "little", icon: "music.note", title: "A little"),
                    Option(id: "yes", icon: "pianokeys", title: "Yes, I play")
                ],
                selection: singleBinding(\.experience),
                multiple: false,
                onContinue: next)
        case .goals:
            QuestionPage(
                title: "What do you want to do with Handtone?",
                subtitle: "Pick as many as you like.",
                options: [
                    Option(id: "songs", icon: "music.note.list", title: "Learn real songs"),
                    Option(id: "relax", icon: "leaf", title: "Relax and jam"),
                    Option(id: "videos", icon: "video", title: "Make videos to share"),
                    Option(id: "friends", icon: "person.2", title: "Impress my friends"),
                    Option(id: "theory", icon: "graduationcap", title: "Understand how chords work")
                ],
                selection: $profile.goals,
                multiple: true,
                onContinue: next)
        case .genres:
            QuestionPage(
                title: "What music do you love?",
                subtitle: "We'll pick your songs from this.",
                options: [
                    Option(id: "pop", icon: "star", title: "Pop"),
                    Option(id: "classical", icon: "music.quarternote.3", title: "Classical"),
                    Option(id: "worship", icon: "heart", title: "Worship and gospel"),
                    Option(id: "lofi", icon: "headphones", title: "Lo-fi and chill"),
                    Option(id: "film", icon: "film", title: "Film and game music")
                ],
                selection: $profile.genres,
                multiple: true,
                onContinue: next)
        case .source:
            QuestionPage(
                title: "Where did you hear about us?",
                subtitle: nil,
                options: [
                    Option(id: "tiktok", icon: "play.rectangle", title: "TikTok"),
                    Option(id: "instagram", icon: "camera", title: "Instagram"),
                    Option(id: "youtube", icon: "play.tv", title: "YouTube"),
                    Option(id: "friend", icon: "person.wave.2", title: "A friend"),
                    Option(id: "appstore", icon: "bag", title: "App Store"),
                    Option(id: "other", icon: "ellipsis", title: "Somewhere else")
                ],
                selection: singleBinding(\.source),
                multiple: false,
                onContinue: next)
        case .compare:
            ComparePage(onContinue: next)
        case .camera:
            CameraPage()
        case .setup:
            SetupPage(onContinue: next)
        case .firstChord:
            EmptyView()
        case .building:
            BuildingPage(onFinished: next)
        case .plan:
            PlanPage(profile: profile, songs: model.songs, onContinue: next)
        case .rating:
            RatingPage(onContinue: next)
                .onAppear { requestReview() }
        }
    }

    /// Adapts an optional single answer to the set-based option list.
    private func singleBinding(_ path: WritableKeyPath<OnboardingProfile, String?>) -> Binding<Set<String>> {
        Binding(
            get: { profile[keyPath: path].map { [$0] } ?? [] },
            set: { profile[keyPath: path] = $0.first })
    }
}

// MARK: - Building blocks

private struct Option: Identifiable {
    let id: String
    let icon: String
    let title: String
}

/// Title, optional subtitle, content, and a Continue button pinned to the bottom.
private struct PageLayout<Content: View>: View {
    let title: String
    var subtitle: String?
    var buttonTitle = "Continue"
    var buttonEnabled = true
    let onContinue: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(Theme.display(30))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 22)
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.system(size: 16, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.top, 8)
            }
            Spacer(minLength: 20)
            content
            Spacer(minLength: 20)
            Button(buttonTitle, action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!buttonEnabled)
                .opacity(buttonEnabled ? 1 : 0.45)
                .padding(.bottom, 16)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct QuestionPage: View {
    let title: String
    let subtitle: String?
    let options: [Option]
    @Binding var selection: Set<String>
    let multiple: Bool
    let onContinue: () -> Void

    var body: some View {
        PageLayout(title: title, subtitle: subtitle, buttonEnabled: !selection.isEmpty, onContinue: onContinue) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(options) { option in
                        ChoiceRow(option: option, isSelected: selection.contains(option.id)) {
                            toggle(option.id)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 440)
        }
    }

    private func toggle(_ id: String) {
        if multiple {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else {
            selection = [id]
        }
    }
}

private struct ChoiceRow: View {
    let option: Option
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: option.icon)
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 26)
                Text(option.title)
                    .font(.system(size: 17, weight: .medium, design: .rounded))
                Spacer()
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Color.white : Theme.sand)
            }
            .foregroundStyle(isSelected ? Color.white : Theme.ink)
            .padding(.horizontal, 18)
            .frame(height: 60)
            .background(isSelected ? Theme.ink : Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isSelected ? Theme.ink : Theme.sand, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isSelected)
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}

/// Two hands that cycle through chord shapes, used on the welcome and building pages.
private struct AnimatedHands: View {
    private let shapes: [FingerState] = [
        FingerState(index: true),
        FingerState(index: true, middle: true),
        FingerState(index: true, middle: true, ring: true),
        FingerState(index: true, middle: true, ring: true, pinky: true),
        FingerState(thumb: true, index: true, middle: true, ring: true, pinky: true)
    ]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.9)) { timeline in
            let tick = Int(timeline.date.timeIntervalSinceReferenceDate / 0.9)
            HStack(spacing: 26) {
                HandShapeView(fingers: shapes[tick % shapes.count], color: Theme.ink, thumbOnRight: true)
                    .frame(width: 96, height: 108)
                HandShapeView(fingers: shapes[(tick + 2) % shapes.count], color: Theme.rose)
                    .frame(width: 96, height: 108)
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: tick)
        }
    }
}

// MARK: - Pages

private struct WelcomePage: View {
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            AnimatedHands()
                .padding(.bottom, 36)
            Text("Handtone")
                .font(Theme.display(46))
                .foregroundStyle(Theme.ink)
            Text("Play music with just your hands.")
                .font(.system(size: 19, design: .rounded))
                .foregroundStyle(Theme.inkSoft)
                .padding(.top, 10)
            Spacer()
            Button("Get started", action: onStart)
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct ComparePage: View {
    let onContinue: () -> Void

    var body: some View {
        PageLayout(title: "Skip the months of practice",
                   subtitle: "Most people give up on an instrument before their first song. Handtone starts with music.",
                   onContinue: onContinue) {
            VStack(spacing: 12) {
                compareCard(title: "A new instrument", icon: "guitars", tint: Theme.inkSoft, background: Color.white,
                            lines: ["Buy the instrument", "Learn where every note is",
                                    "Weeks before your first song"])
                compareCard(title: "Handtone", icon: "hand.raised.fingers.spread", tint: Color.white,
                            background: Theme.ink,
                            lines: ["Just your iPhone", "Your fingers pick the chord",
                                    "Your first chord in seconds"])
            }
        }
    }

    private func compareCard(title: String, icon: String, tint: Color, background: Color,
                             lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(Theme.label(17, weight: .bold))
            ForEach(lines, id: \.self) { line in
                Text("·  \(line)")
                    .font(.system(size: 15, design: .rounded))
                    .opacity(0.85)
            }
        }
        .foregroundStyle(tint)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.sand, lineWidth: 1))
    }
}

private struct CameraPage: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        let denied = model.cameraAccess == .denied
        PageLayout(title: denied ? "Camera is turned off" : "Let Handtone see your hands",
                   subtitle: denied
                       ? "Handtone can't play without the camera. Turn on Camera for Handtone in Settings."
                       : "The camera is how Handtone reads your fingers and turns them into chords.",
                   buttonTitle: denied ? "Open Settings" : "Allow camera",
                   onContinue: {
                       if denied { model.openSystemSettings() } else { model.requestCameraAccess() }
                   }) {
            VStack(spacing: 18) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 76, weight: .light))
                    .foregroundStyle(Theme.rose)
                Label("Video never leaves your iPhone", systemImage: "lock")
                    .font(Theme.label(15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text("Nothing is recorded unless you press record.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            .frame(maxWidth: .infinity)
        }
    }
}

private struct SetupPage: View {
    let onContinue: () -> Void

    var body: some View {
        PageLayout(title: "Get set up", subtitle: "Ten seconds now saves a lot of frustration.",
                   buttonTitle: "I'm ready", onContinue: onContinue) {
            VStack(alignment: .leading, spacing: 18) {
                tip("iphone", "Prop your iPhone up, or hold it out in front of you")
                tip("ruler", "Stay about an arm's length from the camera")
                tip("sun.max", "Good light, palms facing the camera")
                tip("speaker.wave.2", "Use the speaker: Bluetooth headphones add a delay")
            }
        }
    }

    private func tip(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Theme.rose)
                .frame(width: 44, height: 44)
                .background(Color.white, in: Circle())
            Text(text)
                .font(.system(size: 16, design: .rounded))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The real thing: the camera opens and the player makes their first chord.
private struct FirstChordStep: View {
    @EnvironmentObject private var model: AppModel
    @Binding var chordName: String?
    let onContinue: () -> Void

    @State private var canSkip = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.cameraAccess == .authorized {
                CameraPreview(camera: model.camera)
                    .ignoresSafeArea()
                HandOverlay(live: model.live)
                    .ignoresSafeArea()
                ChordDetector(live: model.live, key: model.settings.key) { name in
                    if chordName == nil {
                        chordName = name
                    }
                }
            }

            VStack(spacing: 0) {
                instructionCard
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                Spacer()
                ChordWave(live: model.live, key: model.settings.key)
                    .frame(height: 90)
                    .padding(.bottom, 12)
                bottom
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
        }
        .onAppear {
            model.liveDemo = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { canSkip = true }
        }
        .onDisappear { model.liveDemo = false }
        .sensoryFeedback(.success, trigger: chordName)
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: chordName)
    }

    @ViewBuilder
    private var instructionCard: some View {
        if let name = chordName {
            VStack(spacing: 6) {
                Text("You just played")
                    .font(Theme.label(15, weight: .medium))
                    .foregroundStyle(Theme.inkSoft)
                Text(name)
                    .font(Theme.display(34))
                    .foregroundStyle(Theme.ink)
                Text("Try more fingers on your left hand for other chords.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
                    .multilineTextAlignment(.center)
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .glassCard()
            .transition(.scale(scale: 0.9).combined(with: .opacity))
        } else {
            VStack(spacing: 14) {
                Text("Play your first chord")
                    .font(Theme.display(26))
                    .foregroundStyle(Theme.ink)
                HStack(spacing: 22) {
                    handHint(fingers: FingerState(index: true), color: Theme.ink, thumbOnRight: true,
                             text: "Left hand:\none finger up")
                    handHint(fingers: FingerState(index: true), color: Theme.rose, thumbOnRight: false,
                             text: "Right hand:\nraise it to play")
                }
                Text("Show both palms to the camera.")
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .glassCard()
        }
    }

    private func handHint(fingers: FingerState, color: Color, thumbOnRight: Bool, text: String) -> some View {
        VStack(spacing: 6) {
            HandShapeView(fingers: fingers, color: color, thumbOnRight: thumbOnRight)
                .frame(width: 58, height: 66)
            Text(text)
                .font(Theme.label(13, weight: .semibold))
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var bottom: some View {
        if chordName != nil {
            Button("Continue", action: onContinue)
                .buttonStyle(PrimaryButtonStyle())
        } else if model.cameraAccess != .authorized || canSkip {
            Button("Skip for now", action: onContinue)
                .buttonStyle(SecondaryButtonStyle())
        } else {
            Color.clear.frame(height: 46)
        }
    }
}

/// Watches the live frames and reports the first chord that sounds steadily for a moment.
private struct ChordDetector: View {
    @ObservedObject var live: LiveState
    let key: MusicalKey
    let onChord: (String) -> Void

    @State private var soundingSince: Date?

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .onReceive(live.$frame) { frame in
                guard frame.instrument.isSounding, let chord = frame.instrument.chord else {
                    soundingSince = nil
                    return
                }
                let now = Date()
                if let since = soundingSince {
                    if now.timeIntervalSince(since) > 0.6 {
                        onChord(MusicTheoryName.root(of: chord, key: key))
                    }
                } else {
                    soundingSince = now
                }
            }
    }
}

/// The chord's name for "You just played C major".
private enum MusicTheoryName {
    static func root(of chord: ChordSpec, key: MusicalKey) -> String {
        Music.noteName(degree: chord.degree, key: key) + (chord.isMajor ? " major" : " minor")
    }
}

private struct BuildingPage: View {
    let onFinished: () -> Void

    @State private var fraction: Double = 0
    private let lines = ["Choosing a key that suits you", "Picking your first song", "Building your 7-day plan"]

    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                Circle().stroke(Theme.sand, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(Theme.rose, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(Int(fraction * 100))%")
                    .font(Theme.display(30))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.numericText())
            }
            .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                    let done = fraction >= Double(index + 1) / Double(lines.count)
                    Label(line, systemImage: done ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16, design: .rounded))
                        .foregroundStyle(done ? Theme.ink : Theme.inkSoft)
                }
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .task {
            for step in 1...30 {
                try? await Task.sleep(nanoseconds: 80_000_000)
                withAnimation(.linear(duration: 0.08)) { fraction = Double(step) / 30 }
            }
            try? await Task.sleep(nanoseconds: 350_000_000)
            onFinished()
        }
    }
}

private struct PlanPage: View {
    let profile: OnboardingProfile
    let songs: [Song]
    let onContinue: () -> Void

    var body: some View {
        PageLayout(title: "Your plan is ready",
                   subtitle: "Built from your answers. Ten minutes a day is plenty.",
                   onContinue: onContinue) {
            VStack(spacing: 12) {
                planRow(day: "Day 1", songID: profile.startSongID, note: "Your first progression")
                planRow(day: "Day 3", songID: middleSongID, note: "A whole song, start to finish")
                planRow(day: "Day 7", songID: profile.goalSongID, note: "Your goal song", highlight: true)
            }
        }
    }

    private var middleSongID: String {
        let candidates = ["twinkle", "saints", "ode-to-joy"]
        return candidates.first { $0 != profile.startSongID && $0 != profile.goalSongID } ?? "twinkle"
    }

    private func planRow(day: String, songID: String, note: String, highlight: Bool = false) -> some View {
        let title = songs.first { $0.id == songID }?.title ?? songID
        return HStack(spacing: 14) {
            Text(day)
                .font(Theme.label(13, weight: .bold))
                .foregroundStyle(highlight ? Color.white : Theme.rose)
                .frame(width: 58, height: 34)
                .background(highlight ? Theme.rose : Theme.blush.opacity(0.6), in: Capsule())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text(note)
                    .font(.system(size: 14, design: .rounded))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer()
        }
        .padding(16)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(highlight ? Theme.rose : Theme.sand, lineWidth: highlight ? 1.5 : 1))
    }
}

private struct RatingPage: View {
    let onContinue: () -> Void

    var body: some View {
        PageLayout(title: "Help Handtone grow",
                   subtitle: "Handtone is made by one independent developer. A rating helps other people find it.",
                   onContinue: onContinue) {
            HStack(spacing: 8) {
                ForEach(0..<5) { _ in
                    Image(systemName: "star.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(Theme.rose)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}
