import Foundation

/// Overlay, timing, and output-size settings captured by a shot.
/// Destination, codec, and bitrate/quality stay project-wide.
public struct ShotRenderSettings: Codable, Equatable, Sendable {
    public var preset: OutputPreset
    public var customSize: PixelSize
    public var maxWidth: Int?
    public var maxHeight: Int?
    public var landscape: Bool
    public var fps: Double
    public var speed: RenderSpeed
    public var overlay: OverlayType
    public var dateParts: DateParts
    public var frameNumberMode: FrameNumberMode
    public var overlayBackgroundOpacity: Double
    public var showShotNameOverlay: Bool

    public init(
        preset: OutputPreset = .p1080,
        customSize: PixelSize = PixelSize(width: 1920, height: 1080),
        maxWidth: Int? = nil,
        maxHeight: Int? = nil,
        landscape: Bool = true,
        fps: Double = 30,
        speed: RenderSpeed = .x1,
        overlay: OverlayType = .none,
        dateParts: DateParts = .allOn,
        frameNumberMode: FrameNumberMode = .countFromStart,
        overlayBackgroundOpacity: Double = 0.5,
        showShotNameOverlay: Bool = false
    ) {
        self.preset = preset
        self.customSize = customSize
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
        self.landscape = landscape
        self.fps = fps
        self.speed = speed
        self.overlay = overlay
        self.dateParts = dateParts
        self.frameNumberMode = frameNumberMode
        self.overlayBackgroundOpacity = RenderSettings.clampOpacity(overlayBackgroundOpacity)
        self.showShotNameOverlay = showShotNameOverlay
    }

    public init(from settings: RenderSettings) {
        self.init(
            preset: settings.preset,
            customSize: settings.customSize,
            maxWidth: settings.maxWidth,
            maxHeight: settings.maxHeight,
            landscape: settings.landscape,
            fps: settings.fps,
            speed: settings.speed,
            overlay: settings.overlay,
            dateParts: settings.dateParts,
            frameNumberMode: settings.frameNumberMode,
            overlayBackgroundOpacity: settings.overlayBackgroundOpacity,
            showShotNameOverlay: settings.showShotNameOverlay
        )
    }

    private enum CodingKeys: String, CodingKey {
        case preset, customSize, maxWidth, maxHeight, landscape, fps, speed
        case overlay, dateParts, frameNumberMode, overlayBackgroundOpacity, showShotNameOverlay
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ShotRenderSettings()
        preset = try c.decodeIfPresent(OutputPreset.self, forKey: .preset) ?? defaults.preset
        customSize = try c.decodeIfPresent(PixelSize.self, forKey: .customSize) ?? defaults.customSize
        maxWidth = try c.decodeIfPresent(Int.self, forKey: .maxWidth)
        maxHeight = try c.decodeIfPresent(Int.self, forKey: .maxHeight)
        landscape = try c.decodeIfPresent(Bool.self, forKey: .landscape) ?? true
        fps = try c.decodeIfPresent(Double.self, forKey: .fps) ?? defaults.fps
        speed = try c.decodeIfPresent(RenderSpeed.self, forKey: .speed) ?? .x1
        overlay = try c.decodeIfPresent(OverlayType.self, forKey: .overlay) ?? .none
        dateParts = try c.decodeIfPresent(DateParts.self, forKey: .dateParts) ?? .allOn
        frameNumberMode = try c.decodeIfPresent(FrameNumberMode.self, forKey: .frameNumberMode) ?? .countFromStart
        overlayBackgroundOpacity = RenderSettings.clampOpacity(
            try c.decodeIfPresent(Double.self, forKey: .overlayBackgroundOpacity) ?? 0.5
        )
        showShotNameOverlay = try c.decodeIfPresent(Bool.self, forKey: .showShotNameOverlay) ?? false
    }
}

/// Creative + encode state captured when a shot is saved.
public struct ShotSettings: Codable, Equatable, Sendable {
    public var crop: CropState
    public var adjustments: Adjustments
    public var timeline: TimelineRange
    public var playheadIndex: Int
    public var output: ShotRenderSettings

    public init(
        crop: CropState = .fullFrame,
        adjustments: Adjustments = .identity,
        timeline: TimelineRange = TimelineRange(),
        playheadIndex: Int = 0,
        output: ShotRenderSettings = ShotRenderSettings()
    ) {
        self.crop = crop
        self.adjustments = adjustments
        self.timeline = timeline
        self.playheadIndex = playheadIndex
        self.output = output
    }

    public init(from project: SequenceProject) {
        self.init(
            crop: project.crop,
            adjustments: project.adjustments,
            timeline: project.timeline,
            playheadIndex: project.playheadIndex,
            output: project.render.shotRenderSettings
        )
    }

    /// True when crop, grade, range, or encode settings differ. Playhead scrubbing is ignored.
    public func hasMeaningfulDifferences(from other: ShotSettings) -> Bool {
        crop != other.crop
            || adjustments != other.adjustments
            || timeline != other.timeline
            || output != other.output
    }
}

/// A named, recallable set of sequence settings.
public struct Shot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var settings: ShotSettings
    /// Sidecar / document blob is stored separately; this flag records that one was saved.
    public var hasSavedDeflickerAnalysis: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        settings: ShotSettings,
        hasSavedDeflickerAnalysis: Bool = false
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.settings = settings
        self.hasSavedDeflickerAnalysis = hasSavedDeflickerAnalysis
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, createdAt, updatedAt, settings, hasSavedDeflickerAnalysis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
        settings = try c.decode(ShotSettings.self, forKey: .settings)
        hasSavedDeflickerAnalysis = try c.decodeIfPresent(Bool.self, forKey: .hasSavedDeflickerAnalysis) ?? false
    }
}

/// Portable `.sisrproj` document: workspace + named shots + compressed analyses.
public struct SISRProjectDocument: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1
    public static let fileExtension = "sisrproj"
    public static let utTypeIdentifier = "com.timelapsetech.sisr.project"

    public var schemaVersion: Int
    public var projectName: String
    public var savedAt: Date
    public var sourcePath: String?
    public var sourceBookmark: Data?
    public var workspace: SequenceProjectState
    public var shots: [Shot]
    public var activeShotID: UUID?
    /// LZFSE-compressed `DeflickerAnalysis` blobs keyed by shot id string.
    public var shotAnalyses: [String: Data]
    public var workspaceAnalysis: Data?

    public init(
        schemaVersion: Int = SISRProjectDocument.currentSchemaVersion,
        projectName: String,
        savedAt: Date = Date(),
        sourcePath: String? = nil,
        sourceBookmark: Data? = nil,
        workspace: SequenceProjectState,
        shots: [Shot] = [],
        activeShotID: UUID? = nil,
        shotAnalyses: [String: Data] = [:],
        workspaceAnalysis: Data? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.projectName = projectName
        self.savedAt = savedAt
        self.sourcePath = sourcePath
        self.sourceBookmark = sourceBookmark
        self.workspace = workspace
        self.shots = shots
        self.activeShotID = activeShotID
        self.shotAnalyses = shotAnalyses
        self.workspaceAnalysis = workspaceAnalysis
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, projectName, savedAt, sourcePath, sourceBookmark
        case workspace, shots, activeShotID, shotAnalyses, workspaceAnalysis
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        projectName = try c.decodeIfPresent(String.self, forKey: .projectName) ?? "Untitled"
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? Date()
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        sourceBookmark = try c.decodeIfPresent(Data.self, forKey: .sourceBookmark)
        workspace = try c.decode(SequenceProjectState.self, forKey: .workspace)
        shots = try c.decodeIfPresent([Shot].self, forKey: .shots) ?? []
        activeShotID = try c.decodeIfPresent(UUID.self, forKey: .activeShotID)
        shotAnalyses = try c.decodeIfPresent([String: Data].self, forKey: .shotAnalyses) ?? [:]
        workspaceAnalysis = try c.decodeIfPresent(Data.self, forKey: .workspaceAnalysis)
    }
}

public enum ShotNaming {
    public static func sanitized(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `Shot 1`, `Shot 2`, … skipping names already in use (case-insensitive).
    public static func nextDefaultName(existing: [String]) -> String {
        let used = Set(existing.map { $0.lowercased() })
        var n = 1
        while used.contains("shot \(n)") {
            n += 1
        }
        return "Shot \(n)"
    }

    public static func isDuplicate(_ name: String, existing: [String], ignoring: String? = nil) -> Bool {
        let needle = sanitized(name).lowercased()
        guard !needle.isEmpty else { return false }
        return existing.contains { candidate in
            let other = candidate.lowercased()
            if let ignoring, other == ignoring.lowercased() { return false }
            return other == needle
        }
    }
}
