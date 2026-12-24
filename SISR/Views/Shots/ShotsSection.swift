import SwiftUI
import SISRKit

struct ShotActions {
    var saveNew: () -> Void = {}
    var saveAsNew: () -> Void = {}
    var update: () -> Void = {}
    var revert: () -> Void = {}
    var recall: (UUID) -> Void = { _ in }
    var rename: (UUID) -> Void = { _ in }
    var duplicate: (UUID) -> Void = { _ in }
    var delete: (UUID) -> Void = { _ in }
    var deselect: () -> Void = {}
    var render: (UUID) -> Void = { _ in }
    var move: (UUID, Int) -> Void = { _, _ in }
}

struct ShotsSection: View {
    @Bindable var project: SequenceProject
    var frameCache: FrameCache
    var deflicker: DeflickerController
    var isRendering: Bool
    var actions: ShotActions

    var body: some View {
        if project.hasSequence {
            Section {
                if project.shots.isEmpty {
                    emptyState
                } else {
                    shotList
                }
            } header: {
                PanelSectionHeader(title: "Shots", systemImage: "square.stack")
            }
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Save the current crop, grade, range, and analysis as a named shot to recall later. Optional — you can still render without saving.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: actions.saveNew) {
                Label("Save Shot…", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .disabled(isRendering)
        }
    }

    private var shotList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(project.shots) { shot in
                shotRow(shot)
            }

            HStack(spacing: 8) {
                Button(action: actions.saveNew) {
                    Label("Save Shot…", systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .disabled(isRendering)

                if project.activeShotID != nil {
                    Button("Free Edit", action: actions.deselect)
                        .controlSize(.small)
                        .help("Keep current settings without an active shot name")
                        .disabled(isRendering)
                }
            }
        }
    }

    @ViewBuilder
    private func shotRow(_ shot: Shot) -> some View {
        let isActive = project.activeShotID == shot.id
        let modified = isActive && project.isActiveShotModified(currentAnalysis: deflicker.matchingAnalysis(for: project))
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                ShotThumbnail(
                    url: thumbnailURL(for: shot),
                    frameCache: frameCache
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(shot.name)
                            .font(.callout.weight(isActive ? .semibold : .medium))
                            .lineLimit(1)
                        if modified {
                            Text("Modified")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                    HStack(spacing: 6) {
                        Text(metadata(for: shot))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if shot.hasSavedDeflickerAnalysis {
                            Image(systemName: "waveform.path.ecg")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .help("Deflicker analysis saved with this shot")
                        }
                    }
                }
                Spacer(minLength: 4)
                Menu {
                    shotMenu(shot, isActive: isActive)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 22)
            }
            .padding(8)
            .background(
                isActive ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Theme.controlCorner, style: .continuous)
                    .strokeBorder(isActive ? Color.accentColor.opacity(0.45) : Color.clear, lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard !isRendering else { return }
                actions.recall(shot.id)
            }
            .contextMenu {
                shotMenu(shot, isActive: isActive)
            }

            if isActive && modified {
                HStack(spacing: 8) {
                    Button("Update", action: actions.update)
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    Button("Save as New…", action: actions.saveAsNew)
                        .controlSize(.small)
                        .help("Save the current settings as a new shot and leave this shot unchanged")
                    Button("Revert", action: actions.revert)
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
            }
        }
        .disabled(isRendering)
    }

    @ViewBuilder
    private func shotMenu(_ shot: Shot, isActive: Bool) -> some View {
        Button("Recall") { actions.recall(shot.id) }
        if isActive {
            Button("Update") { actions.update() }
            Button("Save as New…") { actions.saveAsNew() }
            Button("Revert") { actions.revert() }
        }
        Button("Rename…") { actions.rename(shot.id) }
        Button("Duplicate") { actions.duplicate(shot.id) }
        Button("Render Shot") { actions.render(shot.id) }
        Divider()
        Button("Move Up") { actions.move(shot.id, -1) }
            .disabled(project.shots.first?.id == shot.id)
        Button("Move Down") { actions.move(shot.id, 1) }
            .disabled(project.shots.last?.id == shot.id)
        Divider()
        Button("Delete", role: .destructive) { actions.delete(shot.id) }
    }

    private func thumbnailURL(for shot: Shot) -> URL? {
        guard let frames = project.sequence?.frames else { return nil }
        let index = min(max(0, shot.settings.playheadIndex), max(0, frames.count - 1))
        guard frames.indices.contains(index) else { return frames.first?.url }
        return frames[index].url
    }

    private func metadata(for shot: Shot) -> String {
        let size = shot.settings.output.preset == .original
            ? "Native"
            : shot.settings.output.preset.displayName
        let range = shot.settings.timeline
        return "\(size) · Fr \(range.inIndex + 1)–\(range.outIndex + 1)"
    }
}

private struct ShotThumbnail: View {
    var url: URL?
    var frameCache: FrameCache
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.black.opacity(0.35))
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: 44, height: 28)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .task(id: url?.path) {
            guard let url else { return }
            if let cached = frameCache.cachedThumbnail(for: url, maxPixelSize: 88) {
                image = cached
                return
            }
            image = await frameCache.thumbnail(for: url, maxPixelSize: 88)
        }
    }
}
