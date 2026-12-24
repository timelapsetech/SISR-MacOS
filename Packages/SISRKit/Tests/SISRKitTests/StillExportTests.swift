import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import SISRKit

@Suite("StillExport")
struct StillExportTests {
    private let frameWidth = 320
    private let frameHeight = 180

    @Test func stillMatchesPipelinePixelsAndOutputSize() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-still-match")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("seq", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)

        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 3,
            width: frameWidth,
            height: frameHeight,
            red: 0.2,
            green: 0.55,
            blue: 0.8
        )
        let outputSize = PixelSize(width: 160, height: 90)
        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: frameWidth, height: frameHeight),
            outputSize: outputSize,
            codec: .h264,
            outputDirectory: root,
            overlay: .frame
        )
        snapshot.adjustments.color.exposure = 0.25

        let still = try await Renderer().renderStill(project: snapshot, sequenceIndex: 1)
        #expect(still.width == outputSize.width)
        #expect(still.height == outputSize.height)

        let expected = try #require(FramePipeline().renderCGImage(from: TestSupport.pipelineInput(
            imageURL: spec.frames[1].url,
            outputSize: outputSize,
            adjustments: snapshot.adjustments,
            overlay: .frame,
            overlayText: snapshot.overlayText(at: 1)
        )))
        let a = try TestSupport.sampleCenter(still)
        let b = try TestSupport.sampleCenter(expected)
        #expect(a == b)
        #expect(snapshot.overlayText(at: 1) == "FRAME 0002")
    }

    @Test func exportStillWritesReadablePNGAndJPEG() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-still-write")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("seq", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)

        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: frameWidth,
            height: frameHeight,
            red: 0.4,
            green: 0.4,
            blue: 0.4
        )
        let outputSize = PixelSize(width: frameWidth, height: frameHeight)
        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: frameWidth, height: frameHeight),
            outputSize: outputSize,
            codec: .h264,
            outputDirectory: root
        )

        let pngURL = root.appendingPathComponent("frame.png")
        let writtenPNG = try await Renderer().exportStill(
            project: snapshot,
            sequenceIndex: 0,
            to: pngURL,
            format: .png
        )
        let png = try loadImage(writtenPNG)
        #expect(png.width == outputSize.width)
        #expect(png.height == outputSize.height)

        let jpegURL = root.appendingPathComponent("frame.jpg")
        let writtenJPEG = try await Renderer().exportStill(
            project: snapshot,
            sequenceIndex: 0,
            to: jpegURL,
            format: .jpeg
        )
        let jpeg = try loadImage(writtenJPEG)
        #expect(jpeg.width == outputSize.width)
        #expect(jpeg.height == outputSize.height)

        let heicURL = root.appendingPathComponent("frame.heic")
        let writtenHEIC = try await Renderer().exportStill(
            project: snapshot,
            sequenceIndex: 0,
            to: heicURL,
            format: .heic,
            quality: 0.7
        )
        let heic = try loadImage(writtenHEIC)
        #expect(heic.width == outputSize.width)
        #expect(heic.height == outputSize.height)
    }

    @Test func cropStillSelectsRequestedRegion() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-still-crop")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("seq", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)

        let width = 200
        let height = 100
        let split = try TestSupport.makeSplitHorizontalImage(
            width: width,
            height: height,
            left: (1, 0, 0),
            right: (0, 0, 1)
        )
        let spec = try TestSupport.writeNumberedSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: width,
            height: height
        ) { _, ctx, size in
            ctx.draw(split, in: CGRect(origin: .zero, size: size))
        }
        let outputSize = PixelSize(width: 80, height: 80)
        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: width, height: height),
            outputSize: outputSize,
            codec: .h264,
            outputDirectory: root,
            crop: CropState(normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 1))
        )

        let still = try await Renderer().renderStill(project: snapshot, sequenceIndex: 0)
        let sample = try TestSupport.sampleCenter(still)
        #expect(sample.r > 200)
        #expect(sample.b < 40)
    }

    @Test func invalidIndexThrows() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-still-bad")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("seq", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: 64,
            height: 36,
            red: 0.5,
            green: 0.5,
            blue: 0.5
        )
        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 64, height: 36),
            outputSize: PixelSize(width: 64, height: 36),
            codec: .h264,
            outputDirectory: root
        )
        await #expect(throws: RenderError.frameFailed(9)) {
            _ = try await Renderer().renderStill(project: snapshot, sequenceIndex: 9)
        }
    }

    @Test func deflickerStillCompletes() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-still-deflicker")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("seq", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)

        let luminances: [CGFloat] = [0.25, 0.55, 0.35]
        let spec = try TestSupport.writeNumberedSequence(
            directory: sequenceDir,
            frameCount: luminances.count,
            width: frameWidth,
            height: frameHeight
        ) { index, ctx, size in
            let y = luminances[index]
            ctx.setFillColor(red: y, green: y, blue: y, alpha: 1)
            ctx.fill(CGRect(origin: .zero, size: size))
        }
        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: frameWidth, height: frameHeight),
            outputSize: PixelSize(width: frameWidth, height: frameHeight),
            codec: .h264,
            outputDirectory: root,
            adjustments: Adjustments(
                deflicker: DeflickerSettings(enabled: true, windowSize: 3, strength: 0.8)
            )
        )

        let still = try await Renderer().renderStill(project: snapshot, sequenceIndex: 1)
        #expect(still.width == frameWidth)
        #expect(still.height == frameHeight)
    }

    private func loadImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw TestSupport.SampleError.missingImage
        }
        return image
    }
}
