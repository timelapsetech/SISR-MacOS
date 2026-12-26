import Foundation

enum OutputFile {
    /// Ensure the destination path is clear for AVAssetWriter / ImageIO.
    /// Prefer delete; if that fails (sandbox / lock), fall back to a unique sibling name.
    static func prepareWritableURL(_ url: URL) throws -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            return url
        }

        do {
            try fm.removeItem(at: url)
            return url
        } catch {
            // Existing file may be locked (Finder preview) or outside our scope.
            // Fall back to a non-colliding name in the same folder.
            let unique = uniqueSibling(of: url)
            if fm.fileExists(atPath: unique.path) {
                throw RenderError.writerFailed(
                    """
                    “\(url.lastPathComponent)” couldn’t be replaced \
                    (\(error.localizedDescription)). Close anything using that file, \
                    or use Browse… to pick an output folder SISR can write to.
                    """
                )
            }
            return unique
        }
    }

    /// Ensure an empty, writable output directory exists for an image sequence render.
    /// Reuses `url` if it does not exist or is already an empty directory; otherwise creates a
    /// non-colliding sibling folder (`<name>_2`, `<name>_3`, …) so existing files are never mixed or deleted.
    static func prepareWritableDirectory(_ url: URL) throws -> (url: URL, created: Bool) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: url.path) {
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            return (url, true)
        }
        if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
            let contents = (try? fm.contentsOfDirectory(atPath: url.path)) ?? ["nonempty"]
            if contents.isEmpty {
                return (url, false)
            }
        }

        let parent = url.deletingLastPathComponent()
        let base = url.lastPathComponent
        for n in 2...999 {
            let candidate = parent.appendingPathComponent("\(base)_\(n)", isDirectory: true)
            if !fm.fileExists(atPath: candidate.path) {
                try fm.createDirectory(at: candidate, withIntermediateDirectories: true)
                return (candidate, true)
            }
        }

        let unique = uniqueSibling(of: url)
        if fm.fileExists(atPath: unique.path) {
            throw RenderError.writerFailed(
                """
                Couldn’t create a new folder for “\(url.lastPathComponent)”. \
                Choose a different name or output folder.
                """
            )
        }
        try fm.createDirectory(at: unique, withIntermediateDirectories: true)
        return (unique, true)
    }

    private static func uniqueSibling(of url: URL) -> URL {
        let dir = url.deletingLastPathComponent()
        let ext = url.pathExtension
        let base = url.deletingPathExtension().lastPathComponent
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "")
        let name = ext.isEmpty ? "\(base)_\(stamp)" : "\(base)_\(stamp).\(ext)"
        return dir.appendingPathComponent(name)
    }
}
