import Combine
import AVFoundation
import UIKit

/// How fast recordings play. One speed for every notebook, kept from one playback to the next.
enum PlaybackSpeed {
    static let choices: [Double] = [0.75, 1, 1.25, 1.5, 2]

    static func saved(in defaults: UserDefaults) -> Double {
        let speed = defaults.double(forKey: SettingsKey.playbackSpeed)
        return choices.contains(speed) ? speed : 1
    }

    static func label(_ speed: Double) -> String {
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

/// Why a recording ended without Stop, told in the editor when the iPad is back in hand.
enum RecordingStop: Sendable {
    case locked, windowClosed, coverClosed, interrupted, failed, quit

    func message(at seconds: TimeInterval) -> String {
        let time = Self.clock(seconds)
        return switch self {
        case .locked: String(localized: "Recording stopped at \(time) when the notebook locked.")
        case .windowClosed: String(localized: "Recording stopped at \(time) when its window was closed.")
        case .coverClosed: (Device.isMac
            ? String(localized: "Recording stopped at \(time) when the Mac's lid was closed.")
            : String(localized: "Recording stopped at \(time) when the iPad's cover was closed."))
        case .interrupted: String(localized: "Recording stopped at \(time) when another app needed the microphone.")
        case .failed: String(localized: "Recording stopped at \(time) because the audio couldn't be written. What came before is kept.")
        case .quit: String(localized: "Recording stopped at \(time) when OwlLuna quit. What came before is kept.")
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let whole = seconds.isFinite ? Int(max(seconds, 0)) : 0
        return Duration.seconds(whole).formatted(.time(pattern: whole >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }
}

/// A recording carries on with the iPad locked or another app in front, but nothing is recorded behind a notebook's lock.
enum BackgroundRecording {
    /// The stop due as the notebook's window moves or its lock changes; nil while the recording carries on.
    static func stop(locked: Bool, inBackground: Bool) -> RecordingStop? {
        locked && inBackground ? .locked : nil
    }

    /// Only a recording the iPad locking would stop keeps it awake; any other would just drain the battery.
    static func keepsAwake(locked: Bool) -> Bool { locked }
}

/// Records and plays audio attached to a notebook. Files go into the package's `assets/`; entries into the manifest.
@MainActor
final class NotebookRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    /// F04 录制暂停 (distinct from playback `isPaused`): effective
    /// time stops accumulating while paused.
    @Published private(set) var recordingPaused = false
    /// F04 中断封存: an interruption sealed the recorded segment;
    /// the mic stays off until the user taps 继续录音 or 完成.
    @Published private(set) var interruptionSealed = false
    @Published private(set) var sealedMessage: String?
    /// F04 标记: effective milliseconds marked during this recording.
    @Published private(set) var recordingMarks: [Int64] = []
    /// Called before the mic opens so a playing course video pauses
    /// instead of being recorded through the speaker (F04). The
    /// editor wires this to the video player; a notification is
    /// posted as well for any other listener.
    var onRecordingWillStart: (() -> Void)?
    private var pauseStartedAt: Date?
    private var pauseIntervals: [(start: Date, end: Date)] = []
    private var sealedSegments: [RecordingEntry] = []
    private var activePart: RecordingEntry?
    private var partMarkIndex = 0
    private var segmentBaseDuration: TimeInterval = 0
    /// Whole seconds recorded, all the record button shows, so it is redrawn once a second.
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var playingID: UUID?
    /// How far into the recording playback is, and whether it is waiting there.
    @Published private(set) var currentTime: TimeInterval = 0
    @Published private(set) var isPaused = false
    @Published private(set) var speed: Double
    @Published var errorMessage: String?
    /// Called as playback moves, about ten times a second, and when it is moved by hand.
    var onPlaybackTime: ((TimeInterval) -> Void)?
    private var holdsAtEnd = false
    private var inkedPages: Set<UUID> = []

    private let document: NotebookDocument
    var defaults: UserDefaults
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    /// The entry for the recording being made, already in the manifest as unfinished.
    private var unfinished: RecordingEntry?
    /// The recording being started, until it is. Stopping clears it, so a start overtaken by a close gives up.
    private var startingRecording: UUID?
    private var isInBackground = false
    private var timer: Timer?
    /// The playback being started, until its player exists. Stopping playback clears it, so a start that was
    /// overtaken while the audio session switched gives up.
    private var startingPlayback: UUID?
    /// How far each transcription under way has got, by recording.
    @Published private(set) var transcribing: [UUID: Double] = [:]
    var transcriber: any SpeechTranscribing = Transcription.transcriber
    /// Called once a transcript has been written or removed, so search can pick it up.
    var onTranscriptChange: (() -> Void)?
    private var transcriptTasks: [UUID: Task<Void, Never>] = [:]
    private var transcripts: [String: Transcript] = [:]
    private var transcriptTextChange: Task<Void, Never>?

    init(document: NotebookDocument, defaults: UserDefaults = .standard) {
        self.document = document
        self.defaults = defaults
        speed = PlaybackSpeed.saved(in: defaults)
        super.init()
        document.recorder = self
        NotificationCenter.default.addObserver(self, selector: #selector(sessionInterrupted), name: AVAudioSession.interruptionNotification, object: nil)
    }

    deinit {
        Task { @MainActor in
            IdleTimer.shared.refresh()
            AudioSessionOwner.shared.refresh()
        }
    }

    /// iPadOS took the microphone away (a call, another app's sound, a cover closing): what was recorded is saved there.
    @objc private nonisolated func sessionInterrupted(_ notification: Notification) {
        let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        guard raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:)) == .began else { return }
        let reason = (notification.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt).flatMap(AVAudioSession.InterruptionReason.init(rawValue:))
        let stop: RecordingStop = reason == .builtInMicMuted ? .coverClosed : .interrupted
        // F04: seal what was recorded and ask, instead of ending the
        // recording outright. Recovery never reopens the mic alone.
        Task { @MainActor in self.sealInterruption(because: stop) }
    }

    var recordings: [RecordingEntry] { document.manifest.recordings }
    var isReadOnly: Bool { document.isReadOnly }

    /// A page was written on. While recording, the entry remembers which, so a replay knows where to look.
    func noteInk(onPage pageID: UUID) {
        if isRecording { inkedPages.insert(pageID) }
    }

    /// The editor's window went to the background, the iPad locking or another app coming to the front, or came back.
    func noteWindow(inBackground: Bool) {
        isInBackground = inBackground
        keepToTheLock()
    }

    func noteLockChanged() {
        keepToTheLock()
    }

    private var lockStop: RecordingStop? {
        BackgroundRecording.stop(locked: document.manifest.library.isLocked, inBackground: isInBackground)
    }

    /// Behind a notebook's lock a recording stops and playback waits; until then the recording keeps the iPad awake.
    private func keepToTheLock() {
        if let stop = lockStop {
            stopRecording(because: stop)
            pauseAndLetGo()
        }
        IdleTimer.shared.hold(isRecording && BackgroundRecording.keepsAwake(locked: document.manifest.library.isLocked), by: self)
    }

    /// Playback, or a playback being started, waits where it is, and the session is let go so other apps' sound can come back.
    private func pauseAndLetGo() {
        startingPlayback = nil
        pause()
        AudioSessionOwner.shared.releasePlayback(by: self)
    }

    func startRecording() {
        guard !document.isReadOnly, !document.isSetAside, !isRecording, startingRecording == nil else { return }
        onRecordingWillStart?()
        NotificationCenter.default.post(
            name: Notification.Name("OwlRecordingWillStart"), object: self)
        let request = UUID()
        startingRecording = request
        Task {
            defer { if startingRecording == request { startingRecording = nil } }
            guard await legacyRecordPermission() else {
                errorMessage = (Device.isMac
                    ? String(localized: "Microphone access is off. Turn it on in System Settings › Privacy & Security › Microphone.")
                    : String(localized: "Microphone access is off. Turn it on in Settings › Privacy & Security › Microphone."))
                return
            }
            do {
                guard startingRecording == request, !document.isReadOnly, !document.isSetAside else { return }
                endPlayer()
                let claimed = try await AudioSessionOwner.shared.claimRecording(for: self)
                stopPlayback()
                guard claimed else {
                    if startingRecording == request { startingRecording = nil }
                    errorMessage = String(localized: "Only one notebook can record at a time. Stop the other recording first.")
                    return
                }
                if document.isSetAside || document.isReadOnly { startingRecording = nil }
                guard startingRecording == request, recorder == nil else {
                    if startingRecording == nil, recorder == nil { AudioSessionOwner.shared.releaseRecording(by: self) }
                    return
                }
                startingRecording = nil
                stopPlayback()
                try FileManager.default.createDirectory(at: document.package.assetsDirectory, withIntermediateDirectories: true)
                let (recorder, file) = try makeRecorder()
                recorder.delegate = self
                self.recorder = recorder
                var entry = RecordingEntry(id: UUID(), file: file, createdAt: .now, duration: 0)
                entry.startedAt = entry.createdAt
                unfinished = entry
                activePart = entry
                partMarkIndex = 0
                document.beginRecording(entry)
                inkedPages = []
                recordingPaused = false
                interruptionSealed = false
                sealedMessage = nil
                recordingMarks = []
                pauseIntervals = []
                pauseStartedAt = nil
                sealedSegments = []
                segmentBaseDuration = 0
                isRecording = true
                elapsed = 0
                startTimer()
                keepToTheLock()
            } catch {
                if startingRecording == request { startingRecording = nil }
                if recorder == nil { AudioSessionOwner.shared.releaseRecording(by: self) }
                if player == nil { AudioSessionOwner.shared.releasePlayback(by: self) }
                errorMessage = String(localized: "Recording couldn't start: \(error.localizedDescription)")
            }
        }
    }

    /// Records to a file a cut-off recording can be read back from, or to an `.m4a` as before if that can't be made.
    private func makeRecorder() throws -> (AVAudioRecorder, String) {
        let file = "\(UUID().uuidString).\(RecordingFile.recordingExtension)"
        if let recorder = try? AVAudioRecorder(url: document.package.assetURL(file), settings: RecordingFile.settings), recorder.record() {
            return (recorder, file)
        }
        let fallback = "\(UUID().uuidString).m4a"
        let recorder = try AVAudioRecorder(url: document.package.assetURL(fallback), settings: RecordingFile.settings)
        guard recorder.record() else { throw ImportError.unreadable }
        return (recorder, fallback)
    }

    /// Effective recorded time: pauses never accumulate (F04).
    var effectiveSeconds: TimeInterval {
        segmentBaseDuration + (recorder?.currentTime ?? 0)
    }
    var effectiveMilliseconds: Int64 {
        Int64(max(0, effectiveSeconds) * 1_000 + 0.5)
    }
    /// The stamp written onto ink/text/image created right now.
    var currentStamp: (recordingID: UUID, milliseconds: Int64)? {
        guard isRecording, let unfinished else { return nil }
        return (unfinished.id, effectiveMilliseconds)
    }

    func pauseRecording() {
        guard isRecording, !recordingPaused, let recorder else { return }
        recorder.pause()
        recordingPaused = true
        pauseStartedAt = .now
        elapsed = effectiveSeconds.rounded(.down)
    }

    func resumeRecording() {
        guard isRecording, !document.isReadOnly, !document.isSetAside,
              recordingPaused || interruptionSealed else { return }
        if interruptionSealed {
            // A sealed segment cannot be appended to; the next
            // segment is a new file, merged on 完成.
            do {
                let (next, file) = try makeRecorder()
                next.delegate = self
                recorder = next
                var part = RecordingEntry(id: UUID(), file: file, createdAt: .now, duration: 0)
                part.startedAt = part.createdAt
                part.extra["owlPartOf"] = unfinished.map { .string($0.id.uuidString) }
                activePart = part
                partMarkIndex = recordingMarks.count
                document.beginRecording(part)
                interruptionSealed = false
                sealedMessage = nil
                recordingPaused = false
                if let pauseStartedAt {
                    pauseIntervals.append((pauseStartedAt, .now))
                    self.pauseStartedAt = nil
                }
                startTimer()
            } catch {
                errorMessage = String(localized: "Recording couldn't resume: \(error.localizedDescription)")
            }
            return
        }
        guard let recorder, recorder.record() else { return }
        recordingPaused = false
        if let pauseStartedAt {
            pauseIntervals.append((pauseStartedAt, .now))
            self.pauseStartedAt = nil
        }
    }

    /// F04 标记 at the current effective moment.
    @discardableResult
    func addRecordingMark() -> Int64? {
        guard isRecording else { return nil }
        let ms = effectiveMilliseconds
        if recordingMarks.last != ms { recordingMarks.append(ms) }
        return ms
    }

    private func sealPart(duration: TimeInterval) {
        guard var part = activePart else { return }
        activePart = nil
        part.duration = duration.isFinite ? max(0, duration) : 0
        part.createdAt = .now
        part.extra["owlPartOf"] = unfinished.map { .string($0.id.uuidString) }
        part.inkedPages = Array(inkedPages)
        let offset = Int64(segmentBaseDuration * 1000 + 0.5)
        part.marksMs = recordingMarks.dropFirst(partMarkIndex).map { max(0, $0 - offset) }
        let start = part.startedAt
        part.pauseIntervals = pauseIntervals.filter { $0.start >= start }
        sealedSegments.append(part)
        document.checkpointRecordingPart(part)
        segmentBaseDuration += part.duration
    }

    /// Seal the current segment after an interruption. The entry
    /// stays unfinished, the mic is off, and the user chooses
    /// 继续录音 (new segment) or 完成 (stopRecording).
    func sealInterruption(because reason: RecordingStop) {
        // Duplicate interruption notifications do not mean "finish".
        guard isRecording, !interruptionSealed, let recorder, activePart != nil else { return }
        let duration = recorder.isRecording || recordingPaused
            ? recorder.currentTime : elapsed - segmentBaseDuration
        recorder.delegate = nil
        recorder.stop()
        self.recorder = nil
        sealPart(duration: duration)
        elapsed = segmentBaseDuration.rounded(.down)
        recordingPaused = true
        interruptionSealed = true
        pauseStartedAt = .now
        sealedMessage = reason.message(at: segmentBaseDuration)
            + " 已封存，可继续录音或完成。"
        stopTimer()
        saveStoppedRecording()
    }

    /// Stops and keeps what was recorded. A `reason` is for a stop the user didn't ask for, which the editor then tells them about.
    func stopRecording(because reason: RecordingStop? = nil) {
        startingRecording = nil
        guard var entry = unfinished, recorder != nil || interruptionSealed
        else { return }
        if let recorder {
            let duration = recorder.currentTime
            recorder.delegate = nil
            recorder.stop()
            sealPart(duration: duration)
        }
        let segments = sealedSegments
        self.recorder = nil
        unfinished = nil
        isRecording = false
        recordingPaused = false
        interruptionSealed = false
        sealedMessage = nil
        stopTimer()
        IdleTimer.shared.hold(false, by: self)
        if let pauseStartedAt {
            pauseIntervals.append((pauseStartedAt, .now))
            self.pauseStartedAt = nil
        }
        let duration = segments.reduce(0) { $0 + $1.duration }
        entry.createdAt = .now
        entry.duration = duration
        entry.inkedPages = Array(inkedPages)
        entry.marksMs = recordingMarks
        entry.pauseIntervals = pauseIntervals
        if let reason { document.noteRecordingStopped(reason.message(at: duration)) }
        document.finishRecording(entry, parts: segments) { files, package in
            await Self.mergeSegments(files, in: package)
        }
        // Hold background time during the merge as well as the final save.
        saveStoppedRecording()
        sealedSegments = []
        segmentBaseDuration = 0
        recordingMarks = []
        pauseIntervals = []
        AudioSessionOwner.shared.releaseRecording(by: self)
    }

    /// Concatenate sealed AAC/M4A segments into one M4A asset.
    private static func mergeSegments(_ files: [String],
                                      in package: NotebookPackage) async -> String? {
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(
            withMediaType: .audio,
            preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        var cursor = CMTime.zero
        for file in files {
            let asset = AVURLAsset(url: package.assetURL(file))
            guard let source = try? await asset.loadTracks(
                withMediaType: .audio).first,
                  let range = try? await asset.load(.duration),
                  range.seconds.isFinite, range.seconds > 0 else { return nil }
            do {
                try track.insertTimeRange(
                    CMTimeRange(start: .zero, duration: range),
                    of: source, at: cursor)
                cursor = CMTimeAdd(cursor, range)
            } catch { return nil }
        }
        guard cursor.seconds > 0,
              let exporter = AVAssetExportSession(
                  asset: composition,
                  presetName: AVAssetExportPresetAppleM4A) else { return nil }
        let name = "\(UUID().uuidString).m4a"
        exporter.outputURL = package.assetURL(name)
        exporter.outputFileType = .m4a
        await withCheckedContinuation { continuation in
            exporter.exportAsynchronously {
                continuation.resume()
            }
        }
        guard exporter.status == .completed,
              let seconds = RecordingFile.duration(of: package.assetURL(name)),
              abs(seconds - cursor.seconds) <= 0.25 else {
            try? FileManager.default.removeItem(at: package.assetURL(name))
            return nil
        }
        return name
    }

    /// Letting go of the audio session lets iPadOS suspend an app in the background, so the recording is saved under a background task.
    private func saveStoppedRecording() {
        let document = document
        UIApplication.shared.withBackgroundTime("Save recording") {
            await document.finishPendingWork()
            await document.flush()
        }
    }

    fileprivate func recorderStopped(_ id: ObjectIdentifier, because reason: RecordingStop) {
        guard let recorder, ObjectIdentifier(recorder) == id else { return }
        stopRecording(because: reason)
    }

    /// A player wakes the audio session itself as it gets ready to play, so that is done off the main thread too.
    @concurrent
    private nonisolated static func readyPlayer(for url: URL) async throws -> AVAudioPlayer {
        let player = try AVAudioPlayer(contentsOf: url)
        // A player only takes a rate if it was asked to before getting ready.
        player.enableRate = true
        player.prepareToPlay()
        return player
    }

    /// Playback would switch the shared audio session away from recording, so it waits until recording stops.
    func togglePlayback(_ recording: RecordingEntry) {
        if playingID == recording.id { return stopPlayback() }
        Task { await start(recording) }
    }

    private static var playbackRefused: String { String(localized: "Recordings can't play while another notebook is recording.") }
    private static var playbackFailed: String { String(localized: "This recording couldn't be played.") }

    @discardableResult
    private func start(_ recording: RecordingEntry) async -> Bool {
        guard !isRecording else { return false }
        endPlayer()
        let request = UUID()
        startingPlayback = request
        do {
            guard try await AudioSessionOwner.shared.claimPlayback(for: self) else {
                if startingPlayback == request { startingPlayback = nil }
                errorMessage = Self.playbackRefused
                return false
            }
            let player = try await Self.readyPlayer(for: document.package.assetURL(recording.file))
            let deleted = !recordings.contains { $0.id == recording.id }
            if lockStop != nil || deleted, startingPlayback == request { startingPlayback = nil }
            guard startingPlayback == request, !isRecording else {
                if startingPlayback == nil, self.player == nil { AudioSessionOwner.shared.releasePlayback(by: self) }
                return false
            }
            startingPlayback = nil
            player.delegate = self
            speed = PlaybackSpeed.saved(in: defaults)
            player.rate = Float(speed)
            player.play()
            self.player = player
            playingID = recording.id
            startTimer()
            return true
        } catch {
            if startingPlayback == request { startingPlayback = nil }
            if startingPlayback == nil, player == nil { AudioSessionOwner.shared.releasePlayback(by: self) }
            errorMessage = Self.playbackFailed
            return false
        }
    }

    /// Plays a recording from its start and stays on it when it ends, for replaying it with its ink.
    func beginReplay(_ recording: RecordingEntry) async -> Bool {
        guard await start(recording) else { return false }
        holdsAtEnd = true
        return true
    }

    func pause() {
        guard let player, !isPaused else { return }
        player.pause()
        isPaused = true
        report(player.currentTime)
    }

    /// Playback paused behind a lock, or for another notebook's recording, has let go of the session and takes it back first.
    func resume() {
        guard let player, isPaused else { return }
        if currentTime >= player.duration - 0.05 { player.currentTime = 0 }
        guard AudioSessionOwner.shared.isPlaying(self) else {
            Task {
                do {
                    guard try await AudioSessionOwner.shared.claimPlayback(for: self) else { return errorMessage = Self.playbackRefused }
                } catch {
                    return errorMessage = Self.playbackFailed
                }
                guard self.player === player, isPaused else { return }
                guard lockStop == nil else { return AudioSessionOwner.shared.releasePlayback(by: self) }
                player.play()
                isPaused = false
            }
            return
        }
        player.play()
        isPaused = false
    }

    /// Playback goes on at `speed` from where it is; the position stays in the recording's own time.
    func setSpeed(_ speed: Double) {
        guard PlaybackSpeed.choices.contains(speed) else { return }
        self.speed = speed
        player?.rate = Float(speed)
        defaults.set(speed, forKey: SettingsKey.playbackSpeed)
    }

    /// The rate the sound is playing at, nil when nothing is.
    var playerRate: Float? { player?.rate }

    func seek(to time: TimeInterval) {
        guard let player else { return }
        let target = min(max(time, 0), player.duration)
        player.currentTime = min(target, max(player.duration - 0.01, 0))
        report(target)
    }

    private func report(_ time: TimeInterval) {
        currentTime = time
        onPlaybackTime?(time)
    }

    func stopPlayback() {
        endPlayer()
        AudioSessionOwner.shared.releasePlayback(by: self)
    }

    private func endPlayer() {
        player?.stop()
        player = nil
        startingPlayback = nil
        playingID = nil
        currentTime = 0
        isPaused = false
        holdsAtEnd = false
        if !isRecording { stopTimer() }
    }

    fileprivate func playbackFinished() {
        guard holdsAtEnd, let player else { return stopPlayback() }
        isPaused = true
        report(player.duration)
    }

    /// F04 对象定位播放: start (or seek) at an effective millisecond.
    func play(_ recording: RecordingEntry, atMilliseconds ms: Int64) {
        Task {
            if playingID == recording.id {
                seek(to: Double(ms) / 1_000)
                if isPaused { resume() }
                return
            }
            if await start(recording) {
                seek(to: Double(ms) / 1_000)
            }
        }
    }

    /// Anchors written on an object while recording (F04 时间关联).
    struct Anchor: Equatable {
        var recordingID: UUID
        var milliseconds: Int64
    }

    static func anchors(of item: PageItem, recordings: [RecordingEntry]) -> [Anchor] {
        (item.raw["owlRecAnchors"]?.arrayValue ?? []).compactMap { value in
            guard let object = value.objectValue,
                  let id = object["recording"]?.stringValue
                      .flatMap(UUID.init(uuidString:)),
                  let value = object["ms"]?.doubleValue, let ms = Int64(exactly: value), ms >= 0 else { return nil }
            // A successful merge owns the original timeline. Split recovery
            // keeps separate files, including when the first one was lost.
            if let part = object["part"]?.stringValue.flatMap(UUID.init(uuidString:)), part != id,
               let offset = object["partMs"]?.doubleValue, let local = Int64(exactly: offset), local >= 0 {
                if recordings.contains(where: {
                    $0.id == part && $0.extra["owlPartOf"]?.stringValue == id.uuidString
                }) {
                    return Anchor(recordingID: part, milliseconds: local)
                }
                if recordings.contains(where: { $0.id == id && $0.extra["owlPartOf"] != nil }) {
                    return nil // the referenced segment was deleted
                }
            }
            return Anchor(recordingID: id, milliseconds: ms)
        }
    }

    /// Stamp the current recording moment onto objects being created
    /// (text first input / image confirm / ink already dates itself).
    func stamp(itemIDs: [UUID], pageID: UUID) {
        guard let stamp = currentStamp, !itemIDs.isEmpty else { return }
        var fields: [String: JSONValue] = [
            "recording": .string(stamp.recordingID.uuidString),
            "ms": .number(Double(stamp.milliseconds))
        ]
        if let part = activePart ?? sealedSegments.last, part.id != stamp.recordingID {
            fields["part"] = .string(part.id.uuidString)
            let local = activePart == nil ? part.duration : (recorder?.currentTime ?? 0)
            fields["partMs"] = .number((max(0, local) * 1000).rounded())
        }
        let value = JSONValue.object(fields)
        document.updateItems(onPage: pageID, actionName: "关联录音时间") { items in
            for i in items.indices where itemIDs.contains(items[i].id) {
                var anchors = items[i].raw["owlRecAnchors"]?.arrayValue ?? []
                anchors.append(value)
                items[i].raw["owlRecAnchors"] = .array(anchors)
            }
        }
    }

    /// 选对象 -> 声音 -> 定位播放. Multi-select uses the earliest
    /// valid point; several recordings return their ids so the
    /// caller can ask which source first.
    @discardableResult
    func locatePlay(items: [PageItem]) -> [UUID] {
        let recordings = self.recordings
        let anchors = items.flatMap { Self.anchors(of: $0, recordings: recordings) }
            .filter { anchor in recordings.contains { $0.id == anchor.recordingID } }
        let sources = Array(Set(anchors.map(\.recordingID)))
        guard sources.count == 1,
              let earliest = anchors.min(by: { $0.milliseconds < $1.milliseconds }),
              let recording = recordings.first(where: { $0.id == earliest.recordingID })
        else { return sources }
        play(recording, atMilliseconds: earliest.milliseconds)
        return sources
    }

    /// Every page object still pointing at this recording (icons and
    /// time anchors), for the delete confirmation (F04).
    func referenceCount(of recordingID: UUID) -> Int {
        var count = 0
        for page in document.pages {
            for item in page.items {
                if item.link?.owlRecordingID == recordingID { count += 1 }
                count += Self.anchors(of: item, recordings: recordings)
                    .filter { $0.recordingID == recordingID }.count
            }
        }
        return count
    }

    func isMissing(_ recording: RecordingEntry) -> Bool {
        !FileManager.default.fileExists(
            atPath: document.package.assetURL(recording.file)
                .path(percentEncoded: false))
    }

    /// 缺源重连: point the entry at a replacement audio file; time
    /// anchors and icons keep working against the same id.
    func reconnect(_ recording: RecordingEntry, from url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try await document.package.importAsset(
                from: url, ext: url.pathExtension.lowercased())
            document.applyLibraryChange { manifest in
                if let index = manifest.recordings.firstIndex(
                    where: { $0.id == recording.id }) {
                    manifest.recordings[index].file = file
                }
            }
        } catch {
            errorMessage = "没能重新连接录音文件：\(error.localizedDescription)"
        }
    }

    /// F04 声音列表再次插入: a fresh icon on the given page (the
    /// resource itself is untouched; deleting an icon only removes
    /// the entry point).
    func insertIcon(of recording: RecordingEntry, pageID: UUID,
                    at point: CGPoint? = nil) {
        guard !document.isReadOnly,
              let page = document.pages.first(where: { $0.id == pageID })
        else { return }
        let total = max(0, Int(recording.duration.rounded()))
        let label = String(format: "录音 %d:%02d", total / 60, total % 60)
        let size = PageLinkArt.compactSize(for: label, recording: true)
        let centre = point ?? CGPoint(x: page.sheetSize.width / 2,
                                      y: page.sheetSize.height / 2)
        var item = PageItem(
            content: .link(.owlRecording(id: recording.id, label: label)),
            center: centre, size: size)
        guard let layer = document.writableLayer(on: pageID) else { return }
        item.raw["layer"] = .string(layer.id.uuidString)
        document.updateItems(onPage: pageID, actionName: "插入录音图标") {
            $0.append(item)
        }
    }

    /// Removes the entry as one undo step; the audio file is cleaned up with the package's other unreferenced assets.
    func delete(_ recording: RecordingEntry) {
        document.removeRecording(recording.id)
    }

    /// The document took a recording out of the list, by Delete or Redo: it stops playing and its words leave search.
    func recordingRemoved(_ recording: RecordingEntry) {
        if playingID == recording.id { stopPlayback() }
        cancelTranscription(recording.id)
        guard recording.transcriptFile != nil else { return }
        removeTranscriptText(of: recording.id)
    }

    /// Undo brought a recording back: its words go back into search. One deleted while transcribing comes back untranscribed.
    func recordingRestored(_ recording: RecordingEntry) {
        guard let file = recording.transcriptFile else { return }
        let id = recording.id
        changeTranscriptText { try? await $0.restoreTranscriptText(id, from: file) }
    }

    /// Nothing, or only spaces, takes it back to being named after when it began.
    func rename(_ recording: RecordingEntry, to title: String) {
        document.renameRecording(recording.id, to: title)
    }

    enum Part: Sendable { case audio, transcript }

    /// Writes the recording, or what was said in it, into an export folder of its own for sharing. A locked notebook
    /// has to be unlocked first; nil when it stays locked or there is no transcript.
    func files(sharing part: Part, of recording: RecordingEntry) async throws -> [URL]? {
        if document.manifest.library.isLocked, !(await NotebookLock.shared.unlock(document.id, title: document.title)) { return nil }
        let transcript = part == .transcript ? transcript(for: recording) : nil
        guard part == .audio || transcript?.isEmpty == false else { return nil }
        let package = document.package, name = RecordingExport.fileStem(of: recording)
        return try await Task.detached(priority: .userInitiated) {
            try ExportFolder.make(.export) { folder in
                if let transcript { return [try RecordingExport.write(transcript, named: name, into: folder)] }
                return [try RecordingExport.copyAudio(of: recording, from: package, named: name, into: folder)]
            }
        }.value
    }

    func shutdown(because reason: RecordingStop? = nil) {
        stopRecording(because: reason)
        stopPlayback()
        for id in Array(transcriptTasks.keys) { cancelTranscription(id) }
    }

    // MARK: Transcripts

    func transcript(for recording: RecordingEntry) -> Transcript? {
        guard let file = recording.transcriptFile else { return nil }
        if let held = transcripts[file] { return held }
        let read = document.package.readTranscript(file)
        transcripts[file] = read
        return read
    }

    /// Writes down what was said, on the device. The result replaces any transcript the recording already has.
    func transcribe(_ recording: RecordingEntry, locale: Locale) {
        guard !document.isReadOnly, transcriptTasks[recording.id] == nil else { return }
        let id = recording.id, url = document.package.assetURL(recording.file), transcriber = transcriber
        transcribing[id] = 0
        transcriptTasks[id] = Task { [weak self] in
            do {
                let transcript = try await transcriber.transcribe(url, locale: locale) { fraction in
                    Task { @MainActor in
                        guard let self, let current = self.transcribing[id] else { return }
                        self.transcribing[id] = max(current, fraction)
                    }
                }
                try Task.checkCancellation()
                guard let self else { return }
                let file = try await self.document.package.writeTranscript(transcript, recordingID: id)
                self.transcripts[file] = transcript
                self.document.setTranscript(file, forRecording: id)
                self.onTranscriptChange?()
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self?.errorMessage = error.localizedDescription }
            }
            // A cancelled one was let go of already, and a transcription started since is not this one's to clear.
            guard !Task.isCancelled else { return }
            self?.transcribing[id] = nil
            self?.transcriptTasks[id] = nil
        }
    }

    func cancelTranscription(_ id: UUID) {
        transcriptTasks[id]?.cancel()
        transcriptTasks[id] = nil
        transcribing[id] = nil
    }

    func removeTranscript(_ recording: RecordingEntry) {
        guard !document.isReadOnly, recording.transcriptFile != nil else { return }
        document.setTranscript(nil, forRecording: recording.id)
        removeTranscriptText(of: recording.id)
    }

    /// Takes a recording's words out of search, then says so.
    private func removeTranscriptText(of id: UUID) {
        changeTranscriptText { await $0.removeTranscriptText(id) }
    }

    /// Changes a recording's words in search after any change before it, so an undo straight after a delete can't be overtaken.
    private func changeTranscriptText(_ change: @escaping @Sendable (NotebookPackage) async -> Void) {
        let package = document.package, before = transcriptTextChange
        transcriptTextChange = Task { [weak self] in
            await before?.value
            await change(package)
            self?.onTranscriptChange?()
        }
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: player == nil ? 0.25 : 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        if isRecording, !recordingPaused {
            elapsed = effectiveSeconds.rounded(.down)
        }
        if let player, player.isPlaying { report(player.currentTime) }
    }
}

extension NotebookRecorder: AudioSessionUser {
    func giveWayToRecording() { pauseAndLetGo() }
}

extension NotebookRecorder: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playbackFinished() }
    }
}

extension NotebookRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        let id = ObjectIdentifier(recorder)
        Task { @MainActor in self.recorderStopped(id, because: .failed) }
    }

    /// Only a stop the recorder came to by itself reaches here: `stopRecording` lets go of the delegate first.
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let id = ObjectIdentifier(recorder)
        Task { @MainActor in self.recorderStopped(id, because: flag ? .interrupted : .failed) }
    }
}

@MainActor
private func legacyRecordPermission() async -> Bool {
    if #available(iOS 17, *) { return await AVAudioApplication.requestRecordPermission() }
    return await withCheckedContinuation { c in
        AVAudioSession.sharedInstance().requestRecordPermission { allowed in c.resume(returning: allowed) }
    }
}
