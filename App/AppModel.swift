import AVFoundation
import Combine
import GestureCore
import SwiftUI
import UIKit

/// Per-frame data for the views that redraw with the camera (overlays, chord display, lesson).
/// Kept separate from `AppModel` so the rest of the UI is not rebuilt 30 times a second.
final class LiveState: ObservableObject {
    @Published var frame = FramePipeline.Snapshot()
}

/// The app's single source of truth. Used from the main thread.
final class AppModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable {
        case play, learn
        var id: String { rawValue }
    }

    enum CameraAccess {
        case unknown, authorized, denied
    }

    @Published var tab: Tab = .play { didSet { syncPipeline() } }
    @Published var settings: AppSettings {
        didSet {
            guard settings != oldValue else { return }
            settings.save()
            camera.setRotationOffset(settings.cameraRotation)
            syncPipeline()
        }
    }
    @Published private(set) var activeSong: Song?
    @Published private(set) var cameraAccess: CameraAccess = .unknown
    @Published private(set) var isFrontCamera = true
    @Published var message: String?
    /// The first-launch questions and the first chord have been completed.
    @Published private(set) var onboardingDone = UserDefaults.standard.bool(forKey: AppModel.onboardingKey)
    /// The onboarding's live "first chord" step: camera and sound run although the app is still locked.
    @Published var liveDemo = false {
        didSet { if liveDemo != oldValue { updateEngines() } }
    }

    let live = LiveState()
    let camera: CameraController
    let audio: AudioEngine
    let pipeline: FramePipeline
    let progress = ProgressStore()
    let media = MediaRecorder()
    let songs: [Song]

    private var isActive = false
    /// True while onboarding or the paywall covers the instrument. Camera and sound stay off then,
    /// except during the live demo.
    private var instrumentLocked = true
    private var enginesRunning = false

    private static let onboardingKey = "handtone.onboardingDone.v1"

    init() {
        let camera = CameraController()
        let audio = AudioEngine()
        let pipeline = FramePipeline(audio: audio, queue: camera.videoQueue)
        self.camera = camera
        self.audio = audio
        self.pipeline = pipeline
        let savedSettings = AppSettings.load()
        settings = savedSettings
        camera.setRotationOffset(savedSettings.cameraRotation)

        // Built-in lessons, plus any extra ones shipped as Songs.json in the app bundle.
        var library = SongLibrary.builtIn
        if let url = Bundle.main.url(forResource: "Songs", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            let known = Set(library.map { $0.id })
            library.append(contentsOf: SongLibrary.decode(data).filter { !known.contains($0.id) })
        }
        songs = library

        camera.onFrame = { pixelBuffer, time, isMirrored in
            pipeline.process(pixelBuffer: pixelBuffer, time: time, isMirrored: isMirrored)
        }
        camera.onPositionChange = { [weak self] front in
            self?.isFrontCamera = front
        }
        camera.onError = { [weak self] text in
            self?.message = text
        }
        media.onError = { [weak self] text in
            self?.message = text
        }
        media.audioFormat = { [weak audio] in audio?.outputFormat }
        media.setAudioTap = { [weak audio] handler in audio?.setRecordingTap(handler) }
        pipeline.media = media
        pipeline.onSnapshot = { [weak self] snapshot in
            self?.receive(snapshot)
        }
    }

    // MARK: Lifecycle

    /// Call when the app becomes active.
    func activate() {
        isActive = true
        UIApplication.shared.isIdleTimerDisabled = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            cameraAccess = .authorized
            updateEngines()
        case .notDetermined:
            cameraAccess = .unknown
        default:
            cameraAccess = .denied
        }
    }

    /// Call when the app leaves the foreground.
    func deactivate() {
        isActive = false
        UIApplication.shared.isIdleTimerDisabled = false
        media.stopVideo()
        syncPipeline()
        camera.stop()
        audio.stop()
        enginesRunning = false
    }

    func requestCameraAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.cameraAccess = granted ? .authorized : .denied
                self.updateEngines()
            }
        }
    }

    func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    /// Lock or unlock the instrument (onboarding and paywall lock it).
    func setInstrumentLocked(_ locked: Bool) {
        guard locked != instrumentLocked else { return }
        instrumentLocked = locked
        updateEngines()
    }

    func completeOnboarding(_ profile: OnboardingProfile) {
        profile.save()
        UserDefaults.standard.set(true, forKey: AppModel.onboardingKey)
        liveDemo = false
        onboardingDone = true
    }

    /// Camera and sound run only while the app is in front, the camera is allowed, and the
    /// instrument is unlocked (or the onboarding demo is showing).
    private func updateEngines() {
        let wanted = isActive && cameraAccess == .authorized && (!instrumentLocked || liveDemo)
        if wanted && !enginesRunning {
            enginesRunning = true
            camera.start()
            audio.start()
            if let problem = audio.lastError {
                message = "Sound could not start: \(problem)"
            }
        } else if !wanted && enginesRunning {
            enginesRunning = false
            media.stopVideo()
            camera.stop()
            audio.stop()
        }
        syncPipeline()
    }

    // MARK: Actions

    func switchCamera() {
        camera.switchCamera()
    }

    func startLesson(_ song: Song) {
        activeSong = song
        pipeline.startLesson(song)
        syncPipeline()
    }

    func endLesson() {
        activeSong = nil
        pipeline.endLesson()
        syncPipeline()
    }

    // MARK: Pipeline

    private func syncPipeline() {
        let activity: FramePipeline.Activity
        if !isActive || cameraAccess != .authorized || (instrumentLocked && !liveDemo) {
            activity = .idle
        } else if liveDemo {
            activity = .play
        } else {
            switch tab {
            case .play: activity = .play
            case .learn: activity = activeSong == nil ? .idle : .lesson
            }
        }
        let settings = self.settings
        pipeline.update { target in
            target.activity = activity
            target.engine = settings.engineConfig
            target.voice = settings.voice
            target.masterGain = settings.outputGain
            target.showDots = settings.showSkeleton
            target.watermark = settings.watermark
        }
    }

    private func receive(_ snapshot: FramePipeline.Snapshot) {
        live.frame = snapshot

        if let lesson = snapshot.lesson, lesson.total > 0 {
            progress.record(Double(lesson.matched) / Double(lesson.total), for: lesson.songID)
        }
    }
}
