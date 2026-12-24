import CoreGraphics
import Foundation
import Testing
@testable import SISRKit

@Suite("Shots and projects")
struct ShotProjectTests {
    @Test func saveRecallPreservesDestination() throws {
        let dir = try TestSupport.makeTempDir(prefix: "sisr-shot")
        defer { try? FileManager.default.removeItem(at: dir) }
        let spec = try TestSupport.writeSolidSequence(
            directory: dir,
            frameCount: 6,
            width: 32,
            height: 18,
            red: 0.2,
            green: 0.3,
            blue: 0.4
        )

        let project = SequenceProject()
        project.sequence = spec
        project.sourceSize = CGSize(width: 32, height: 18)
        project.render.outputDirectoryPath = "/tmp/out"
        project.render.outputBaseName = "clip"
        project.render.preset = .p720
        project.render.fps = 24
        project.render.speed = .x2
        project.render.codec = .h264
        project.crop.straightenDegrees = 3
        project.adjustments.color.exposure = 0.4
        project.timeline = TimelineRange(inIndex: 1, outIndex: 4)
        project.playheadIndex = 2

        let shot = try #require(project.saveNewShot(name: "Wide Dawn", analysis: nil))
        #expect(project.activeShotID == shot.id)
        #expect(project.activeShotName == "Wide Dawn")

        project.crop.straightenDegrees = 0
        project.adjustments.color.exposure = 0
        project.render.preset = .p1080
        project.render.fps = 30
        project.render.speed = .x1
        project.render.codec = .prores
        project.render.videoEncode.averageBitRateMbps = 20
        project.render.outputDirectoryPath = "/tmp/other"
        project.render.outputBaseName = "other"

        let recalled = project.recallShot(id: shot.id)
        #expect(recalled == nil)
        #expect(project.crop.straightenDegrees == 3)
        #expect(project.adjustments.color.exposure == 0.4)
        #expect(project.render.preset == .p720)
        #expect(project.render.fps == 24)
        #expect(project.render.speed == .x2)
        #expect(project.timeline.inIndex == 1)
        #expect(project.timeline.outIndex == 4)
        #expect(project.playheadIndex == 2)
        #expect(project.render.outputDirectoryPath == "/tmp/other")
        #expect(project.render.outputBaseName == "other")
        #expect(project.render.codec == .prores)
        #expect(project.render.videoEncode.averageBitRateMbps == 20)
    }

    @Test func dirtyDetectionIgnoresPlayhead() throws {
        let project = SequenceProject()
        project.sequence = ImageSequenceSpec(
            directory: URL(fileURLWithPath: "/tmp/seq"),
            prefix: "clip_",
            numberWidth: 4,
            ext: ".png",
            startNumber: 1,
            frames: (1...8).map {
                ImageSequenceFrame(
                    url: URL(fileURLWithPath: "/tmp/seq/clip_\(String(format: "%04d", $0)).png"),
                    frameNumber: $0
                )
            }
        )
        _ = project.saveNewShot(name: "Shot 1", analysis: nil)
        #expect(!project.isActiveShotModified(currentAnalysis: nil))

        project.playheadIndex = 5
        #expect(!project.isActiveShotModified(currentAnalysis: nil))

        project.adjustments.color.contrast = 0.2
        #expect(project.isActiveShotModified(currentAnalysis: nil))

        project.adjustments.color.contrast = 0
        #expect(!project.isActiveShotModified(currentAnalysis: nil))
        project.render.codec = .hevc
        project.render.videoEncode.averageBitRateMbps = 12
        #expect(!project.isActiveShotModified(currentAnalysis: nil))
        project.render.fps = 24
        #expect(project.isActiveShotModified(currentAnalysis: nil))
        project.render.fps = 30
        project.render.speed = .x2
        #expect(project.isActiveShotModified(currentAnalysis: nil))
    }

    @Test func saveAsNewKeepsOriginalShotUnchanged() throws {
        let project = SequenceProject()
        project.adjustments.color.exposure = 0.4
        project.render.preset = .p720
        let original = try #require(project.saveNewShot(name: "Wide Dawn", analysis: nil))

        project.adjustments.color.exposure = -0.2
        project.render.preset = .p1080
        #expect(project.isActiveShotModified(currentAnalysis: nil))
        #expect(project.nextSaveAsNewShotName() == "Wide Dawn copy")

        let branched = try #require(project.saveNewShot(
            name: project.nextSaveAsNewShotName(),
            analysis: nil
        ))
        #expect(branched.name == "Wide Dawn copy")
        #expect(project.activeShotID == branched.id)
        #expect(project.shots.count == 2)
        #expect(project.shots[0].id == original.id)
        #expect(project.shots[0].settings.adjustments.color.exposure == 0.4)
        #expect(project.shots[0].settings.output.preset == .p720)
        #expect(project.shots[1].settings.adjustments.color.exposure == -0.2)
        #expect(project.shots[1].settings.output.preset == .p1080)
        #expect(!project.isActiveShotModified(currentAnalysis: nil))
    }

    @Test func shotCRUDAndOrdering() {
        let project = SequenceProject()
        let a = project.saveNewShot(name: "A", analysis: nil)!
        let b = project.saveNewShot(name: "B", analysis: nil)!
        #expect(project.shots.map(\.name) == ["A", "B"])

        project.renameShot(id: a.id, to: "Alpha")
        #expect(project.shots[0].name == "Alpha")

        let copy = project.duplicateShot(id: a.id)
        #expect(copy?.name == "Alpha copy")
        #expect(project.shots.map(\.name) == ["Alpha", "Alpha copy", "B"])

        project.moveShot(id: b.id, by: -1)
        #expect(project.shots.map(\.name) == ["Alpha", "B", "Alpha copy"])

        project.deleteShot(id: b.id)
        #expect(project.shots.map(\.name) == ["Alpha", "Alpha copy"])
        #expect(project.activeShotID != b.id)

        project.deselectShot()
        #expect(project.activeShotID == nil)
        #expect(project.activeShotName == nil)
    }

    @Test func analysisCodecRoundTripAndRebase() throws {
        let region = DeflickerRegionStats(
            quantiles: (0..<DeflickerFrameStats.quantileCount).map { Float($0) * 0.1 },
            chromaRG: 0.12,
            chromaBG: -0.04
        )
        let frame = DeflickerFrameStats(
            regions: DeflickerMetering.allCases.map { _ in region },
            grid: Array(repeating: 1.25, count: DeflickerFrameStats.gridColumns * DeflickerFrameStats.gridRows),
            cameraExposure: 3.5
        )
        let key = DeflickerAnalysisKey(
            directoryPath: "/old/path",
            frameCount: 2,
            crop: .fullFrame,
            color: .identity,
            detail: .identity,
            outputSize: PixelSize(width: 1920, height: 1080)
        )
        let analysis = DeflickerAnalysis(key: key, startIndex: 0, stats: [frame, frame])
        let blob = try DeflickerAnalysisCodec.encode(analysis)
        let decoded = try DeflickerAnalysisCodec.decode(blob)
        #expect(decoded == analysis)
        #expect(blob.count < 4_096)

        let rebased = decoded.rebased(toDirectoryPath: "/new/path")
        #expect(rebased.key.directoryPath == "/new/path")
        #expect(rebased.stats == analysis.stats)
    }

    @Test func projectDocumentRoundTrip() throws {
        var workspace = SequenceProjectState(
            crop: .fullFrame,
            adjustments: .identity,
            render: RenderSettings(preset: .p1080, outputBaseName: "clip"),
            sourcePath: "/seq"
        )
        let shot = Shot(name: "Hero", settings: ShotSettings(playheadIndex: 3))
        workspace.shots = [shot]
        workspace.activeShotID = shot.id
        workspace.projectName = "Sunset"

        let document = SISRProjectDocument(
            projectName: "Sunset",
            sourcePath: "/seq",
            workspace: workspace,
            shots: [shot],
            activeShotID: shot.id
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SISRProjectDocument.self, from: data)
        #expect(decoded.projectName == "Sunset")
        #expect(decoded.shots.count == 1)
        #expect(decoded.shots[0].name == "Hero")
        #expect(decoded.activeShotID == shot.id)
        #expect(decoded.workspace.sourcePath == "/seq")
    }

    @Test func legacySequenceProjectStateDecodesWithoutShots() throws {
        let legacy = """
        {
          "crop": {
            "normalizedRect": [[0, 0], [1, 1]],
            "straightenDegrees": 0,
            "rotationQuarterTurns": 0,
            "flipHorizontal": false,
            "flipVertical": false,
            "aspectLock": "matchSource"
          },
          "adjustments": {
            "color": {
              "exposure": 0, "contrast": 0, "highlights": 0, "shadows": 0,
              "saturation": 0, "vibrance": 0, "temperature": 0, "tint": 0
            },
            "detail": { "sharpen": 0, "noiseReduction": 0, "vignette": 0 },
            "deflicker": { "enabled": false, "windowSize": 15, "strength": 0.75 }
          },
          "render": {
            "preset": "p1080",
            "customSize": {"width": 1920, "height": 1080},
            "landscape": true,
            "codec": "h264",
            "fps": 30,
            "overlay": "none",
            "outputBaseName": "render",
            "videoEncode": {}
          },
          "timeline": { "inIndex": 0, "outIndex": 0 },
          "playheadIndex": 0,
          "sourcePath": "/legacy/seq"
        }
        """
        let state = try JSONDecoder().decode(SequenceProjectState.self, from: Data(legacy.utf8))
        #expect(state.schemaVersion == 1)
        #expect(state.shots.isEmpty)
        #expect(state.activeShotID == nil)
        #expect(state.sourcePath == "/legacy/seq")
        #expect(state.render.showShotNameOverlay == false)
    }

    @Test func suggestedShotNamesSkipTaken() {
        #expect(ShotNaming.nextDefaultName(existing: []) == "Shot 1")
        #expect(ShotNaming.nextDefaultName(existing: ["Shot 1", "Wide"]) == "Shot 2")
        #expect(ShotNaming.isDuplicate("Wide", existing: ["wide"]))
    }

    @Test func legacyShotOutputIgnoresCodecAndBitrate() throws {
        let json = """
        {
          "preset": "p720",
          "customSize": {"width": 1280, "height": 720},
          "landscape": true,
          "codec": "prores",
          "fps": 24,
          "speed": 2,
          "overlay": "date",
          "videoEncode": { "averageBitRateMbps": 18 }
        }
        """
        let output = try JSONDecoder().decode(ShotRenderSettings.self, from: Data(json.utf8))
        #expect(output.preset == .p720)
        #expect(output.fps == 24)
        #expect(output.speed == .x2)
        #expect(output.overlay == .date)
    }
}
