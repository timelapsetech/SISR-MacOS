import SwiftUI

struct AppCommands: Commands {
    var recent: RecentDocumentsStore

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Sequence…") {
                NotificationCenter.default.post(name: .sisrOpenSequence, object: nil)
            }
            .keyboardShortcut("o", modifiers: .command)

            Button("Open Project…") {
                NotificationCenter.default.post(name: .sisrOpenProject, object: nil)
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Menu("Open Recent") {
                if recent.recent.isEmpty {
                    Button("No Recent Items") {}
                        .disabled(true)
                } else {
                    ForEach(recent.recent) { item in
                        Button(item.displayName) {
                            openRecent(item)
                        }
                    }
                    Divider()
                    Button("Clear Menu") {
                        recent.clear()
                    }
                }
            }

            Button("Close Sequence") {
                NotificationCenter.default.post(name: .sisrCloseSequence, object: nil)
            }
            .keyboardShortcut("w", modifiers: [.command, .shift])

            Divider()

            Button("Save Project") {
                NotificationCenter.default.post(name: .sisrSaveProject, object: nil)
            }
            .keyboardShortcut("s", modifiers: .command)

            Button("Save Project As…") {
                NotificationCenter.default.post(name: .sisrSaveProjectAs, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }

        CommandMenu("Shot") {
            Button("Save New Shot…") {
                NotificationCenter.default.post(name: .sisrSaveNewShot, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("Update Active Shot") {
                NotificationCenter.default.post(name: .sisrUpdateActiveShot, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .control])

            Button("Save as New Shot…") {
                NotificationCenter.default.post(name: .sisrSaveShotAsNew, object: nil)
            }
            .keyboardShortcut("s", modifiers: [.command, .option, .shift])

            Button("Revert to Saved Shot") {
                NotificationCenter.default.post(name: .sisrRevertActiveShot, object: nil)
            }

            Button("Duplicate Shot") {
                NotificationCenter.default.post(name: .sisrDuplicateActiveShot, object: nil)
            }
            .keyboardShortcut("d", modifiers: .command)

            Divider()

            Button("Previous Shot") {
                NotificationCenter.default.post(name: .sisrPreviousShot, object: nil)
            }
            .keyboardShortcut("[", modifiers: .command)

            Button("Next Shot") {
                NotificationCenter.default.post(name: .sisrNextShot, object: nil)
            }
            .keyboardShortcut("]", modifiers: .command)

            Divider()

            Button("Deselect Shot (Free Edit)") {
                NotificationCenter.default.post(name: .sisrDeselectShot, object: nil)
            }
        }

        CommandMenu("Playback") {
            Button("Play/Pause") {
                NotificationCenter.default.post(name: .sisrTogglePlay, object: nil)
            }
            .keyboardShortcut(.space, modifiers: [])

            Button("Play In to Out") {
                NotificationCenter.default.post(name: .sisrTogglePlayInOut, object: nil)
            }
            .keyboardShortcut(.space, modifiers: .shift)

            Button("Set In Point") {
                NotificationCenter.default.post(name: .sisrSetIn, object: nil)
            }
            .keyboardShortcut("i", modifiers: [])

            Button("Set Out Point") {
                NotificationCenter.default.post(name: .sisrSetOut, object: nil)
            }
            .keyboardShortcut("o", modifiers: [])

            Button("Clear In/Out") {
                NotificationCenter.default.post(name: .sisrClearInOut, object: nil)
            }
            .keyboardShortcut("x", modifiers: .option)

            Divider()

            Button("Go to Start") {
                NotificationCenter.default.post(name: .sisrGoToStart, object: nil)
            }
            .keyboardShortcut(.home, modifiers: [])

            Button("Go to In Point") {
                NotificationCenter.default.post(name: .sisrGoToIn, object: nil)
            }
            .keyboardShortcut("i", modifiers: .shift)

            Button("Go to Out Point") {
                NotificationCenter.default.post(name: .sisrGoToOut, object: nil)
            }
            .keyboardShortcut("o", modifiers: .shift)

            Button("Go to End") {
                NotificationCenter.default.post(name: .sisrGoToEnd, object: nil)
            }
            .keyboardShortcut(.end, modifiers: [])

            Divider()

            Button("Shuttle Reverse") {
                NotificationCenter.default.post(name: .sisrShuttleReverse, object: nil)
            }
            .keyboardShortcut("j", modifiers: [])

            Button("Stop") {
                NotificationCenter.default.post(name: .sisrShuttleStop, object: nil)
            }
            .keyboardShortcut("k", modifiers: [])

            Button("Shuttle Forward") {
                NotificationCenter.default.post(name: .sisrShuttleForward, object: nil)
            }
            .keyboardShortcut("l", modifiers: [])

            Divider()

            Button("Step Backward") {
                NotificationCenter.default.post(name: .sisrStepBack, object: nil)
            }
            .keyboardShortcut(.leftArrow, modifiers: [])

            Button("Step Forward") {
                NotificationCenter.default.post(name: .sisrStepForward, object: nil)
            }
            .keyboardShortcut(.rightArrow, modifiers: [])
        }

        CommandMenu("Render") {
            Button("Render") {
                NotificationCenter.default.post(name: .sisrRender, object: nil)
            }
            .keyboardShortcut("r", modifiers: .command)

            Button("Export Frame…") {
                NotificationCenter.default.post(name: .sisrExportFrame, object: nil)
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
        }

        CommandGroup(replacing: .help) {
            Button("SISR Mac Guide") {
                SiteLinks.open(SiteLinks.macGuide)
            }
            Button("Support") {
                SiteLinks.open(SiteLinks.support)
            }
            Button("Privacy Policy") {
                SiteLinks.open(SiteLinks.privacy)
            }
            Divider()
            Button("SISR Website") {
                SiteLinks.open(SiteLinks.home)
            }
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

extension Notification.Name {
    static let sisrOpenSequence = Notification.Name("sisr.openSequence")
    /// Posted with a `URL` object to load a sequence folder (CLI / Finder / dock).
    static let sisrOpenDirectoryURL = Notification.Name("sisr.openDirectoryURL")
    static let sisrOpenProject = Notification.Name("sisr.openProject")
    static let sisrOpenProjectURL = Notification.Name("sisr.openProjectURL")
    static let sisrCloseSequence = Notification.Name("sisr.closeSequence")
    static let sisrSaveProject = Notification.Name("sisr.saveProject")
    static let sisrSaveProjectAs = Notification.Name("sisr.saveProjectAs")
    static let sisrSaveNewShot = Notification.Name("sisr.saveNewShot")
    static let sisrSaveShotAsNew = Notification.Name("sisr.saveShotAsNew")
    static let sisrUpdateActiveShot = Notification.Name("sisr.updateActiveShot")
    static let sisrRevertActiveShot = Notification.Name("sisr.revertActiveShot")
    static let sisrDuplicateActiveShot = Notification.Name("sisr.duplicateActiveShot")
    static let sisrPreviousShot = Notification.Name("sisr.previousShot")
    static let sisrNextShot = Notification.Name("sisr.nextShot")
    static let sisrDeselectShot = Notification.Name("sisr.deselectShot")
    static let sisrTogglePlay = Notification.Name("sisr.togglePlay")
    static let sisrTogglePlayInOut = Notification.Name("sisr.togglePlayInOut")
    static let sisrSetIn = Notification.Name("sisr.setIn")
    static let sisrSetOut = Notification.Name("sisr.setOut")
    static let sisrClearInOut = Notification.Name("sisr.clearInOut")
    static let sisrGoToStart = Notification.Name("sisr.goToStart")
    static let sisrGoToIn = Notification.Name("sisr.goToIn")
    static let sisrGoToOut = Notification.Name("sisr.goToOut")
    static let sisrGoToEnd = Notification.Name("sisr.goToEnd")
    static let sisrShuttleReverse = Notification.Name("sisr.shuttleReverse")
    static let sisrShuttleStop = Notification.Name("sisr.shuttleStop")
    static let sisrShuttleForward = Notification.Name("sisr.shuttleForward")
    static let sisrStepBack = Notification.Name("sisr.stepBack")
    static let sisrStepForward = Notification.Name("sisr.stepForward")
    static let sisrRender = Notification.Name("sisr.render")
    static let sisrExportFrame = Notification.Name("sisr.exportFrame")
    static let sisrToggleOriginal = Notification.Name("sisr.toggleOriginal")
}
