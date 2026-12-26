import AppKit
import SwiftUI
import SISRKit

struct SidebarView: View {
    @Bindable var project: SequenceProject
    @Bindable var renderController: RenderController
    var frameCache: FrameCache
    var deflicker: DeflickerController
    var isExportingStill: Bool = false
    var exportFrame: () -> Void = {}
    var shotActions: ShotActions = ShotActions()
    @Environment(RecentDocumentsStore.self) private var recent

    var body: some View {
        VStack(spacing: 0) {
            Form {
                SequenceSection(project: project, recent: recent)
                ShotsSection(
                    project: project,
                    frameCache: frameCache,
                    deflicker: deflicker,
                    isRendering: renderController.isRendering,
                    actions: shotActions
                )
                EncodeSection(project: project)
                OverlaySection(project: project)
                DestinationSection(project: project)
                CodecSection(project: project)
            }
            .formStyle(.grouped)
            .disabled(renderController.isRendering)

            SoftDivider()

            RenderFooter(
                project: project,
                renderController: renderController,
                frameCache: frameCache,
                deflicker: deflicker,
                isExportingStill: isExportingStill,
                exportFrame: exportFrame
            )
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
        }
        .background(.regularMaterial)
    }
}

// MARK: - Sequence

struct SequenceSection: View {
    @Bindable var project: SequenceProject
    var recent: RecentDocumentsStore
    @AppStorage("sisr.ui.sequenceDetails") private var showDetails = false

    var body: some View {
        Section {
            if let sequence = project.sequence {
                LabeledContent("Folder") {
                    Text(sequence.displayName)
                        .fontWeight(.medium)
                }
                if let projectURL = project.projectFileURL {
                    LabeledContent("Project") {
                        Text(projectURL.lastPathComponent)
                            .fontWeight(.medium)
                            .lineLimit(1)
                    }
                    Menu {
                        Button("Save Project") {
                            NotificationCenter.default.post(name: .sisrSaveProject, object: nil)
                        }
                        Button("Save Project As…") {
                            NotificationCenter.default.post(name: .sisrSaveProjectAs, object: nil)
                        }
                        Divider()
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([projectURL])
                        }
                    } label: {
                        Label("Project File", systemImage: "doc")
                    }
                } else if project.hasSequence {
                    Button {
                        NotificationCenter.default.post(name: .sisrSaveProject, object: nil)
                    } label: {
                        Label("Save Project…", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }
                HStack(spacing: 8) {
                    MetricPill(text: "\(sequence.frameCount) frames")
                    if project.sourceSize.width > 0 {
                        MetricPill(
                            text: "\(Int(project.sourceSize.width))×\(Int(project.sourceSize.height))"
                        )
                    }
                }
                .padding(.vertical, 2)

                HStack(spacing: 8) {
                    Button {
                        NotificationCenter.default.post(name: .sisrOpenSequence, object: nil)
                    } label: {
                        Label("Open…", systemImage: "folder")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)

                    Button(role: .destructive) {
                        NotificationCenter.default.post(name: .sisrCloseSequence, object: nil)
                    } label: {
                        Label("Close", systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                }

                DisclosureGroup(isExpanded: $showDetails) {
                    LabeledContent("Pattern") {
                        Text(sequence.pattern)
                            .font(.system(.body, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    if !recent.recent.isEmpty {
                        Menu {
                            ForEach(recent.recent) { item in
                                Button(recentLabel(item)) { openRecent(item) }
                            }
                            Divider()
                            Button("Clear Menu", role: .destructive) { recent.clear() }
                        } label: {
                            Label("Open Recent", systemImage: "clock.arrow.circlepath")
                        }
                    }
                } label: {
                    DisclosureLabel(
                        title: "Details",
                        subtitle: showDetails ? nil : "Pattern and recent sequences"
                    )
                }
            } else {
                EmptyPanelHint(
                    systemImage: "square.stack.3d.up",
                    title: "No sequence",
                    message: "Open a folder of numbered stills, or drag one onto the viewer."
                )

                Button {
                    NotificationCenter.default.post(name: .sisrOpenSequence, object: nil)
                } label: {
                    Label("Open Sequence…", systemImage: "folder")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button {
                    NotificationCenter.default.post(name: .sisrOpenProject, object: nil)
                } label: {
                    Label("Open Project…", systemImage: "doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                if !recent.recent.isEmpty {
                    Menu {
                        ForEach(recent.recent) { item in
                            Button(recentLabel(item)) { openRecent(item) }
                        }
                        Divider()
                        Button("Clear Menu", role: .destructive) { recent.clear() }
                    } label: {
                        Label("Open Recent", systemImage: "clock.arrow.circlepath")
                    }
                }
            }

            if let error = project.loadError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .symbolRenderingMode(.hierarchical)
            }
        } header: {
            PanelSectionHeader(title: "Sequence", systemImage: "square.stack.3d.up")
        }
    }

    private func recentLabel(_ item: RecentDocumentsStore.RecentItem) -> String {
        switch item.kind {
        case .project:
            if let count = item.shotCount, count > 0 {
                return "\(item.displayName) · \(count) shot\(count == 1 ? "" : "s")"
            }
            return item.displayName
        case .sequence:
            let count = item.shotCount ?? ProjectPersistence.savedShotCount(forSourcePath: item.path)
            if count > 0 {
                return "\(item.displayName) · \(count) shot\(count == 1 ? "" : "s")"
            }
            return item.displayName
        }
    }

    private func openRecent(_ item: RecentDocumentsStore.RecentItem) {
        if item.kind == .project {
            if let data = item.bookmark, let resolved = BookmarkStore.resolve(data) {
                NotificationCenter.default.post(name: .sisrOpenProjectURL, object: resolved.url)
                return
            }
            NotificationCenter.default.post(
                name: .sisrOpenProjectURL,
                object: URL(fileURLWithPath: item.path)
            )
            return
        }
        if let data = item.bookmark, let resolved = BookmarkStore.resolve(data) {
            NotificationCenter.default.post(name: .sisrOpenDirectoryURL, object: resolved.url)
            return
        }
        NotificationCenter.default.post(
            name: .sisrOpenDirectoryURL,
            object: URL(fileURLWithPath: item.path)
        )
    }
}

// MARK: - Timing

struct EncodeSection: View {
    @Bindable var project: SequenceProject

    private let fpsPresets: [Double] = [23.976, 24, 25, 29.97, 30, 60]

    var body: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Picker("Frame rate", selection: $project.render.fps) {
                    ForEach(fpsPresets, id: \.self) { fps in
                        Text(fpsLabel(fps)).tag(fps)
                    }
                }
                TextField("FPS", value: $project.render.fps, format: .number)
                    .labelsHidden()
                    .frame(width: 56)
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
            }

            Picker("Speed", selection: $project.render.speed) {
                ForEach(RenderSpeed.allCases) { speed in
                    Text(speed.displayName).tag(speed)
                }
            }

            LabeledContent(project.render.codec.isImageSequence ? "Output" : "Duration") {
                Text(durationLabel)
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
        } header: {
            PanelSectionHeader(title: "Timing", systemImage: "timer")
        }
    }

    private func fpsLabel(_ fps: Double) -> String {
        if abs(fps - 29.97) < 0.01 { return "29.97" }
        if abs(fps - 23.976) < 0.01 { return "23.976" }
        if fps == fps.rounded() { return String(Int(fps)) }
        return String(fps)
    }

    private var durationLabel: String {
        let frames = project.outputFrameCount
        if project.render.codec.isImageSequence {
            if project.render.speed != .x1 {
                return "\(frames) frames · \(project.render.speed.displayName)"
            }
            return "\(frames) frames"
        }
        let secs = project.durationSeconds
        if project.render.speed != .x1 {
            return "\(frames) fr · \(String(format: "%.1f", secs)) s · \(project.render.speed.displayName)"
        }
        return "\(frames) fr · \(String(format: "%.1f", secs)) s"
    }
}

// MARK: - Destination

struct DestinationSection: View {
    @Bindable var project: SequenceProject
    @AppStorage("sisr.ui.destinationDetails") private var showDetails = false

    var body: some View {
        Section {
            PathBrowserRow(
                path: project.render.outputDirectoryPath,
                placeholder: "Choose output folder…",
                action: pickOutputFolder
            )

            TextField(
                project.render.codec.isImageSequence ? "Sequence name" : "File name",
                text: $project.render.outputBaseName
            )
                .textFieldStyle(.roundedBorder)

            DisclosureGroup(isExpanded: $showDetails) {
                if project.render.codec.isImageSequence {
                    if let folder = previewFilename {
                        LabeledContent("Folder") {
                            Text("\(folder)/")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                    if let frames = previewSequenceFrames {
                        LabeledContent("Frames") {
                            Text(frames)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                } else if let preview = previewFilename {
                    LabeledContent("Writes as") {
                        Text(preview)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                            .multilineTextAlignment(.trailing)
                    }
                }
            } label: {
                DisclosureLabel(
                    title: "Filename preview",
                    subtitle: showDetails ? nil : previewSummary
                )
            }
        } header: {
            PanelSectionHeader(title: "Destination", systemImage: "folder")
        }
    }

    private var previewFilename: String? {
        guard !project.render.outputBaseName.isEmpty else { return nil }
        return OutputNaming.makeFilename(
            baseName: project.render.outputBaseName,
            settings: project.render,
            cropLabel: project.render.preset == .original ? nil : project.render.preset.rawValue,
            outputSize: project.outputPixelSize,
            shotName: project.activeShotName
        )
    }

    private var previewSummary: String? {
        guard let name = previewFilename else { return nil }
        if project.render.codec.isImageSequence, let first = firstSequenceFrameName {
            return "\(name)/\(first)"
        }
        return name
    }

    private var firstSequenceFrameName: String? {
        guard let details = sequencePreviewDetails else { return nil }
        return details.first
    }

    private var previewSequenceFrames: String? {
        guard let details = sequencePreviewDetails else { return nil }
        if let last = details.last, last != details.first {
            return "\(details.first) … \(last)"
        }
        return details.first
    }

    private var sequencePreviewDetails: (first: String, last: String?)? {
        guard !project.render.outputBaseName.isEmpty else { return nil }
        let seqSettings = project.render.imageSequenceEncode
        let format = seqSettings.format.resolved(for: project.sequence?.ext)
        let range = project.timeline.clamped(to: project.frameCount)
        let sampled = project.hasSequence ? project.render.sampledSourceIndices(in: range) : []
        let count = max(1, sampled.count)

        let firstNumber: Int
        let lastNumber: Int?
        let maxSourceNum: Int?
        switch seqSettings.numbering {
        case .sequential:
            firstNumber = 1
            lastNumber = count > 1 ? count : nil
            maxSourceNum = nil
        case .sourceNumbers:
            if let sequence = project.sequence, !sampled.isEmpty {
                firstNumber = sequence.frames[sampled[0]].frameNumber
                lastNumber = sampled.count > 1 ? sequence.frames[sampled[sampled.count - 1]].frameNumber : nil
                maxSourceNum = sampled.map { sequence.frames[$0].frameNumber }.max()
            } else {
                firstNumber = 1
                lastNumber = nil
                maxSourceNum = nil
            }
        }

        let pad = OutputNaming.sequencePadWidth(
            numbering: seqSettings.numbering,
            frameCount: count,
            sourceNumberWidth: project.sequence?.numberWidth ?? 4,
            maxSourceFrameNumber: maxSourceNum
        )
        let first = OutputNaming.sequenceFrameFilename(
            baseName: project.render.outputBaseName,
            shotName: project.activeShotName,
            frameNumber: firstNumber,
            pad: pad,
            format: format
        )
        let last = lastNumber.map {
            OutputNaming.sequenceFrameFilename(
                baseName: project.render.outputBaseName,
                shotName: project.activeShotName,
                frameNumber: $0,
                pad: pad,
                format: format
            )
        }
        return (first, last)
    }

    private func pickOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        project.render.outputDirectoryPath = url.path
        project.render.outputDirectoryBookmark = BookmarkStore.bookmark(for: url)
        _ = url.startAccessingSecurityScopedResource()
    }
}

// MARK: - Codec

struct CodecSection: View {
    @Bindable var project: SequenceProject
    @AppStorage("sisr.ui.encodeAdvanced") private var showAdvanced = false

    var body: some View {
        Section {
            Picker("Codec", selection: $project.render.codec) {
                ForEach(OutputCodec.allCases) { codec in
                    Text(codec.displayName).tag(codec)
                }
            }
            .onChange(of: project.render.codec) { _, codec in
                if codec == .gif, project.render.fps > 10 {
                    project.render.fps = 4
                }
            }

            if project.render.codec.isImageSequence {
                imageSequenceControls
            }

            if supportsBitrateControls {
                DisclosureGroup(isExpanded: $showAdvanced) {
                    bitrateAdvancedControls
                } label: {
                    DisclosureLabel(
                        title: "Bitrate & quality",
                        subtitle: showAdvanced ? nil : bitrateSummary
                    )
                }
            }
        } header: {
            PanelSectionHeader(
                title: "Codec",
                systemImage: project.render.codec.isImageSequence ? "photo.stack" : "film"
            )
        }
    }

    @ViewBuilder
    private var imageSequenceControls: some View {
        let resolvedFormat = project.render.imageSequenceEncode.format.resolved(
            for: project.sequence?.ext
        )
        let qualityPercent = Int((project.render.imageSequenceEncode.clampedQuality * 100).rounded())

        Picker("Image format", selection: $project.render.imageSequenceEncode.format) {
            ForEach(ImageSequenceFormat.allCases) { format in
                Text(imageFormatOptionLabel(format)).tag(format)
            }
        }

        if resolvedFormat.isLossy {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Quality")
                    Spacer()
                    Text("\(qualityPercent)%")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { project.render.imageSequenceEncode.clampedQuality },
                        set: { project.render.imageSequenceEncode.quality = ImageSequenceEncodeSettings.clampQuality($0) }
                    ),
                    in: 0.1...1.0
                )
                .controlSize(.small)
                .onTapGesture(count: 2) {
                    project.render.imageSequenceEncode.quality = 1.0
                }
                Text(
                    project.render.imageSequenceEncode.clampedQuality >= 0.999
                        ? "Maximum \(resolvedFormat.displayName) quality. Unchanged frames matching source format copy losslessly."
                        : "Lower quality reduces file size with additional \(resolvedFormat.displayName) compression."
                )
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text("Lossless \(resolvedFormat.displayName) encoding (preserves 16-bit source depth and color profile).")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }

        Picker("Numbering", selection: $project.render.imageSequenceEncode.numbering) {
            ForEach(ImageSequenceNumbering.allCases) { mode in
                Text(mode.displayName).tag(mode)
            }
        }

        if !project.render.imageSequenceEncode.usesDefaultSettings {
            Button("Reset to defaults") {
                project.render.imageSequenceEncode.resetToDefaults()
            }
            .controlSize(.small)
        }
    }

    private func imageFormatOptionLabel(_ format: ImageSequenceFormat) -> String {
        guard format == .matchSource else { return format.displayName }
        let resolved = format.resolved(for: project.sequence?.ext)
        return "Match source (\(resolved.displayName))"
    }

    @ViewBuilder
    private var bitrateAdvancedControls: some View {
        let size = project.outputPixelSize
        let codec = project.render.codec
        let autoAvg = VideoBitrate.defaultAverageMbps(
            codec: codec,
            width: size.width,
            height: size.height
        )
        let autoMax = VideoBitrate.defaultMaxMbps(averageMbps: autoAvg)

        VStack(alignment: .leading, spacing: 10) {
            bitrateField(
                title: "Target bitrate",
                value: $project.render.videoEncode.averageBitRateMbps,
                placeholder: autoAvg,
                unit: "Mbps"
            )
            bitrateField(
                title: "Max bitrate",
                value: $project.render.videoEncode.maxBitRateMbps,
                placeholder: autoMax,
                unit: "Mbps"
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Quality")
                    Spacer()
                    Text(qualityLabel)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: {
                            project.render.videoEncode.quality ?? VideoBitrate.defaultQualityHint
                        },
                        set: { project.render.videoEncode.quality = min(1, max(0, $0)) }
                    ),
                    in: 0...1
                )
                .controlSize(.small)
                Text("Optional encoder hint (0–1). Leave on Auto unless you need it — bitrate is the main control.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            HStack {
                if project.render.videoEncode.quality != nil {
                    Button("Quality: Auto") {
                        project.render.videoEncode.quality = nil
                    }
                    .controlSize(.small)
                }
                Spacer()
                Button("Reset to defaults") {
                    project.render.videoEncode.resetToDefaults()
                }
                .controlSize(.small)
                .disabled(project.render.videoEncode.usesAutomaticDefaults)
            }
        }
        .padding(.top, 4)
    }

    private func bitrateField(
        title: String,
        value: Binding<Double?>,
        placeholder: Double,
        unit: String
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(
                "",
                value: Binding(
                    get: { value.wrappedValue ?? placeholder },
                    set: { newValue in
                        let clamped = max(0.1, newValue)
                        if abs(clamped - placeholder) < 0.05 {
                            value.wrappedValue = nil
                        } else {
                            value.wrappedValue = (clamped * 10).rounded() / 10
                        }
                    }
                ),
                format: .number.precision(.fractionLength(1))
            )
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .frame(width: 64)
            .textFieldStyle(.roundedBorder)
            Text(unit)
                .foregroundStyle(.secondary)
            if value.wrappedValue == nil {
                Text("Auto")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var supportsBitrateControls: Bool {
        switch project.render.codec {
        case .h264, .hevc: return true
        case .prores, .proresHQ, .gif, .imageSequence: return false
        }
    }

    private var bitrateSummary: String {
        let size = project.outputPixelSize
        let avg = project.render.videoEncode.resolvedAverageMbps(
            codec: project.render.codec,
            width: size.width,
            height: size.height
        )
        let max = project.render.videoEncode.resolvedMaxMbps(
            codec: project.render.codec,
            width: size.width,
            height: size.height
        )
        let auto = project.render.videoEncode.usesAutomaticDefaults ? "Auto · " : ""
        return String(format: "%@%.1f / %.1f Mbps", auto, avg, max)
    }

    private var qualityLabel: String {
        if let q = project.render.videoEncode.quality {
            return String(format: "%.2f", q)
        }
        return "Auto"
    }
}

// MARK: - Overlay

struct OverlaySection: View {
    @Bindable var project: SequenceProject

    var body: some View {
        Section {
            Picker("Burn-in", selection: $project.render.overlay) {
                ForEach(OverlayType.allCases) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.segmented)

            Toggle("Shot name", isOn: $project.render.showShotNameOverlay)
            if project.render.showShotNameOverlay, project.activeShotName == nil {
                Text("Shot name burn-in appears when a named shot is active.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if project.render.overlay == .date {
                VStack(alignment: .leading, spacing: 8) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 8)], alignment: .leading, spacing: 6) {
                        Toggle("Day", isOn: $project.render.dateParts.day)
                        Toggle("Month", isOn: $project.render.dateParts.month)
                        Toggle("Date", isOn: $project.render.dateParts.date)
                        Toggle("Year", isOn: $project.render.dateParts.year)
                        Toggle("Time", isOn: $project.render.dateParts.time)
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Text(sampleDate.isEmpty ? "—" : sampleDate)
                        .font(.system(.title3, design: .monospaced).weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous))
                }
            }

            if project.render.overlay == .frame {
                Picker("Numbering", selection: $project.render.frameNumberMode) {
                    Text("Sequence").tag(FrameNumberMode.countFromStart)
                    Text("Source numbers").tag(FrameNumberMode.useSourceNumbers)
                }
            }

            if project.render.overlay != .none || project.render.showShotNameOverlay {
                AdjustmentSliderRow(
                    title: "Background",
                    value: Binding(
                        get: { project.render.overlayBackgroundOpacity * 100 },
                        set: { project.render.overlayBackgroundOpacity = RenderSettings.clampOpacity($0 / 100) }
                    ),
                    range: 0...100,
                    resetValue: 50,
                    format: .number.precision(.fractionLength(0)),
                    unit: "%",
                    fieldWidth: 44
                )
            }
        } header: {
            PanelSectionHeader(title: "Overlay", systemImage: "text.below.photo")
        }
    }

    private var sampleDate: String {
        if let raw = project.dateString(at: project.playheadIndex) {
            return DateOverlayFormatter.format(raw, parts: project.render.dateParts)
        }
        return DateOverlayFormatter.format("2024:01:05 13:30:00", parts: project.render.dateParts)
    }
}
