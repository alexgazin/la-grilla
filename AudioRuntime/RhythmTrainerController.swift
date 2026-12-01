import Foundation
import QuartzCore
import MusicDomain

/// 57 · One rhythm-trainer take: a one-bar count-in and the click (played by the audio engine
/// as a throwaway project, so the song is never touched), taps timestamped on the media clock,
/// and the score. The engine's play position anchors the clock: tick 0 is placed at the
/// earliest `now − position` seen, which removes the start-up delay and buffer jitter.
/// Microphone onsets are not used: the live input only records to files, it has no buffer tap
/// to listen to, so taps on the screen are the input.
@MainActor @Observable final class RhythmTrainerController {
    enum Phase: Equatable { case idle, countIn(Int), playing, finished }

    struct LiveHit: Identifiable, Equatable {
        let id: Int
        /// Seconds from the first downbeat.
        let time: Double
        let kind: RhythmStrokeKind
        /// Offset from the nearest stroke (latency taken off), or nil when no stroke is near.
        let offsetMs: Double?
    }

    static let progressKey = "trainer.progress.v1"
    /// UI tests: Start scores a canned take at once (`RhythmScorer.fixtureHits`).
    static var fixture: Bool { ProcessInfo.processInfo.arguments.contains("--trainer-fixture") }

    private(set) var phase: Phase = .idle
    private(set) var score: RhythmScore?
    private(set) var live: [LiveHit] = []
    /// The grid step being played (for the lane and the target on the map), nil outside a take.
    private(set) var currentStep: Int?
    private(set) var progress: RhythmProgress
    /// How many times the pattern repeats in a take.
    private(set) var passes = 2
    private(set) var bpm = 80.0

    @ObservationIgnored private var exercise: RhythmExercise?
    @ObservationIgnored private var hits: [RhythmHit] = []
    @ObservationIgnored private var anchor: Double?
    @ObservationIgnored private var startedAt = 0.0
    @ObservationIgnored private var latencyMs = 0.0
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private weak var session: Session?

    init() { progress = Self.loadProgress() }

    var isRunning: Bool { if case .countIn = phase { return true }; return phase == .playing }

    /// The pattern repeats so a take lasts about four bars.
    static func passes(for exercise: RhythmExercise) -> Int { exercise.bars == 1 ? 4 : 2 }

    func start(_ exercise: RhythmExercise, bpm: Int, guide: Bool, session: Session) {
        stop()
        self.session = session
        self.exercise = exercise
        self.bpm = Double(min(200, max(40, bpm)))
        passes = Self.passes(for: exercise)
        hits = []; live = []; score = nil; anchor = nil
        latencyMs = Double(session.routeLatencyDisplay.milliseconds)
        if Self.fixture {
            hits = RhythmScorer.fixtureHits(exercise, bpm: self.bpm, passes: passes)
            latencyMs = 0
            finish()
            return
        }
        let project: Project
        do { project = try RhythmClick.project(exercise, bpm: Int(self.bpm), passes: passes, guide: guide) }
        catch { session.message = error.localizedDescription; return }
        guard session.holdPreview(project, range: 0..<project.length) else {
            if session.message == nil { session.message = NSLocalizedString("The click could not start. Stop recording or playback and try again.", comment: "Rhythm trainer") }
            return
        }
        startedAt = CACurrentMediaTime()
        phase = .countIn(4)
        Luz.Haptics.transportStart()
        clock = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled, self.tick() {
                try? await Task.sleep(for: .milliseconds(8))
            }
        }
    }

    /// One look at the engine clock; false when the take is over.
    private func tick() -> Bool {
        guard let session, let exercise else { return false }
        session.audio.refreshClock()
        let now = CACurrentMediaTime()
        if session.audio.playing, session.harmonyPreview {
            let candidate = now - session.audio.tick / Double(ppq) * 60 / bpm
            anchor = min(anchor ?? candidate, candidate)
        } else if now - startedAt > 1.5 && anchor == nil {
            // The click never started (the route changed, another sheet took the audio).
            stop()
            session.message = NSLocalizedString("The click could not start. Stop recording or playback and try again.", comment: "Rhythm trainer")
            return false
        }
        let elapsed = now - (anchor ?? startedAt)
        let countIn = RhythmClick.countInSeconds(bpm: bpm)
        let beat = 60 / bpm
        if elapsed < countIn {
            let next = Phase.countIn(max(1, 4 - Int(max(0, elapsed) / beat)))
            if phase != next { phase = next }
            if currentStep != nil { currentStep = nil }
            return true
        }
        let position = elapsed - countIn
        let end = RhythmClick.takeSeconds(exercise, bpm: bpm, passes: passes) + RhythmScorer.okMs / 1000 + 0.05
        guard position < end else { finish(); return false }
        if phase != .playing { phase = .playing }
        let step = Int(position / exercise.stepSeconds(bpm: bpm)) % exercise.totalSteps
        if currentStep != step { currentStep = step }
        return true
    }

    /// A tap on the map. `timestamp` is the touch's own time (the media clock).
    func tap(_ kind: RhythmStrokeKind, at timestamp: TimeInterval) {
        session?.audio.pad(kind == .dum ? 0 : 5, velocity: kind == .dum ? 104 : 84)
        guard isRunning, let exercise else { return }
        let time = timestamp - (anchor ?? startedAt) - RhythmClick.countInSeconds(bpm: bpm)
        // Taps well before the first downbeat belong to the count-in.
        guard time > -RhythmScorer.okMs / 1000 * 1.5 else { return }
        hits.append(RhythmHit(time: time, kind: kind))
        let heard = time - latencyMs / 1000
        let nearest = RhythmScorer.expected(exercise, bpm: bpm, passes: passes).map { (heard - $0.time) * 1000 }.min { abs($0) < abs($1) }
        let offset = nearest.flatMap { abs($0) <= RhythmScorer.okMs ? $0 : nil }
        live.append(LiveHit(id: live.count, time: time, kind: kind, offsetMs: offset))
    }

    private func finish() {
        clock?.cancel(); clock = nil
        if session?.harmonyPreview == true { session?.endHarmonyPreview() }
        currentStep = nil
        guard let exercise else { phase = .idle; return }
        let result = RhythmScorer.score(exercise, hits: hits, bpm: bpm, latencyMs: latencyMs, passes: passes)
        score = result
        phase = .finished
        progress.record(result, exercise: exercise, bpm: Int(bpm))
        Self.save(progress)
        if result.stars >= 2 { Luz.Haptics.success() } else { Luz.Haptics.warning() }
    }

    /// Ends a take without a score (the sheet closed, Stop, another exercise).
    func stop() {
        clock?.cancel(); clock = nil
        if isRunning, session?.harmonyPreview == true { session?.endHarmonyPreview() }
        if isRunning { phase = .idle }
        currentStep = nil
    }

    /// Back to the exercise's start screen.
    func reset() { stop(); score = nil; live = []; phase = .idle }

    // MARK: Progress (UserDefaults, never in a project)

    static func loadProgress(_ defaults: UserDefaults = .standard) -> RhythmProgress {
        guard let data = defaults.data(forKey: progressKey), let value = try? JSONDecoder().decode(RhythmProgress.self, from: data) else { return RhythmProgress() }
        return value
    }
    static func save(_ progress: RhythmProgress, _ defaults: UserDefaults = .standard) {
        // UI tests start from a clean slate every launch and leave nothing behind.
        guard !ProcessInfo.processInfo.arguments.contains("--uitesting") else { return }
        if let data = try? JSONEncoder().encode(progress) { defaults.set(data, forKey: progressKey) }
    }
}
