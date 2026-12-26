import CoreGraphics
import Foundation
import Observation

public struct TimelineRange: Codable, Equatable, Sendable {
    /// Inclusive start index into `sequence.frames`.
    public var inIndex: Int
    /// Inclusive end index into `sequence.frames`.
    public var outIndex: Int

    public init(inIndex: Int = 0, outIndex: Int = 0) {
        self.inIndex = max(0, inIndex)
        self.outIndex = max(self.inIndex, outIndex)
    }

    public var frameCount: Int {
        outIndex - inIndex + 1
    }

    public func clamped(to frameCount: Int) -> TimelineRange {
        guard frameCount > 0 else { return TimelineRange(inIndex: 0, outIndex: 0) }
        let last = frameCount - 1
        let i = min(max(0, inIndex), last)
        let o = min(max(i, outIndex), last)
        return TimelineRange(inIndex: i, outIndex: o)
    }
}

/// Persisted / transferable project state for one image sequence.
public struct SequenceProjectState: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 2

    public var schemaVersion: Int
    public var crop: CropState
    public var adjustments: Adjustments
    public var render: RenderSettings
    public var timeline: TimelineRange
    public var playheadIndex: Int
    public var sourceBookmark: Data?
    public var sourcePath: String?
    public var projectName: String?
    public var shots: [Shot]
    public var activeShotID: UUID?

    public init(
        schemaVersion: Int = SequenceProjectState.currentSchemaVersion,
        crop: CropState = .fullFrame,
        adjustments: Adjustments = .identity,
        render: RenderSettings = .default,
        timeline: TimelineRange = TimelineRange(),
        playheadIndex: Int = 0,
        sourceBookmark: Data? = nil,
        sourcePath: String? = nil,
        projectName: String? = nil,
        shots: [Shot] = [],
        activeShotID: UUID? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.crop = crop
        self.adjustments = adjustments
        self.render = render
        self.timeline = timeline
        self.playheadIndex = playheadIndex
        self.sourceBookmark = sourceBookmark
        self.sourcePath = sourcePath
        self.projectName = projectName
        self.shots = shots
        self.activeShotID = activeShotID
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, crop, adjustments, render, timeline, playheadIndex
        case sourceBookmark, sourcePath, projectName, shots, activeShotID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        crop = try c.decode(CropState.self, forKey: .crop)
        adjustments = try c.decode(Adjustments.self, forKey: .adjustments)
        render = try c.decode(RenderSettings.self, forKey: .render)
        timeline = try c.decode(TimelineRange.self, forKey: .timeline)
        playheadIndex = try c.decodeIfPresent(Int.self, forKey: .playheadIndex) ?? 0
        sourceBookmark = try c.decodeIfPresent(Data.self, forKey: .sourceBookmark)
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        projectName = try c.decodeIfPresent(String.self, forKey: .projectName)
        shots = try c.decodeIfPresent([Shot].self, forKey: .shots) ?? []
        activeShotID = try c.decodeIfPresent(UUID.self, forKey: .activeShotID)
    }
}

@Observable
public final class SequenceProject {
    public var sequence: ImageSequenceSpec?
    public var sourceSize: CGSize = .zero
    public var crop: CropState = .fullFrame
    public var adjustments: Adjustments = .identity
    public var render: RenderSettings = .default
    public var timeline: TimelineRange = TimelineRange()
    public var playheadIndex: Int = 0
    public var showOriginal: Bool = false
    /// Session-only: fit the cropped/output frame as large as possible in the viewer.
    public var previewOutputFull: Bool = false
    public var sourceBookmark: Data?
    public var loadError: String?
    public var frameDates: [String] = []

    /// Named shots saved for the open sequence.
    public var shots: [Shot] = []
    /// Currently recalled shot, or `nil` in free-edit mode.
    public var activeShotID: UUID?
    /// Display name when a `.sisrproj` file is linked.
    public var projectName: String?
    /// Linked portable project file, if any.
    public var projectFileURL: URL?
    /// In-memory deflicker analyses keyed by shot id, restored on recall.
    public var shotAnalyses: [UUID: DeflickerAnalysis] = [:]
    /// Live workspace analysis (free-edit or last measured), persisted as a sidecar.
    public var workspaceAnalysis: DeflickerAnalysis?

    public init() {}

    public var hasSequence: Bool { sequence != nil }

    public var frameCount: Int { sequence?.frameCount ?? 0 }

    public var activeShot: Shot? {
        guard let activeShotID else { return nil }
        return shots.first { $0.id == activeShotID }
    }

    public var activeShotName: String? {
        activeShot?.name
    }

    /// Burn the active shot name when the overlay toggle is on.
    public var shouldShowShotNameOverlay: Bool {
        render.showShotNameOverlay && !(activeShotName ?? "").isEmpty
    }

    public var displayTitle: String {
        if let projectName, !projectName.isEmpty { return projectName }
        return sequence?.displayName ?? "SISR"
    }

    public var subtitle: String {
        guard let sequence, sourceSize.width > 0 else { return "Open an image sequence" }
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        let frames = nf.string(from: NSNumber(value: sequence.frameCount)) ?? "\(sequence.frameCount)"
        var line = "\(frames) frames · \(Int(sourceSize.width))×\(Int(sourceSize.height))"
        if let name = activeShotName {
            line += " · Shot: \(name)"
        }
        return line
    }

    public var currentShotSettings: ShotSettings {
        ShotSettings(from: self)
    }

    public func isActiveShotModified(currentAnalysis: DeflickerAnalysis?) -> Bool {
        guard let shot = activeShot else { return false }
        if shot.settings.hasMeaningfulDifferences(from: currentShotSettings) {
            return true
        }
        let saved = shotAnalyses[shot.id]
        if saved != currentAnalysis { return true }
        if shot.hasSavedDeflickerAnalysis != (currentAnalysis != nil) { return true }
        return false
    }

    public func nextSuggestedShotName() -> String {
        ShotNaming.nextDefaultName(existing: shots.map(\.name))
    }

    /// Default name when branching a modified shot into a new saved shot.
    public func nextSaveAsNewShotName() -> String {
        guard let name = activeShotName, !name.isEmpty else {
            return nextSuggestedShotName()
        }
        var copyName = "\(name) copy"
        var n = 2
        while ShotNaming.isDuplicate(copyName, existing: shots.map(\.name)) {
            copyName = "\(name) copy \(n)"
            n += 1
        }
        return copyName
    }

    /// Pixel size of the source after flip/90° orientation (matches the render pipeline).
    public var orientedSourceSize: CGSize {
        crop.orientedSize(of: sourceSize)
    }

    public var cropPixelSize: PixelSize {
        if render.codec.isImageSequence,
           crop.isFullFrameRect,
           orientedSourceSize.width > 0,
           orientedSourceSize.height > 0
        {
            return PixelSize(
                width: GeometryUtil.safeInt(orientedSourceSize.width.rounded()),
                height: GeometryUtil.safeInt(orientedSourceSize.height.rounded())
            )
        }
        return crop.pixelSize(sourceSize: orientedSourceSize)
    }

    public var outputPixelSize: PixelSize {
        render.outputPixelSize(cropSize: cropPixelSize)
    }

    public var selectedFrameCount: Int {
        timeline.clamped(to: frameCount).frameCount
    }

    /// Frames that will actually be written after speed sampling.
    public var outputFrameCount: Int {
        render.outputFrameCount(in: timeline.clamped(to: frameCount))
    }

    public var durationSeconds: Double {
        let fps = render.codec == .gif ? max(0.01, render.suggestedFPS) : max(0.01, render.fps)
        return Double(outputFrameCount) / fps
    }

    public var resolutionChecks: [ResolutionCheck] {
        let cropSize = cropPixelSize
        guard cropSize.width > 0 else { return [] }
        let aspect = cropSize.aspect
        return OutputPreset.matchingAspect(aspect).compactMap {
            ResolutionCheck.evaluate(crop: cropSize, preset: $0)
        }.sorted { $0.target.width > $1.target.width }
    }

    /// Fitness for the currently chosen output size (including Custom / Original).
    public var currentOutputResolutionCheck: ResolutionCheck? {
        let cropSize = cropPixelSize
        let output = outputPixelSize
        guard cropSize.width > 0, output.width > 0 else { return nil }
        return ResolutionCheck.evaluate(crop: cropSize, target: output, preset: render.preset)
    }

    public var willUpscaleOnRender: Bool {
        currentOutputResolutionCheck?.willUpscale ?? false
    }

    /// Clears the loaded sequence and returns to the empty state (keeps encode defaults).
    public func close() {
        sequence = nil
        sourceSize = .zero
        sourceBookmark = nil
        frameDates = []
        playheadIndex = 0
        timeline = TimelineRange()
        showOriginal = false
        previewOutputFull = false
        loadError = nil
        crop = .fullFrame
        shots = []
        activeShotID = nil
        projectName = nil
        projectFileURL = nil
        shotAnalyses = [:]
        workspaceAnalysis = nil
        // Keep adjustments / render prefs so the next open feels continuous.
    }

    /// Capture the live workspace as a new named shot and make it active.
    @discardableResult
    public func saveNewShot(name: String, analysis: DeflickerAnalysis?) -> Shot? {
        let trimmed = ShotNaming.sanitized(name)
        guard !trimmed.isEmpty else { return nil }
        let now = Date()
        let shot = Shot(
            name: trimmed,
            createdAt: now,
            updatedAt: now,
            settings: currentShotSettings,
            hasSavedDeflickerAnalysis: analysis != nil
        )
        shots.append(shot)
        if let analysis {
            shotAnalyses[shot.id] = analysis
        } else {
            shotAnalyses.removeValue(forKey: shot.id)
        }
        activeShotID = shot.id
        workspaceAnalysis = analysis
        return shot
    }

    /// Overwrite the active shot with the live workspace.
    @discardableResult
    public func updateActiveShot(analysis: DeflickerAnalysis?) -> Bool {
        guard let id = activeShotID, let index = shots.firstIndex(where: { $0.id == id }) else {
            return false
        }
        shots[index].settings = currentShotSettings
        shots[index].updatedAt = Date()
        shots[index].hasSavedDeflickerAnalysis = analysis != nil
        if let analysis {
            shotAnalyses[id] = analysis
        } else {
            shotAnalyses.removeValue(forKey: id)
        }
        workspaceAnalysis = analysis
        return true
    }

    /// Restore a saved shot into the live workspace. Returns the analysis to adopt, if any.
    @discardableResult
    public func recallShot(id: UUID) -> DeflickerAnalysis? {
        guard let shot = shots.first(where: { $0.id == id }) else { return nil }
        crop = shot.settings.crop
        adjustments = shot.settings.adjustments
        render.apply(shot.settings.output)
        timeline = shot.settings.timeline.clamped(to: frameCount)
        playheadIndex = min(max(0, shot.settings.playheadIndex), max(0, frameCount - 1))
        activeShotID = id
        let analysis = shotAnalyses[id]
        workspaceAnalysis = analysis
        return analysis
    }

    /// Leave the current shot without discarding live settings (free-edit mode).
    public func deselectShot() {
        activeShotID = nil
    }

    public func renameShot(id: UUID, to name: String) {
        let trimmed = ShotNaming.sanitized(name)
        guard !trimmed.isEmpty, let index = shots.firstIndex(where: { $0.id == id }) else { return }
        shots[index].name = trimmed
        shots[index].updatedAt = Date()
    }

    @discardableResult
    public func duplicateShot(id: UUID) -> Shot? {
        guard let original = shots.first(where: { $0.id == id }) else { return nil }
        var copyName = "\(original.name) copy"
        var n = 2
        while ShotNaming.isDuplicate(copyName, existing: shots.map(\.name)) {
            copyName = "\(original.name) copy \(n)"
            n += 1
        }
        let now = Date()
        let copy = Shot(
            name: copyName,
            createdAt: now,
            updatedAt: now,
            settings: original.settings,
            hasSavedDeflickerAnalysis: original.hasSavedDeflickerAnalysis
        )
        if let index = shots.firstIndex(where: { $0.id == id }) {
            shots.insert(copy, at: index + 1)
        } else {
            shots.append(copy)
        }
        if let analysis = shotAnalyses[id] {
            shotAnalyses[copy.id] = analysis
        }
        return copy
    }

    public func deleteShot(id: UUID) {
        shots.removeAll { $0.id == id }
        shotAnalyses.removeValue(forKey: id)
        if activeShotID == id {
            activeShotID = nil
        }
    }

    public func moveShots(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.sorted().compactMap { shots.indices.contains($0) ? shots[$0] : nil }
        guard !moving.isEmpty else { return }
        for index in source.sorted(by: >) where shots.indices.contains(index) {
            shots.remove(at: index)
        }
        let removedBefore = source.filter { $0 < destination }.count
        let insertAt = min(max(0, destination - removedBefore), shots.count)
        shots.insert(contentsOf: moving, at: insertAt)
    }

    public func moveShot(id: UUID, by delta: Int) {
        guard let index = shots.firstIndex(where: { $0.id == id }) else { return }
        let target = index + delta
        guard shots.indices.contains(target) else { return }
        shots.swapAt(index, target)
    }

    /// Restore a previously saved shot, if it still exists.
    public func revertActiveShot() -> DeflickerAnalysis? {
        guard let id = activeShotID else { return nil }
        return recallShot(id: id)
    }

    public func load(directory: URL, bookmark: Data? = nil) throws {
        loadError = nil
        let spec = try SequenceScanner.scanDirectory(directory)
        sequence = spec
        sourceBookmark = bookmark
        shots = []
        activeShotID = nil
        projectName = nil
        projectFileURL = nil
        shotAnalyses = [:]
        workspaceAnalysis = nil
        render.outputBaseName = spec.displayName
        // Never default the render destination to the sequence folder — user must pick one.
        clearOutputIfPointsAtSource()
        timeline = TimelineRange(inIndex: 0, outIndex: max(0, spec.frameCount - 1))
        playheadIndex = 0

        if let first = spec.frames.first,
           let size = MetadataReader.imagePixelSize(of: first.url)
        {
            sourceSize = size
        } else {
            sourceSize = .zero
        }

        crop = .fullFrame
        if let lock = render.preset.aspectLock {
            crop.setAspectLock(lock, sourceSize: sourceSize)
        } else {
            crop.setAspectLock(.matchSource, sourceSize: sourceSize)
        }

        frameDates = spec.frames.map { MetadataReader.extractDateTime(from: $0.url) }
    }

    public func applyPreset(_ preset: OutputPreset) {
        render.preset = preset
        switch preset {
        case .original:
            // Full-frame source pixels in / out — no crop box.
            resetCropToFullFrame()
        case .fitWithin:
            resetCropToFullFrame()
            // Leave max width/height as the user set them (one, both, or neither).
            // Neither ⇒ output stays at full-frame pixels until a limit is entered.
        default:
            if let lock = preset.aspectLock, GeometryUtil.isValidSize(sourceSize) {
                crop.setAspectLock(lock, sourceSize: sourceSize)
            }
        }
    }

    /// Output at the source (or current full-frame) pixel size with no crop.
    public func applyNativeFullFrameOutput() {
        applyPreset(.original)
    }

    /// Full frame, scaled down to fit within max width and/or height (aspect preserved, no crop).
    public func applyScaledFullFrame(maxWidth: Int? = nil, maxHeight: Int? = nil) {
        render.maxWidth = maxWidth.flatMap { $0 > 0 ? $0 : nil }
        render.maxHeight = maxHeight.flatMap { $0 > 0 ? $0 : nil }
        applyPreset(.fitWithin)
    }

    /// Restore a full-frame crop locked to the source aspect (clears straighten / flips).
    public func resetCropToFullFrame() {
        crop = .fullFrame
    }

    public func setInPoint() {
        let clamped = min(max(0, playheadIndex), max(0, frameCount - 1))
        timeline.inIndex = clamped
        if timeline.outIndex < clamped {
            timeline.outIndex = clamped
        }
    }

    public func setOutPoint() {
        let clamped = min(max(0, playheadIndex), max(0, frameCount - 1))
        timeline.outIndex = clamped
        if timeline.inIndex > clamped {
            timeline.inIndex = clamped
        }
    }

    public func clearInOut() {
        timeline = TimelineRange(inIndex: 0, outIndex: max(0, frameCount - 1))
    }

    public func dateString(at index: Int) -> String? {
        guard frameDates.indices.contains(index) else { return nil }
        return frameDates[index]
    }

    public func formattedOverlayDate(at index: Int) -> String {
        guard let raw = dateString(at: index) else { return "" }
        return DateOverlayFormatter.format(raw, parts: render.dateParts)
    }

    /// Burn-in text for the current playhead (viewer / preview-full bake).
    public func previewOverlayText(at index: Int) -> String {
        switch render.overlay {
        case .none:
            return ""
        case .date:
            let formatted = formattedOverlayDate(at: index)
            if !formatted.isEmpty { return formatted }
            return DateOverlayFormatter.format("2024:01:05 13:30:00", parts: render.dateParts)
        case .frame:
            guard let sequence,
                  sequence.frames.indices.contains(index)
            else {
                return "FRAME 0001"
            }
            let frame = sequence.frames[index]
            let total = max(1, sequence.frameCount)
            return OverlayRenderer.frameOverlayText(
                sequenceIndex: index,
                sourceFrameNumber: frame.frameNumber,
                mode: render.frameNumberMode,
                pad: sequence.numberWidth,
                totalFrames: total
            )
        }
    }

    public var persistedState: SequenceProjectState {
        SequenceProjectState(
            crop: crop,
            adjustments: adjustments,
            render: render,
            timeline: timeline,
            playheadIndex: playheadIndex,
            sourceBookmark: sourceBookmark,
            sourcePath: sequence?.directory.path,
            projectName: projectName,
            shots: shots,
            activeShotID: activeShotID
        )
    }

    public func restore(_ state: SequenceProjectState) {
        crop = state.crop
        adjustments = state.adjustments
        render = state.render
        timeline = state.timeline.clamped(to: frameCount)
        playheadIndex = min(max(0, state.playheadIndex), max(0, frameCount - 1))
        if let bookmark = state.sourceBookmark {
            sourceBookmark = bookmark
        }
        if let name = state.projectName, !name.isEmpty {
            projectName = name
        }
        shots = state.shots
        if let id = state.activeShotID, shots.contains(where: { $0.id == id }) {
            activeShotID = id
        } else {
            activeShotID = nil
        }
        // Drop legacy autosaves that pointed output at the sequence folder.
        clearOutputIfPointsAtSource()
    }

    /// Apply a portable project document after the sequence has been loaded.
    public func restore(document: SISRProjectDocument, fileURL: URL?) {
        restore(document.workspace)
        projectName = document.projectName
        projectFileURL = fileURL
        shots = document.shots
        if let id = document.activeShotID, shots.contains(where: { $0.id == id }) {
            activeShotID = id
        } else {
            activeShotID = nil
        }
        shotAnalyses = [:]
        for shot in shots {
            guard let blob = document.shotAnalyses[shot.id.uuidString],
                  let analysis = try? DeflickerAnalysisCodec.decode(blob)
            else { continue }
            let path = sequence?.directory.path ?? analysis.key.directoryPath
            shotAnalyses[shot.id] = analysis.rebased(toDirectoryPath: path)
        }
        if let blob = document.workspaceAnalysis,
           let analysis = try? DeflickerAnalysisCodec.decode(blob)
        {
            let path = sequence?.directory.path ?? analysis.key.directoryPath
            workspaceAnalysis = analysis.rebased(toDirectoryPath: path)
        } else if let id = activeShotID {
            workspaceAnalysis = shotAnalyses[id]
        } else {
            workspaceAnalysis = nil
        }
        if let bookmark = document.sourceBookmark {
            sourceBookmark = bookmark
        }
    }

    /// Build a self-contained document for saving to a `.sisrproj` file.
    public func makeProjectDocument(name: String) -> SISRProjectDocument {
        var analyses: [String: Data] = [:]
        for (id, analysis) in shotAnalyses {
            if let blob = try? DeflickerAnalysisCodec.encode(analysis) {
                analyses[id.uuidString] = blob
            }
        }
        let workspaceBlob = workspaceAnalysis.flatMap { try? DeflickerAnalysisCodec.encode($0) }
        return SISRProjectDocument(
            projectName: name,
            sourcePath: sequence?.directory.path,
            sourceBookmark: sourceBookmark,
            workspace: persistedState,
            shots: shots,
            activeShotID: activeShotID,
            shotAnalyses: analyses,
            workspaceAnalysis: workspaceBlob
        )
    }

    /// True when a destination folder is set (path non-empty).
    public var hasOutputDirectory: Bool {
        guard let path = render.outputDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty
        else { return false }
        return true
    }

    /// Clears output when it matches the loaded sequence directory.
    public func clearOutputIfPointsAtSource() {
        guard let source = sequence?.directory.path,
              let out = render.outputDirectoryPath,
              out == source
        else { return }
        render.outputDirectoryPath = nil
        render.outputDirectoryBookmark = nil
    }
}
