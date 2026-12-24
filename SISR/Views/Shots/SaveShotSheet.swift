import SwiftUI
import SISRKit

struct SaveShotSheet: View {
    enum Mode {
        case create
        case saveAsNew(originalName: String)
        case rename(existingName: String)
    }

    var mode: Mode
    var project: SequenceProject
    var deflicker: DeflickerController
    var onCancel: () -> Void
    var onSave: (String) -> Void

    @State private var name: String = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.title3.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Shot name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Shot name", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit(saveIfValid)
                if isDuplicate {
                    Text("A shot with this name already exists. Choose a unique name so rendered files don’t collide.")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else if trimmed.isEmpty {
                    Text("Enter a name to save this shot.")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            if showsCaptureSummary {
                if case .saveAsNew(let originalName) = mode {
                    Text("The current settings will be saved as a new shot. “\(originalName)” stays as last saved.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                summaryPills
            }

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button(saveTitle, action: saveIfValid)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 420)
        .onAppear {
            switch mode {
            case .create:
                name = project.nextSuggestedShotName()
            case .saveAsNew:
                name = project.nextSaveAsNewShotName()
            case .rename(let existing):
                name = existing
            }
            nameFocused = true
        }
    }

    private var title: String {
        switch mode {
        case .create: return "Save Shot"
        case .saveAsNew: return "Save as New Shot"
        case .rename: return "Rename Shot"
        }
    }

    private var saveTitle: String {
        switch mode {
        case .create, .saveAsNew: return "Save"
        case .rename: return "Rename"
        }
    }

    private var showsCaptureSummary: Bool {
        switch mode {
        case .create, .saveAsNew: return true
        case .rename: return false
        }
    }

    private var trimmed: String { ShotNaming.sanitized(name) }

    private var ignoringName: String? {
        if case .rename(let existing) = mode { return existing }
        return nil
    }

    private var isDuplicate: Bool {
        ShotNaming.isDuplicate(trimmed, existing: project.shots.map(\.name), ignoring: ignoringName)
    }

    private var canSave: Bool {
        !trimmed.isEmpty && !isDuplicate
    }

    private var summaryPills: some View {
        let range = project.timeline.clamped(to: project.frameCount)
        return VStack(alignment: .leading, spacing: 8) {
            Text("This shot will remember")
                .font(.caption)
                .foregroundStyle(.secondary)
            FlowPills(items: [
                project.outputPixelSize.label,
                "Fr \(range.inIndex + 1)–\(range.outIndex + 1)",
                project.adjustments.color.isIdentity && project.adjustments.detail.isIdentity
                    ? "Grade off" : "Grade on",
                deflickerSummary,
                "\(fpsLabel) · \(project.render.speed.displayName)",
            ])
        }
    }

    private var deflickerSummary: String {
        if !project.adjustments.deflicker.enabled { return "Deflicker off" }
        if deflicker.matchingAnalysis(for: project) != nil {
            return "Deflicker + analysis"
        }
        return "Deflicker on"
    }

    private var fpsLabel: String {
        let fps = project.render.fps
        if fps == fps.rounded() { return "\(Int(fps)) fps" }
        return String(format: "%.2f fps", fps)
    }

    private func saveIfValid() {
        guard canSave else { return }
        onSave(trimmed)
    }
}

private struct FlowPills: View {
    let items: [String]

    var body: some View {
        FlexibleWrap(spacing: 6) {
            ForEach(items, id: \.self) { item in
                MetricPill(text: item)
            }
        }
    }
}

/// Simple wrapping layout for summary pills.
private struct FlexibleWrap<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        // Horizontal wrap via a LazyVGrid keeps the sheet compact without custom layout math.
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 88), spacing: spacing, alignment: .leading)],
            alignment: .leading,
            spacing: spacing
        ) {
            content()
        }
    }
}
