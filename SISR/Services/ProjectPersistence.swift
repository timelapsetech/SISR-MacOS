import Foundation
import SISRKit

enum ProjectPersistence {
    private static let ioQueue = DispatchQueue(label: "sisr.project-persistence", qos: .utility)

    private static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("SISR/Projects", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func digest(forSourcePath path: String) -> String {
        String(
            path.data(using: .utf8)!.base64EncodedString()
                .replacingOccurrences(of: "/", with: "_")
                .prefix(64)
        )
    }

    private static func fileURL(forSourcePath path: String) -> URL {
        root.appendingPathComponent("\(digest(forSourcePath: path)).json")
    }

    private static func analysesDirectory(forSourcePath path: String) -> URL {
        root.appendingPathComponent("\(digest(forSourcePath: path)).analyses", isDirectory: true)
    }

    static func save(_ state: SequenceProjectState) {
        guard let path = state.sourcePath else { return }
        let url = fileURL(forSourcePath: path)
        ioQueue.async {
            if let data = try? JSONEncoder().encode(state) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    static func load(forSourcePath path: String) -> SequenceProjectState? {
        let url = fileURL(forSourcePath: path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(SequenceProjectState.self, from: data)
    }

    static func savedShotCount(forSourcePath path: String) -> Int {
        load(forSourcePath: path)?.shots.count ?? 0
    }

    // MARK: - Analysis sidecars

    static func saveWorkspaceAnalysis(_ analysis: DeflickerAnalysis?, forSourcePath path: String) {
        let dir = analysesDirectory(forSourcePath: path)
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("workspace.bin")
            if let analysis, let blob = try? DeflickerAnalysisCodec.encode(analysis) {
                try? blob.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func loadWorkspaceAnalysis(forSourcePath path: String) -> DeflickerAnalysis? {
        let url = analysesDirectory(forSourcePath: path).appendingPathComponent("workspace.bin")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? DeflickerAnalysisCodec.decode(data)
    }

    static func saveShotAnalysis(_ analysis: DeflickerAnalysis?, shotID: UUID, forSourcePath path: String) {
        let dir = analysesDirectory(forSourcePath: path)
        ioQueue.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("\(shotID.uuidString).bin")
            if let analysis, let blob = try? DeflickerAnalysisCodec.encode(analysis) {
                try? blob.write(to: url, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func loadShotAnalyses(forSourcePath path: String, shotIDs: [UUID]) -> [UUID: DeflickerAnalysis] {
        let dir = analysesDirectory(forSourcePath: path)
        var result: [UUID: DeflickerAnalysis] = [:]
        for id in shotIDs {
            let url = dir.appendingPathComponent("\(id.uuidString).bin")
            guard let data = try? Data(contentsOf: url),
                  let analysis = try? DeflickerAnalysisCodec.decode(data)
            else { continue }
            result[id] = analysis.rebased(toDirectoryPath: path)
        }
        return result
    }

    static func pruneShotAnalyses(keeping ids: Set<UUID>, forSourcePath path: String) {
        let dir = analysesDirectory(forSourcePath: path)
        ioQueue.async {
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: nil
            ) else { return }
            let keep = Set(ids.map(\.uuidString))
            for file in files where file.pathExtension == "bin" {
                let stem = file.deletingPathExtension().lastPathComponent
                if stem == "workspace" { continue }
                if !keep.contains(stem) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }

    // MARK: - Portable .sisrproj

    static func saveProjectDocument(_ document: SISRProjectDocument, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document)
        try data.write(to: url, options: .atomic)
    }

    static func loadProjectDocument(from url: URL) throws -> SISRProjectDocument {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let document = try? decoder.decode(SISRProjectDocument.self, from: data) {
            return document
        }
        return try JSONDecoder().decode(SISRProjectDocument.self, from: data)
    }
}
