import AppKit
import Foundation
import Observation
import SISRKit
import UniformTypeIdentifiers

@Observable
@MainActor
final class StillExportController {
    var isExporting = false
    var statusMessage: String?
    var errorMessage: String?
    var completedURL: URL?

    private let renderer = Renderer()
    private var exportTask: Task<Void, Never>?

    func exportPlayhead(
        project: SequenceProject,
        deflicker: DeflickerController?
    ) {
        guard !isExporting, project.hasSequence else { return }
        let sequenceIndex = project.playheadIndex
        guard let choice = presentSavePanel(project: project, sequenceIndex: sequenceIndex) else {
            return
        }
        let url = choice.url

        isExporting = true
        errorMessage = nil
        completedURL = nil
        statusMessage = "Exporting frame…"

        let snapshot = SequenceProjectSnapshot(
            from: project,
            deflickerAnalysis: deflicker?.matchingAnalysis(for: project)
        )
        let accessingDestination = url.startAccessingSecurityScopedResource()
        let sourceAccess = startSourceAccess(project: project)
        exportTask = Task { [renderer, self] in
            defer {
                if accessingDestination {
                    url.stopAccessingSecurityScopedResource()
                }
                sourceAccess.release()
            }
            do {
                let written = try await renderer.exportStill(
                    project: snapshot,
                    sequenceIndex: sequenceIndex,
                    to: url,
                    format: choice.format,
                    quality: choice.quality,
                    progress: { prog in
                        Task { @MainActor in
                            if let status = prog.statusMessage {
                                self.statusMessage = status
                            }
                        }
                    },
                    onDeflickerAnalysis: { analysis in
                        Task { @MainActor in
                            deflicker?.adopt(analysis, project: project)
                        }
                    }
                )
                await MainActor.run {
                    self.isExporting = false
                    self.statusMessage = nil
                    self.completedURL = written
                    NSWorkspace.shared.activateFileViewerSelecting([written])
                }
            } catch RenderError.cancelled {
                await MainActor.run {
                    self.isExporting = false
                    self.statusMessage = nil
                }
            } catch {
                await MainActor.run {
                    self.isExporting = false
                    self.statusMessage = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func cancel() {
        exportTask?.cancel()
        Task { await renderer.cancel() }
    }

    private func presentSavePanel(project: SequenceProject, sequenceIndex: Int) -> SaveChoice? {
        let options = StillExportSaveOptions.restored()
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = [options.format.utType]
        panel.title = "Export Frame"
        panel.message = "Save a still at the playhead with the same crop, grade, overlay, and output size as the rendered video."
        panel.prompt = "Export"
        panel.accessoryView = options.view
        panel.nameFieldStringValue = OutputNaming.stillFilename(
            baseName: project.render.outputBaseName,
            settings: project.render,
            cropLabel: project.render.preset == .original ? nil : project.render.preset.rawValue,
            outputSize: project.outputPixelSize,
            sequenceIndex: sequenceIndex,
            pad: project.sequence?.numberWidth ?? 4,
            format: options.format,
            shotName: project.activeShotName
        )
        options.onFormatChange = { [weak panel] (format: StillImageFormat) in
            panel?.allowedContentTypes = [format.utType]
            if let name = panel?.nameFieldStringValue {
                let stem = (name as NSString).deletingPathExtension
                panel?.nameFieldStringValue = "\(stem).\(format.fileExtension)"
            }
        }
        if let path = project.render.outputDirectoryPath, !path.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: path)
        } else if let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first {
            panel.directoryURL = movies
        }
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        options.save()
        return SaveChoice(url: url, format: options.format, quality: options.quality)
    }

    private struct SaveChoice {
        var url: URL
        var format: StillImageFormat
        var quality: Double
    }

    private func startSourceAccess(project: SequenceProject) -> SourceAccess {
        let access = SourceAccess()
        if let data = project.sourceBookmark, let resolved = BookmarkStore.resolve(data) {
            access.hold(resolved.url, started: resolved.didStartAccessing)
        } else if let path = project.sequence?.directory.path {
            let source = URL(fileURLWithPath: path)
            let started = source.startAccessingSecurityScopedResource()
            access.hold(source, started: started)
        }
        return access
    }

    private final class SourceAccess {
        private var url: URL?
        private var started = false

        func hold(_ url: URL, started: Bool) {
            self.url = url
            self.started = started
        }

        func release() {
            if started, let url {
                url.stopAccessingSecurityScopedResource()
            }
            url = nil
            started = false
        }
    }
}

/// Preview-style format menu and quality slider for the still save panel.
@MainActor
private final class StillExportSaveOptions: NSObject {
    private static let formatKey = "sisr.stillExport.format"
    private static let qualityKey = "sisr.stillExport.quality"

    var format: StillImageFormat
    var quality: Double
    var onFormatChange: ((StillImageFormat) -> Void)?

    let view = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 36))
    private let formatPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let qualitySlider = NSSlider(value: 0.92, minValue: 0.1, maxValue: 1, target: nil, action: nil)
    private let qualityValue = NSTextField(labelWithString: "")
    private let qualityCaption = NSTextField(labelWithString: "Quality")

    static func restored() -> StillExportSaveOptions {
        let defaults = UserDefaults.standard
        let format = StillImageFormat(rawValue: defaults.string(forKey: formatKey) ?? "") ?? .png
        let storedQuality = defaults.object(forKey: qualityKey) as? Double ?? 0.92
        return StillExportSaveOptions(format: format, quality: storedQuality)
    }

    init(format: StillImageFormat, quality: Double) {
        self.format = format
        self.quality = min(1, max(0.1, quality))
        super.init()
        buildView()
        syncControls()
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(format.rawValue, forKey: Self.formatKey)
        defaults.set(quality, forKey: Self.qualityKey)
    }

    private func buildView() {
        let formatCaption = NSTextField(labelWithString: "Format")
        formatCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        qualityCaption.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        qualityValue.font = .monospacedDigitSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        qualityValue.alignment = .right

        formatPopup.removeAllItems()
        for item in StillImageFormat.allCases {
            formatPopup.addItem(withTitle: item.displayName)
        }
        formatPopup.target = self
        formatPopup.action = #selector(formatChanged)

        qualitySlider.target = self
        qualitySlider.action = #selector(qualityChanged)
        qualitySlider.isContinuous = true

        let stack = NSStackView(views: [
            formatCaption, formatPopup, qualityCaption, qualitySlider, qualityValue,
        ])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            formatPopup.widthAnchor.constraint(equalToConstant: 88),
            qualitySlider.widthAnchor.constraint(greaterThanOrEqualToConstant: 140),
            qualityValue.widthAnchor.constraint(equalToConstant: 36),
        ])
    }

    private func syncControls() {
        if let index = StillImageFormat.allCases.firstIndex(of: format) {
            formatPopup.selectItem(at: index)
        }
        qualitySlider.doubleValue = quality
        qualityValue.stringValue = "\(Int((quality * 100).rounded()))%"
        let lossy = format.isLossy
        qualitySlider.isEnabled = lossy
        qualityCaption.isEnabled = lossy
        qualityValue.isEnabled = lossy
        qualityCaption.textColor = lossy ? .labelColor : .disabledControlTextColor
        qualityValue.textColor = lossy ? .secondaryLabelColor : .disabledControlTextColor
    }

    @objc private func formatChanged() {
        let index = formatPopup.indexOfSelectedItem
        guard StillImageFormat.allCases.indices.contains(index) else { return }
        format = StillImageFormat.allCases[index]
        syncControls()
        onFormatChange?(format)
    }

    @objc private func qualityChanged() {
        quality = qualitySlider.doubleValue
        qualityValue.stringValue = "\(Int((quality * 100).rounded()))%"
    }
}
