import AppKit
import SwiftUI
import SISRKit
import UniformTypeIdentifiers

struct ContentView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(RecentDocumentsStore.self) private var recent

    @State private var project = SequenceProject()
    @State private var renderController = RenderController()
    @State private var stillExport = StillExportController()
    @State private var frameCache = FrameCache()
    @State private var showInspector = true
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var playback = PlaybackController()
    @State private var deflicker = DeflickerController()
    @State private var autosaveTask: Task<Void, Never>?
    @State private var showRenderError = false
    @State private var showStillExportError = false
    @State private var sessionAccess = BookmarkStore.SessionAccess()

    @State private var shotSheet: ShotSheetMode?
    @State private var renameShotID: UUID?
    @State private var showUnsavedShotAlert = false
    @State private var pendingAction: PendingShotAction?
    @State private var pendingSaveAsNewThen: PendingShotAction?
    @State private var locateProject: LocateProjectRequest?
    @State private var projectError: String?
    @State private var showProjectError = false

    var body: some View {
        decoratedContent
            .modifier(ProjectSessionNotificationsModifier(
                project: project,
                renderController: renderController,
                frameCache: frameCache,
                deflicker: deflicker,
                openSequence: openSequence,
                openDirectory: { url in requestOpenDirectory(url) },
                closeSequence: { requestCloseSequence() },
                scheduleAutosave: scheduleAutosave,
                exportFrame: exportCurrentFrame
            ))
            .modifier(ShotSessionNotificationsModifier(
                openProject: openProjectPanel,
                openProjectURL: { url in requestOpenProject(url) },
                saveProject: { saveProject(forcePanel: false) },
                saveProjectAs: { saveProject(forcePanel: true) },
                saveNewShot: presentSaveNewShot,
                saveShotAsNew: presentSaveAsNewShot,
                updateActiveShot: updateActiveShot,
                revertActiveShot: revertActiveShot,
                duplicateActiveShot: duplicateActiveShot,
                previousShot: { stepShot(-1) },
                nextShot: { stepShot(1) },
                deselectShot: { requestDeselectShot() }
            ))
            .modifier(PlaybackTransportNotificationsModifier(
                project: project,
                playback: playback
            ))
            .onChange(of: project.crop) { _, _ in
                scheduleAutosave()
                deflicker.refresh(project: project)
            }
            .onChange(of: project.adjustments) { _, _ in
                scheduleAutosave()
                deflicker.refresh(project: project)
            }
            .onChange(of: project.render) { _, _ in
                scheduleAutosave()
                deflicker.refresh(project: project)
            }
            .onChange(of: project.timeline) { _, _ in deflicker.refresh(project: project) }
            .onChange(of: project.playheadIndex) { _, _ in
                guard !playback.isPlaying else { return }
                scheduleAutosave()
            }
            .onChange(of: playback.isPlaying) { _, playing in
                if !playing {
                    scheduleAutosave()
                }
            }
            .onChange(of: deflicker.analysisVersion) { _, _ in
                // Skip reset-to-nil so opening another sequence cannot wipe the previous sidecars.
                guard deflicker.analysis != nil else { return }
                persistAnalyses()
            }
            .onChange(of: renderController.errorMessage) { _, newValue in
                showRenderError = newValue != nil
            }
            .onChange(of: stillExport.errorMessage) { _, newValue in
                showStillExportError = newValue != nil
            }
            .onDrop(of: [.fileURL], isTargeted: nil, perform: handleDrop)
    }

    private var decoratedContent: some View {
        alertedContent
            .sheet(item: $shotSheet) { mode in
                SaveShotSheet(
                    mode: mode.sheetMode,
                    project: project,
                    deflicker: deflicker,
                    onCancel: {
                        shotSheet = nil
                        pendingSaveAsNewThen = nil
                    },
                    onSave: { name in
                        handleShotSheetSave(name: name, mode: mode)
                    }
                )
            }
            .sheet(item: $locateProject) { request in
                LocateSequenceSheet(
                    projectName: request.document.projectName,
                    sourcePath: request.document.sourcePath,
                    onCancel: { locateProject = nil },
                    onLocate: { folder in
                        locateProject = nil
                        finishOpeningProject(
                            document: request.document,
                            fileURL: request.fileURL,
                            sequenceURL: folder,
                            bookmark: BookmarkStore.bookmark(for: folder)
                        )
                    }
                )
            }
    }

    private var alertedContent: some View {
        chromeContent
            .alert("Render Error", isPresented: $showRenderError) {
                Button("Copy Details") { copyErrorDetails() }
                Button("OK", role: .cancel) { renderController.errorMessage = nil }
            } message: {
                Text(renderController.errorMessage ?? "")
            }
            .alert("Export Frame Error", isPresented: $showStillExportError) {
                Button("OK", role: .cancel) { stillExport.errorMessage = nil }
            } message: {
                Text(stillExport.errorMessage ?? "")
            }
            .alert("Project Error", isPresented: $showProjectError) {
                Button("OK", role: .cancel) { projectError = nil }
            } message: {
                Text(projectError ?? "")
            }
            .alert("Unsaved shot changes", isPresented: $showUnsavedShotAlert) {
                Button("Save Changes") { resolveUnsaved(save: true, saveAsNew: false) }
                Button("Save as New…") { resolveUnsaved(save: false, saveAsNew: true) }
                Button("Discard", role: .destructive) { resolveUnsaved(save: false, saveAsNew: false) }
                Button("Cancel", role: .cancel) {
                    pendingAction = nil
                }
            } message: {
                Text("The active shot has unsaved changes. Save them, save as a new shot, or discard before continuing.")
            }
    }

    private var chromeContent: some View {
        mainSplit
            .toolbar { toolbarContent }
            .navigationTitle(project.displayTitle)
            .navigationSubtitle(project.subtitle)
            .onAppear(perform: setupOnAppear)
            .onChange(of: settings.notifyOnRenderComplete) { _, enabled in
                renderController.notifyOnRenderComplete = enabled
            }
    }

    private var mainSplit: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                project: project,
                renderController: renderController,
                frameCache: frameCache,
                deflicker: deflicker,
                isExportingStill: stillExport.isExporting,
                exportFrame: exportCurrentFrame,
                shotActions: shotActions
            )
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 360)
        } detail: {
            detailColumn
        }
    }

    private var detailColumn: some View {
        VStack(spacing: 0) {
            ViewerView(
                project: project,
                frameCache: frameCache,
                playback: playback,
                deflicker: deflicker
            )
            TimelineView(
                project: project,
                frameCache: frameCache,
                playback: playback,
                isExportingStill: stillExport.isExporting,
                stillExportStatus: stillExport.statusMessage,
                canExportStill: !renderController.isRendering,
                exportStill: exportCurrentFrame
            )
            .frame(height: 120)
        }
        .background(Theme.viewerCanvas)
        .inspector(isPresented: $showInspector) {
            InspectorView(project: project, deflicker: deflicker)
                .inspectorColumnWidth(min: 280, ideal: 320, max: 400)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button(action: openSequence) {
                Label("Open", systemImage: "folder")
            }
            .help("Open image sequence (⌘O)")

            Button(action: { requestCloseSequence() }) {
                Label("Close", systemImage: "xmark.circle")
            }
            .help("Close sequence (⇧⌘W)")
            .disabled(!project.hasSequence || renderController.isRendering)
        }

        if project.hasSequence {
            ToolbarItemGroup(placement: .principal) {
                shotSwitcher
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            ControlGroup {
                Toggle(isOn: showOriginalBinding) {
                    Label("Original", systemImage: "square.split.2x1")
                }
                .help("Before / After (\\)")

                Menu {
                    Button("Fit") { playback.zoomMode = .fit }
                    Button("100%") { playback.zoomMode = .actual }
                    Button("200%") { playback.zoomMode = .double }
                } label: {
                    Label("Zoom", systemImage: "plus.magnifyingglass")
                }
            }

            Toggle(isOn: $showInspector) {
                Label("Inspector", systemImage: "sidebar.trailing")
            }

            if renderController.isRendering {
                ProgressView(value: renderController.progress?.fraction ?? 0)
                    .controlSize(.small)
                    .frame(width: 110)
                    .help(renderController.progress?.statusMessage ?? "Rendering…")
            }

            Button {
                renderController.start(
                    project: project,
                    frameCache: frameCache,
                    deflicker: deflicker
                )
            } label: {
                Label("Render", systemImage: project.render.codec.isImageSequence ? "photo.stack" : "film")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!project.hasSequence || renderController.isRendering)

            Button(action: exportCurrentFrame) {
                Label("Export Frame", systemImage: "camera")
            }
            .help("Export a still of the playhead frame (⇧⌘E)")
            .disabled(!project.hasSequence || renderController.isRendering || stillExport.isExporting)
        }
    }

    private var shotSwitcher: some View {
        let modified = project.isActiveShotModified(currentAnalysis: deflicker.matchingAnalysis(for: project))
        return ControlGroup {
            Menu {
                Button("No Shot") { requestDeselectShot() }
                if !project.shots.isEmpty {
                    Divider()
                    ForEach(project.shots) { shot in
                        Button(shot.name) { requestRecall(shot.id) }
                    }
                }
                Divider()
                Button("Save New Shot…") { presentSaveNewShot() }
                Button("Save as New Shot…") { presentSaveAsNewShot() }
                    .disabled(project.activeShotID == nil)
                Button("Update") { updateActiveShot() }
                    .disabled(project.activeShotID == nil || !modified)
                Button("Revert") { revertActiveShot() }
                    .disabled(project.activeShotID == nil || !modified)
                Button("Deselect Shot") { requestDeselectShot() }
                    .disabled(project.activeShotID == nil)
            } label: {
                Label(shotSwitcherTitle, systemImage: "square.stack")
            }
            .disabled(renderController.isRendering)

            if modified {
                Button("Update") { updateActiveShot() }
                    .disabled(renderController.isRendering)
                Button("Save as New…") { presentSaveAsNewShot() }
                    .help("Save the current settings as a new shot")
                    .disabled(renderController.isRendering)
            } else {
                Button {
                    presentSaveNewShot()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Save Shot… (⌥⌘S)")
                .disabled(renderController.isRendering)
            }
        }
        .help("Switch shots or save the current settings")
    }

    private var shotSwitcherTitle: String {
        if let name = project.activeShotName {
            let modified = project.isActiveShotModified(currentAnalysis: deflicker.matchingAnalysis(for: project))
            return modified ? "\(name) •" : name
        }
        return project.shots.isEmpty ? "No Shot" : "No Shot"
    }

    private var shotActions: ShotActions {
        ShotActions(
            saveNew: presentSaveNewShot,
            saveAsNew: presentSaveAsNewShot,
            update: updateActiveShot,
            revert: revertActiveShot,
            recall: { requestRecall($0) },
            rename: { id in
                renameShotID = id
                if let shot = project.shots.first(where: { $0.id == id }) {
                    shotSheet = .rename(shot.name)
                }
            },
            duplicate: { id in
                _ = project.duplicateShot(id: id)
                persistShotsAndAnalyses()
                scheduleAutosave()
            },
            delete: { id in
                project.deleteShot(id: id)
                persistShotsAndAnalyses()
                scheduleAutosave()
            },
            deselect: { requestDeselectShot() },
            render: { id in requestRenderShot(id) },
            move: { id, delta in
                project.moveShot(id: id, by: delta)
                scheduleAutosave()
            }
        )
    }

    private var showOriginalBinding: Binding<Bool> {
        Binding(
            get: { project.showOriginal },
            set: { newValue in
                project.showOriginal = newValue
                if newValue {
                    project.previewOutputFull = false
                }
            }
        )
    }

    private func setupOnAppear() {
        frameCache = FrameCache(countLimit: settings.previewCacheLimit)
        project.render.fps = settings.defaultFPS
        project.render.codec = settings.defaultCodec
        renderController.notifyOnRenderComplete = settings.notifyOnRenderComplete
    }

    private func openSequence() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = "Choose a folder containing a numbered image sequence"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        requestOpenDirectory(url)
    }

    private func openProjectPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [sisrProjectType]
        panel.message = "Choose a SISR project"
        panel.prompt = "Open"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        requestOpenProject(url)
    }

    private func requestOpenDirectory(_ url: URL) {
        guardUnsaved(then: .openDirectory(url))
    }

    private func requestOpenProject(_ url: URL) {
        guardUnsaved(then: .openProject(url))
    }

    private func requestCloseSequence() {
        guardUnsaved(then: .close)
    }

    private func requestRecall(_ id: UUID) {
        if project.activeShotID == id { return }
        guardUnsaved(then: .recall(id))
    }

    private func requestDeselectShot() {
        guard project.activeShotID != nil else { return }
        guardUnsaved(then: .deselect)
    }

    private func requestRenderShot(_ id: UUID) {
        if project.activeShotID == id {
            startRender()
            return
        }
        guardUnsaved(then: .renderShot(id))
    }

    private func guardUnsaved(then action: PendingShotAction) {
        if project.hasSequence,
           project.activeShotID != nil,
           project.isActiveShotModified(currentAnalysis: deflicker.matchingAnalysis(for: project))
        {
            pendingAction = action
            showUnsavedShotAlert = true
            return
        }
        perform(action)
    }

    private func resolveUnsaved(save: Bool, saveAsNew: Bool) {
        let action = pendingAction
        pendingAction = nil
        if save {
            updateActiveShot()
            if let action { perform(action) }
            return
        }
        if saveAsNew {
            pendingSaveAsNewThen = action
            presentSaveAsNewShot()
            return
        }
        if let action { perform(action) }
    }

    private func perform(_ action: PendingShotAction) {
        switch action {
        case .openDirectory(let url):
            loadDirectory(url)
        case .openProject(let url):
            loadProject(url)
        case .close:
            closeSequence()
        case .recall(let id):
            recallShot(id)
        case .deselect:
            project.deselectShot()
            scheduleAutosave()
        case .renderShot(let id):
            recallShot(id)
            startRender()
        }
    }

    private func closeSequence() {
        guard !renderController.isRendering else { return }
        playback.stop()
        stillExport.cancel()
        persistWorkspace()
        persistAnalyses()
        project.close()
        deflicker.reset()
        frameCache.clear()
        sessionAccess.release()
        renderController.progress = nil
        renderController.completedURL = nil
        renderController.errorMessage = nil
        stillExport.errorMessage = nil
        stillExport.completedURL = nil
    }

    private func exportCurrentFrame() {
        stillExport.exportPlayhead(
            project: project,
            deflicker: deflicker
        )
    }

    private func startRender() {
        renderController.start(
            project: project,
            frameCache: frameCache,
            deflicker: deflicker
        )
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let path = String(data: data, encoding: .utf8),
                  let url = URL(string: path)
            else { return }
            if url.pathExtension.lowercased() == SISRProjectDocument.fileExtension {
                Task { @MainActor in
                    requestOpenProject(url)
                }
                return
            }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir),
                  isDir.boolValue
            else { return }
            Task { @MainActor in
                requestOpenDirectory(url)
            }
        }
        return true
    }

    private func loadDirectory(_ url: URL, projectFile: URL? = nil, document: SISRProjectDocument? = nil) {
        persistWorkspace()
        persistAnalyses()
        let bookmark = BookmarkStore.bookmark(for: url)
        let started = url.startAccessingSecurityScopedResource()
        var startedProject = false
        if let projectFile {
            startedProject = projectFile.startAccessingSecurityScopedResource()
        }
        sessionAccess.replace(
            sequence: url,
            startedSequence: started,
            projectFile: projectFile,
            startedProject: startedProject
        )
        do {
            deflicker.reset()
            try project.load(directory: url, bookmark: bookmark)
            if let document {
                project.restore(document: document, fileURL: projectFile)
            } else if let saved = ProjectPersistence.load(forSourcePath: url.path) {
                project.restore(saved)
                project.shotAnalyses = ProjectPersistence.loadShotAnalyses(
                    forSourcePath: url.path,
                    shotIDs: project.shots.map(\.id)
                )
                if var workspace = ProjectPersistence.loadWorkspaceAnalysis(forSourcePath: url.path) {
                    workspace = workspace.rebased(toDirectoryPath: url.path)
                    project.workspaceAnalysis = workspace
                } else if let id = project.activeShotID {
                    project.workspaceAnalysis = project.shotAnalyses[id]
                }
            }
            recent.add(
                url: url,
                bookmark: bookmark,
                kind: .sequence,
                shotCount: project.shots.count
            )
            if let projectFile {
                recent.add(
                    url: projectFile,
                    bookmark: BookmarkStore.bookmark(for: projectFile),
                    kind: .project,
                    shotCount: project.shots.count
                )
            }
            frameCache.clear()
            deflicker.applySavedAnalysis(project.workspaceAnalysis, for: project)
            persistAnalyses()
            scheduleAutosave()
        } catch {
            project.loadError = error.localizedDescription
        }
    }

    private func loadProject(_ url: URL) {
        _ = url.startAccessingSecurityScopedResource()
        do {
            let document = try ProjectPersistence.loadProjectDocument(from: url)
            if let resolved = resolveSequence(for: document) {
                finishOpeningProject(
                    document: document,
                    fileURL: url,
                    sequenceURL: resolved.url,
                    bookmark: resolved.bookmark
                )
            } else {
                locateProject = LocateProjectRequest(document: document, fileURL: url)
            }
        } catch {
            projectError = error.localizedDescription
            showProjectError = true
        }
    }

    private func finishOpeningProject(
        document: SISRProjectDocument,
        fileURL: URL,
        sequenceURL: URL,
        bookmark: Data?
    ) {
        loadDirectory(sequenceURL, projectFile: fileURL, document: document)
        if project.sourceBookmark == nil {
            project.sourceBookmark = bookmark
        }
        persistWorkspace()
        persistAnalyses()
    }

    private func resolveSequence(for document: SISRProjectDocument) -> (url: URL, bookmark: Data?)? {
        if let data = document.sourceBookmark, let resolved = BookmarkStore.resolve(data) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: resolved.url.path, isDirectory: &isDir), isDir.boolValue {
                return (resolved.url, data)
            }
        }
        if let path = document.sourcePath ?? document.workspace.sourcePath {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                let url = URL(fileURLWithPath: path)
                return (url, BookmarkStore.bookmark(for: url) ?? document.sourceBookmark)
            }
        }
        return nil
    }

    private func presentSaveNewShot() {
        guard project.hasSequence, !renderController.isRendering else { return }
        renameShotID = nil
        shotSheet = .create
    }

    private func presentSaveAsNewShot() {
        guard project.hasSequence, !renderController.isRendering else { return }
        renameShotID = nil
        if let originalName = project.activeShotName {
            shotSheet = .saveAsNew(originalName)
        } else {
            shotSheet = .create
        }
    }

    private func handleShotSheetSave(name: String, mode: ShotSheetMode) {
        shotSheet = nil
        switch mode {
        case .create, .saveAsNew:
            _ = project.saveNewShot(name: name, analysis: deflicker.matchingAnalysis(for: project))
            persistShotsAndAnalyses()
            scheduleAutosave()
            if let pending = pendingSaveAsNewThen {
                pendingSaveAsNewThen = nil
                perform(pending)
            }
        case .rename:
            if let id = renameShotID {
                project.renameShot(id: id, to: name)
                scheduleAutosave()
            }
            renameShotID = nil
        }
    }

    private func updateActiveShot() {
        guard project.activeShotID != nil else { return }
        _ = project.updateActiveShot(analysis: deflicker.matchingAnalysis(for: project))
        persistShotsAndAnalyses()
        scheduleAutosave()
    }

    private func revertActiveShot() {
        guard project.activeShotID != nil else { return }
        let analysis = project.revertActiveShot()
        deflicker.applySavedAnalysis(analysis, for: project)
        scheduleAutosave()
    }

    private func duplicateActiveShot() {
        guard let id = project.activeShotID else { return }
        _ = project.duplicateShot(id: id)
        persistShotsAndAnalyses()
        scheduleAutosave()
    }

    private func recallShot(_ id: UUID) {
        let analysis = project.recallShot(id: id)
        deflicker.applySavedAnalysis(analysis, for: project)
        scheduleAutosave()
    }

    private func stepShot(_ delta: Int) {
        guard !project.shots.isEmpty else { return }
        let ids = project.shots.map(\.id)
        let current = project.activeShotID.flatMap { ids.firstIndex(of: $0) }
        let nextIndex: Int
        if let current {
            nextIndex = (current + delta + ids.count) % ids.count
        } else {
            nextIndex = delta > 0 ? 0 : ids.count - 1
        }
        requestRecall(ids[nextIndex])
    }

    private func saveProject(forcePanel: Bool) {
        guard project.hasSequence else { return }
        if project.activeShotID != nil,
           project.isActiveShotModified(currentAnalysis: deflicker.matchingAnalysis(for: project)),
           project.projectFileURL != nil,
           !forcePanel
        {
            updateActiveShot()
        }

        let destination: URL?
        if !forcePanel, let existing = project.projectFileURL {
            destination = existing
        } else {
            destination = presentProjectSavePanel()
        }
        guard let destination else { return }

        let name = destination.deletingPathExtension().lastPathComponent
        project.projectName = name
        project.projectFileURL = destination
        let started = destination.startAccessingSecurityScopedResource()
        sessionAccess.hold(destination, started: started)
        do {
            let document = project.makeProjectDocument(name: name)
            try ProjectPersistence.saveProjectDocument(document, to: destination)
            recent.add(
                url: destination,
                bookmark: BookmarkStore.bookmark(for: destination),
                kind: .project,
                shotCount: project.shots.count
            )
            persistWorkspace()
            persistAnalyses()
        } catch {
            projectError = error.localizedDescription
            showProjectError = true
        }
    }

    private func presentProjectSavePanel() -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [sisrProjectType]
        panel.title = "Save Project"
        panel.prompt = "Save"
        panel.nameFieldStringValue = (project.projectName ?? project.sequence?.displayName ?? "Untitled")
            + ".\(SISRProjectDocument.fileExtension)"
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            persistWorkspace()
        }
    }

    private func persistWorkspace() {
        guard project.hasSequence else { return }
        ProjectPersistence.save(project.persistedState)
        if let path = project.sequence?.directory.path {
            recent.updateShotCount(path: path, shotCount: project.shots.count)
        }
    }

    private func persistAnalyses() {
        guard let path = project.sequence?.directory.path else { return }
        project.workspaceAnalysis = deflicker.matchingAnalysis(for: project) ?? deflicker.analysis
        ProjectPersistence.saveWorkspaceAnalysis(project.workspaceAnalysis, forSourcePath: path)
        for shot in project.shots {
            ProjectPersistence.saveShotAnalysis(
                project.shotAnalyses[shot.id],
                shotID: shot.id,
                forSourcePath: path
            )
        }
        ProjectPersistence.pruneShotAnalyses(
            keeping: Set(project.shots.map(\.id)),
            forSourcePath: path
        )
    }

    private func persistShotsAndAnalyses() {
        persistWorkspace()
        persistAnalyses()
    }

    private func copyErrorDetails() {
        guard let msg = renderController.errorMessage else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(msg, forType: .string)
    }

    private var sisrProjectType: UTType {
        UTType(exportedAs: SISRProjectDocument.utTypeIdentifier)
    }
}

private enum PendingShotAction {
    case openDirectory(URL)
    case openProject(URL)
    case close
    case recall(UUID)
    case deselect
    case renderShot(UUID)
}

private enum ShotSheetMode: Identifiable {
    case create
    case saveAsNew(String)
    case rename(String)

    var id: String {
        switch self {
        case .create: return "create"
        case .saveAsNew(let name): return "saveAsNew-\(name)"
        case .rename(let name): return "rename-\(name)"
        }
    }

    var sheetMode: SaveShotSheet.Mode {
        switch self {
        case .create: return .create
        case .saveAsNew(let name): return .saveAsNew(originalName: name)
        case .rename(let name): return .rename(existingName: name)
        }
    }
}

private struct LocateProjectRequest: Identifiable {
    var id: String { fileURL.path }
    var document: SISRProjectDocument
    var fileURL: URL
}

private struct LocateSequenceSheet: View {
    var projectName: String
    var sourcePath: String?
    var onCancel: () -> Void
    var onLocate: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Locate Sequence Folder")
                .font(.title3.weight(.semibold))
            Text("SISR couldn’t open the image sequence for “\(projectName)”. Choose the folder that contains the numbered frames.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let sourcePath, !sourcePath.isEmpty {
                Text(sourcePath)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Locate Folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseFiles = false
                    panel.canChooseDirectories = true
                    panel.allowsMultipleSelection = false
                    panel.prompt = "Use Folder"
                    if panel.runModal() == .OK, let url = panel.url {
                        onLocate(url)
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

/// File / render / mark notifications — kept separate for faster type-checking.
private struct ProjectSessionNotificationsModifier: ViewModifier {
    var project: SequenceProject
    var renderController: RenderController
    var frameCache: FrameCache
    var deflicker: DeflickerController
    var openSequence: () -> Void
    var openDirectory: (URL) -> Void
    var closeSequence: () -> Void
    var scheduleAutosave: () -> Void
    var exportFrame: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sisrOpenSequence)) { _ in
                openSequence()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrOpenDirectoryURL)) { note in
                if let url = note.object as? URL {
                    openDirectory(url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrCloseSequence)) { _ in
                closeSequence()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrRender)) { _ in
                renderController.start(
                    project: project,
                    frameCache: frameCache,
                    deflicker: deflicker
                )
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrExportFrame)) { _ in
                exportFrame()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSetIn)) { _ in
                project.setInPoint()
                scheduleAutosave()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSetOut)) { _ in
                project.setOutPoint()
                scheduleAutosave()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrClearInOut)) { _ in
                project.clearInOut()
                scheduleAutosave()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrToggleOriginal)) { _ in
                project.showOriginal.toggle()
            }
    }
}

private struct ShotSessionNotificationsModifier: ViewModifier {
    var openProject: () -> Void
    var openProjectURL: (URL) -> Void
    var saveProject: () -> Void
    var saveProjectAs: () -> Void
    var saveNewShot: () -> Void
    var saveShotAsNew: () -> Void
    var updateActiveShot: () -> Void
    var revertActiveShot: () -> Void
    var duplicateActiveShot: () -> Void
    var previousShot: () -> Void
    var nextShot: () -> Void
    var deselectShot: () -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sisrOpenProject)) { _ in
                openProject()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrOpenProjectURL)) { note in
                if let url = note.object as? URL {
                    openProjectURL(url)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSaveProject)) { _ in
                saveProject()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSaveProjectAs)) { _ in
                saveProjectAs()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSaveNewShot)) { _ in
                saveNewShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrSaveShotAsNew)) { _ in
                saveShotAsNew()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrUpdateActiveShot)) { _ in
                updateActiveShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrRevertActiveShot)) { _ in
                revertActiveShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrDuplicateActiveShot)) { _ in
                duplicateActiveShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrPreviousShot)) { _ in
                previousShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrNextShot)) { _ in
                nextShot()
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrDeselectShot)) { _ in
                deselectShot()
            }
    }
}

/// Playhead / shuttle notifications — kept separate for faster type-checking.
private struct PlaybackTransportNotificationsModifier: ViewModifier {
    var project: SequenceProject
    var playback: PlaybackController

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sisrGoToStart)) { _ in
                playback.goToStart(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrGoToIn)) { _ in
                playback.goToIn(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrGoToOut)) { _ in
                playback.goToOut(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrGoToEnd)) { _ in
                playback.goToEnd(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrTogglePlay)) { _ in
                playback.toggle(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrTogglePlayInOut)) { _ in
                playback.toggleInOut(project: project)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrShuttleReverse)) { _ in
                playback.shuttle(project: project, direction: -1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrShuttleStop)) { _ in
                playback.shuttle(project: project, direction: 0)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrShuttleForward)) { _ in
                playback.shuttle(project: project, direction: 1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrStepBack)) { _ in
                playback.step(project: project, delta: -1)
            }
            .onReceive(NotificationCenter.default.publisher(for: .sisrStepForward)) { _ in
                playback.step(project: project, delta: 1)
            }
    }
}
