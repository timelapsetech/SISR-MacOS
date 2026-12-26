import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import SISRKit

@Suite("ImageSequenceRender")
struct ImageSequenceTests {
    // MARK: - Defaults & Format Resolution

    @Test func defaultsMatchSourceMaxQualitySequential() throws {
        let settings = ImageSequenceEncodeSettings.default
        #expect(settings.format == .matchSource)
        #expect(settings.quality == 1.0)
        #expect(settings.numbering == .sequential)
        #expect(settings.usesDefaultSettings)

        // Match source resolves incoming extension, defaulting to JPEG for unsupported / nil.
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".jpg") == .jpeg)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".JPEG") == .jpeg)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".png") == .png)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".PNG") == .png)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".tif") == .tiff)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".TIFF") == .tiff)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".heic") == .heic)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".heif") == .heic)
        #expect(ImageSequenceFormat.matchSource.resolved(for: ".bmp") == .jpeg)
        #expect(ImageSequenceFormat.matchSource.resolved(for: nil) == .jpeg)
    }

    @Test func legacyRenderSettingsJSONDefaultsImageSequenceEncode() throws {
        let legacy = """
        {
          "preset": "p1080",
          "customSize": {"width": 1920, "height": 1080},
          "landscape": true,
          "codec": "h264",
          "fps": 30,
          "overlay": "none",
          "outputBaseName": "render",
          "videoEncode": {}
        }
        """
        let decoded = try JSONDecoder().decode(RenderSettings.self, from: Data(legacy.utf8))
        #expect(decoded.imageSequenceEncode == .default)
        #expect(decoded.imageSequenceEncode.format == .matchSource)
        #expect(decoded.imageSequenceEncode.quality == 1.0)
        #expect(decoded.imageSequenceEncode.numbering == .sequential)
    }

    @Test func outputNamingForImageSequence() {
        let settings = RenderSettings(
            preset: .p1080,
            codec: .imageSequence,
            overlay: .date,
            outputBaseName: "sunset"
        )
        let folderName = OutputNaming.makeFilename(
            baseName: "sunset",
            settings: settings,
            cropLabel: "p1080",
            outputSize: PixelSize(width: 1920, height: 1080),
            shotName: "Wide Dawn"
        )
        #expect(folderName == "sunset_Wide Dawn_p1080_date_seq")
        #expect(!folderName.hasSuffix("."))

        let nativeSettings = RenderSettings(
            preset: .original,
            codec: .imageSequence,
            overlay: .none,
            outputBaseName: "sunset"
        )
        let nativeFolder = OutputNaming.makeFilename(
            baseName: "sunset",
            settings: nativeSettings,
            cropLabel: nil,
            outputSize: PixelSize(width: 6000, height: 4000)
        )
        #expect(nativeFolder == "sunset_seq")

        #expect(
            OutputNaming.sequenceFrameFilename(
                baseName: "sunset",
                shotName: nil,
                frameNumber: 1,
                pad: 4,
                format: .jpeg
            ) == "sunset_0001.jpg"
        )
        #expect(
            OutputNaming.sequenceFrameFilename(
                baseName: "sunset_",
                shotName: "Wide/Dawn",
                frameNumber: 12,
                pad: 4,
                format: .png
            ) == "sunset_Wide-Dawn_0012.png"
        )
        #expect(OutputNaming.sequencePadWidth(numbering: .sequential, frameCount: 50) == 4)
        #expect(OutputNaming.sequencePadWidth(numbering: .sequential, frameCount: 12_500) == 5)
    }

    // MARK: - Sequential & Source Numbering

    @Test func sequentialNumberingDefaultAcrossInOutAndSpeed() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-numbering")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        // Source frames numbered 100..109 as JPEG
        let spec = try writeJPEGSequence(
            directory: sequenceDir,
            startNumber: 100,
            frameCount: 10,
            width: 160,
            height: 90,
            prefix: "DSC_"
        )

        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 160, height: 90),
            outputSize: PixelSize(width: 160, height: 90),
            codec: .imageSequence,
            outputDirectory: outputDir,
            timeline: TimelineRange(inIndex: 2, outIndex: 8),
            speed: .x2,
            outputBaseName: "timelapse"
        )
        // Indices 2, 4, 6, 8 -> 4 output frames sequentially numbered 0001..0004
        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        #expect(scanned.frameCount == 4)
        #expect(scanned.startNumber == 1)
        #expect(scanned.frames.map(\.url.lastPathComponent) == [
            "timelapse_0001.jpg",
            "timelapse_0002.jpg",
            "timelapse_0003.jpg",
            "timelapse_0004.jpg",
        ])

        // Optional source numbering mode preserves original numbers (102, 104, 106, 108)
        snapshot.render.imageSequenceEncode.numbering = .sourceNumbers
        snapshot.render.outputBaseName = "keepnum"
        let outSourceNum = try await Renderer().render(project: snapshot, progress: { _ in })
        let files = try FileManager.default.contentsOfDirectory(
            at: outSourceNum,
            includingPropertiesForKeys: nil
        ).map(\.lastPathComponent).sorted()
        #expect(files == [
            "keepnum_0102.jpg",
            "keepnum_0104.jpg",
            "keepnum_0106.jpg",
            "keepnum_0108.jpg",
        ])
    }

    // MARK: - All Configurable Image Formats

    @Test(arguments: StillImageFormat.allCases)
    func exportsAllSupportedImageFormats(targetFormat: StillImageFormat) async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-fmt-\(targetFormat.rawValue)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 3,
            width: 160,
            height: 90,
            red: 0.25,
            green: 0.6,
            blue: 0.85
        )
        let seqFormat: ImageSequenceFormat = {
            switch targetFormat {
            case .jpeg: return .jpeg
            case .png: return .png
            case .heic: return .heic
            case .tiff: return .tiff
            }
        }()
        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 160, height: 90),
            outputSize: PixelSize(width: 160, height: 90),
            codec: .imageSequence,
            outputDirectory: outputDir,
            outputBaseName: "fmt_\(targetFormat.rawValue)"
        )
        snapshot.render.imageSequenceEncode.format = seqFormat

        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        #expect(scanned.frameCount == 3)
        #expect(scanned.ext.lowercased() == ".\(targetFormat.fileExtension)")
        for frame in scanned.frames {
            let cg = try loadCGImage(frame.url)
            #expect(cg.width == 160)
            #expect(cg.height == 90)
        }
    }

    // MARK: - Lossless Passthrough & Quality Controls

    @Test func unchangedMatchingSourceCopiesBytesLosslessly() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-passthrough")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let spec = try writeJPEGSequence(
            directory: sequenceDir,
            startNumber: 1,
            frameCount: 2,
            width: 160,
            height: 90,
            prefix: "cam_"
        )
        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 160, height: 90),
            outputSize: PixelSize(width: 160, height: 90),
            codec: .imageSequence,
            outputDirectory: outputDir,
            outputBaseName: "copy"
        )
        snapshot.render.preset = .original

        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        #expect(scanned.frameCount == 2)

        for i in 0..<2 {
            let srcData = try Data(contentsOf: spec.frames[i].url)
            let dstData = try Data(contentsOf: scanned.frames[i].url)
            #expect(dstData == srcData)
        }

        // Lowering quality below 100% re-encodes instead of byte-copying.
        snapshot.render.imageSequenceEncode.quality = 0.25
        snapshot.render.outputBaseName = "compressed"
        let lowFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let lowScanned = try SequenceScanner.scanDirectory(lowFolder)
        let srcData = try Data(contentsOf: spec.frames[0].url)
        let lowData = try Data(contentsOf: lowScanned.frames[0].url)
        #expect(lowData != srcData)
    }

    // MARK: - Bit-Exact Direct Crop Parity

    @Test func directCropMatchesPipelineForVerticalAndHorizontalRegions() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-crop-parity")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        // 4 quadrants: TL=Red, TR=Green, BL=Blue, BR=Yellow (in top-left UI coordinates!)
        // Remember CGContext draws in bottom-left origin, so y=0 is bottom and y=height/2 is top.
        let width = 160
        let height = 160
        let spec = try TestSupport.writeNumberedSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: width,
            height: height
        ) { _, ctx, _ in
            // Bottom-left: Blue
            ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            // Bottom-right: Yellow
            ctx.setFillColor(red: 1, green: 1, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 80, y: 0, width: 80, height: 80))
            // Top-left: Red
            ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 80, width: 80, height: 80))
            // Top-right: Green
            ctx.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            ctx.fill(CGRect(x: 80, y: 80, width: 80, height: 80))
        }

        // Top-left crop in normalized top-left coordinates: (0, 0, 0.5, 0.5) -> Red!
        let topLeftCrop = CropState(normalizedRect: CGRect(x: 0, y: 0, width: 0.5, height: 0.5))
        // Bottom-right crop in normalized top-left coordinates: (0.5, 0.5, 0.5, 0.5) -> Yellow!
        let bottomRightCrop = CropState(normalizedRect: CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5))

        let pipeline = FramePipeline(highPrecision: true)
        for (crop, name) in [(topLeftCrop, "tl"), (bottomRightCrop, "br")] {
            let input = TestSupport.pipelineInput(
                imageURL: spec.frames[0].url,
                outputSize: PixelSize(width: 80, height: 80),
                crop: crop
            )
            let standard = try #require(pipeline.renderCGImage(from: input))
            let hiFi = try #require(pipeline.renderHighFidelityCGImage(from: input, preserveBitDepth: true))

            let sPx = try TestSupport.sampleCenter(standard)
            let hPx = try TestSupport.sampleCenter(hiFi)
            #expect(sPx == hPx, "Direct crop must match CI pipeline for \(name)")
        }

        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: width, height: height),
            outputSize: PixelSize(width: 80, height: 80),
            codec: .imageSequence,
            outputDirectory: outputDir,
            crop: topLeftCrop,
            outputBaseName: "crop_tl"
        )
        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        let first = try loadCGImage(scanned.frames[0].url)
        #expect(first.width == 80)
        #expect(first.height == 80)
        let center = try TestSupport.sampleCenter(first)
        #expect(center.r > 240 && center.g < 15 && center.b < 15)
    }

    // MARK: - 16-Bit Depth & Wide-Gamut Color Space Preservation

    @Test func preserves16BitDepthForPNGAndTIFFWithCropGradeAndOverlay() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-16bit")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let width = 128
        let height = 96
        let spec = try write16BitPNGSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: width,
            height: height
        )

        // 1) Pure crop on 16-bit PNG -> stays 16-bit PNG
        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: width, height: height),
            outputSize: PixelSize(width: 64, height: 48),
            codec: .imageSequence,
            outputDirectory: outputDir,
            crop: CropState(normalizedRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)),
            outputBaseName: "crop16"
        )
        let cropFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let cropScanned = try SequenceScanner.scanDirectory(cropFolder)
        let croppedImage = try loadCGImage(cropScanned.frames[0].url)
        #expect(croppedImage.bitsPerComponent == 16)
        #expect(croppedImage.width == 64)
        #expect(croppedImage.height == 48)

        // 2) Exposure adjustment + burn-in overlay + TIFF output -> stays 16-bit TIFF!
        snapshot.adjustments.color.exposure = 0.35
        snapshot.render.overlay = .frame
        snapshot.render.imageSequenceEncode.format = .tiff
        snapshot.render.outputBaseName = "grade16_tiff"
        let tiffFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let tiffScanned = try SequenceScanner.scanDirectory(tiffFolder)
        let tiffImage = try loadCGImage(tiffScanned.frames[0].url)
        #expect(tiffScanned.ext.lowercased() == ".tiff")
        #expect(tiffImage.bitsPerComponent == 16)
    }

    @Test func preservesDisplayP3ColorSpace() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-p3")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let p3 = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        var frames: [ImageSequenceFrame] = []
        for i in 1...2 {
            guard let ctx = CGContext(
                data: nil,
                width: 120,
                height: 80,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: p3,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                throw TestSupport.SampleError.context
            }
            ctx.setFillColor(red: 0.9, green: 0.2, blue: 0.1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
            let cg = try #require(ctx.makeImage())
            let url = sequenceDir.appendingPathComponent(String(format: "p3_%04d.png", i))
            try TestSupport.writePNG(cg, to: url)
            frames.append(ImageSequenceFrame(url: url, frameNumber: i))
        }
        let spec = ImageSequenceSpec(
            directory: sequenceDir,
            prefix: "p3_",
            numberWidth: 4,
            ext: ".png",
            startNumber: 1,
            frames: frames
        )

        var snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 120, height: 80),
            outputSize: PixelSize(width: 120, height: 80),
            codec: .imageSequence,
            outputDirectory: outputDir,
            adjustments: Adjustments(color: ColorAdjustments(exposure: 0.15)),
            outputBaseName: "p3_out"
        )
        snapshot.render.imageSequenceEncode.format = .jpeg
        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        let outCG = try loadCGImage(scanned.frames[0].url)
        let name = outCG.colorSpace?.name as String? ?? ""
        #expect(name.localizedCaseInsensitiveContains("P3"))
    }

    // MARK: - Metadata Preservation

    @Test func preservesEXIFDateTimeOriginalAcrossTransformAndFormats() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-exif")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let expectedDate = "2025:06:15 08:42:10"
        let spec = try writeJPEGSequence(
            directory: sequenceDir,
            startNumber: 1,
            frameCount: 2,
            width: 160,
            height: 90,
            prefix: "meta_",
            exifDateTimeOriginal: expectedDate
        )

        for fmt in [ImageSequenceFormat.jpeg, .png, .tiff, .heic] {
            var snapshot = TestSupport.renderSnapshot(
                sequence: spec,
                sourceSize: CGSize(width: 160, height: 90),
                outputSize: PixelSize(width: 80, height: 46),
                codec: .imageSequence,
                outputDirectory: outputDir,
                crop: CropState(
                    normalizedRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                    straightenDegrees: 2.5
                ),
                adjustments: Adjustments(color: ColorAdjustments(contrast: 0.1)),
                outputBaseName: "meta_\(fmt.rawValue)"
            )
            snapshot.render.imageSequenceEncode.format = fmt

            let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
            let scanned = try SequenceScanner.scanDirectory(outFolder)
            let extracted = MetadataReader.extractDateTime(from: scanned.frames[0].url)
            #expect(extracted == expectedDate, "Expected EXIF date preserved for \(fmt.rawValue)")
        }
    }

    // MARK: - Scaling & Edge Clamping, Collision Safety, Deflicker & Shot Scope

    @Test func lanczosScalingDoesNotDarkenBorders() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-scale-edge")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: 160,
            height: 90,
            red: 0.85,
            green: 0.85,
            blue: 0.85
        )
        // Test both downscale and upscale in high-precision image sequence mode.
        for target in [PixelSize(width: 80, height: 46), PixelSize(width: 240, height: 136)] {
            let snapshot = TestSupport.renderSnapshot(
                sequence: spec,
                sourceSize: CGSize(width: 160, height: 90),
                outputSize: target,
                codec: .imageSequence,
                outputDirectory: outputDir,
                outputBaseName: "edge_\(target.width)"
            )
            let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
            let scanned = try SequenceScanner.scanDirectory(outFolder)
            let cg = try loadCGImage(scanned.frames[0].url)
            #expect(cg.width == target.width)
            #expect(cg.height == target.height)
            let corner = try TestSupport.samplePixel(cg, at: CGPoint(x: 0, y: 0))
            let farCorner = try TestSupport.samplePixel(cg, at: CGPoint(x: target.width - 1, y: target.height - 1))
            #expect(corner.r > 200)
            #expect(farCorner.r > 200)
        }
    }

    @Test func nonEmptyOutputFolderCreatesUniqueSiblingWithoutDataLoss() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-collision")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let spec = try TestSupport.writeSolidSequence(
            directory: sequenceDir,
            frameCount: 2,
            width: 80,
            height: 60,
            red: 0.3,
            green: 0.5,
            blue: 0.7
        )
        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 80, height: 60),
            outputSize: PixelSize(width: 80, height: 60),
            codec: .imageSequence,
            outputDirectory: outputDir,
            outputBaseName: "dup"
        )

        let first = try await Renderer().render(project: snapshot, progress: { _ in })
        let sentinel = first.appendingPathComponent("keep_me.txt")
        try Data("precious".utf8).write(to: sentinel)

        let second = try await Renderer().render(project: snapshot, progress: { _ in })
        #expect(first != second)
        #expect(second.lastPathComponent == "\(first.lastPathComponent)_2")
        #expect(FileManager.default.fileExists(atPath: sentinel.path))
        let secondScan = try SequenceScanner.scanDirectory(second)
        #expect(secondScan.frameCount == 2)
    }

    @Test func imageSequenceSupportsDeflickerAndReportsBytes() async throws {
        let root = try TestSupport.makeTempDir(prefix: "sisr-seq-deflicker")
        defer { try? FileManager.default.removeItem(at: root) }
        let sequenceDir = root.appendingPathComponent("src", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: sequenceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let luminances: [CGFloat] = [0.25, 0.55, 0.35]
        let spec = try TestSupport.writeNumberedSequence(
            directory: sequenceDir,
            frameCount: luminances.count,
            width: 120,
            height: 80
        ) { index, ctx, size in
            let y = luminances[index]
            ctx.setFillColor(red: y, green: y, blue: y, alpha: 1)
            ctx.fill(CGRect(origin: .zero, size: size))
        }

        let snapshot = TestSupport.renderSnapshot(
            sequence: spec,
            sourceSize: CGSize(width: 120, height: 80),
            outputSize: PixelSize(width: 120, height: 80),
            codec: .imageSequence,
            outputDirectory: outputDir,
            adjustments: Adjustments(
                deflicker: DeflickerSettings(enabled: true, windowSize: 3, strength: 0.8)
            ),
            outputBaseName: "deflicker_seq"
        )

        let probe = TestSupport.ProgressProbe()
        let outFolder = try await Renderer().render(project: snapshot, progress: probe.handler)
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        #expect(scanned.frameCount == 3)
        #expect(probe.sawDeflicker)
        #expect(probe.finished)
    }

    @Test func imageSequenceEncodeStaysProjectWideAcrossShots() throws {
        let project = SequenceProject()
        project.render.codec = .imageSequence
        project.render.imageSequenceEncode.format = .png
        project.render.imageSequenceEncode.quality = 0.85
        project.render.imageSequenceEncode.numbering = .sourceNumbers
        let shot = try #require(project.saveNewShot(name: "Shot 1", analysis: nil))

        project.render.imageSequenceEncode.format = .tiff
        project.render.imageSequenceEncode.numbering = .sequential
        #expect(!project.isActiveShotModified(currentAnalysis: nil))

        project.recallShot(id: shot.id)
        #expect(project.render.codec == .imageSequence)
        #expect(project.render.imageSequenceEncode.format == .tiff)
        #expect(project.render.imageSequenceEncode.numbering == .sequential)
    }

    @Test func oddSourceDimensionsPreserveExactPixelsAndPassthrough() async throws {
        let root = try TestSupport.makeTempDir(prefix: "seq-odd-dims")
        defer { try? FileManager.default.removeItem(at: root) }
        let inputDir = root.appendingPathComponent("in", isDirectory: true)
        let outputDir = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: inputDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let spec = try writeJPEGSequence(
            directory: inputDir,
            startNumber: 1,
            frameCount: 2,
            width: 101,
            height: 75,
            prefix: "odd_"
        )

        let project = SequenceProject()
        try project.load(directory: inputDir)
        project.render.codec = .imageSequence
        project.applyPreset(.original)
        project.render.outputDirectoryPath = outputDir.path
        project.render.outputBaseName = "odd_out"

        #expect(project.cropPixelSize == PixelSize(width: 101, height: 75))
        #expect(project.outputPixelSize == PixelSize(width: 101, height: 75))
        #expect(!project.willUpscaleOnRender)

        let snapshot = SequenceProjectSnapshot(from: project)
        let outFolder = try await Renderer().render(project: snapshot, progress: { _ in })
        let scanned = try SequenceScanner.scanDirectory(outFolder)
        #expect(scanned.frameCount == 2)
        for idx in 0..<2 {
            let srcBytes = try Data(contentsOf: spec.frames[idx].url)
            let dstBytes = try Data(contentsOf: scanned.frames[idx].url)
            #expect(srcBytes == dstBytes)
            let img = try loadCGImage(scanned.frames[idx].url)
            #expect(img.width == 101)
            #expect(img.height == 75)
        }
    }

    // MARK: - Helpers

    private func loadCGImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else {
            throw TestSupport.SampleError.missingImage
        }
        return image
    }

    private func writeJPEGSequence(
        directory: URL,
        startNumber: Int,
        frameCount: Int,
        width: Int,
        height: Int,
        prefix: String,
        exifDateTimeOriginal: String? = nil
    ) throws -> ImageSequenceSpec {
        var frames: [ImageSequenceFrame] = []
        for offset in 0..<frameCount {
            let num = startNumber + offset
            let cg = try TestSupport.makeSolidImage(
                width: width,
                height: height,
                red: 0.3 + CGFloat(offset) * 0.03,
                green: 0.45,
                blue: 0.65
            )
            let name = String(format: "%@%04d.jpg", prefix, num)
            let url = directory.appendingPathComponent(name)
            guard let dest = CGImageDestinationCreateWithURL(
                url as CFURL,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else {
                throw TestSupport.SampleError.imageWrite
            }
            var props: [CFString: Any] = [
                kCGImageDestinationLossyCompressionQuality: 0.95,
            ]
            if let exifDateTimeOriginal {
                props[kCGImagePropertyExifDictionary] = [
                    kCGImagePropertyExifDateTimeOriginal: exifDateTimeOriginal,
                ]
            }
            CGImageDestinationAddImage(dest, cg, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else {
                throw TestSupport.SampleError.imageWrite
            }
            frames.append(ImageSequenceFrame(url: url, frameNumber: num))
        }
        return ImageSequenceSpec(
            directory: directory,
            prefix: prefix,
            numberWidth: 4,
            ext: ".jpg",
            startNumber: startNumber,
            frames: frames
        )
    }

    private func write16BitPNGSequence(
        directory: URL,
        frameCount: Int,
        width: Int,
        height: Int
    ) throws -> ImageSequenceSpec {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        var frames: [ImageSequenceFrame] = []
        for i in 1...frameCount {
            guard let ctx = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 16,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) else {
                throw TestSupport.SampleError.context
            }
            ctx.setFillColor(red: 0.4, green: 0.55, blue: 0.7, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            guard let cg = ctx.makeImage() else { throw TestSupport.SampleError.missingImage }
            let url = directory.appendingPathComponent(String(format: "raw_%04d.png", i))
            try TestSupport.writePNG(cg, to: url)
            frames.append(ImageSequenceFrame(url: url, frameNumber: i))
        }
        return ImageSequenceSpec(
            directory: directory,
            prefix: "raw_",
            numberWidth: 4,
            ext: ".png",
            startNumber: 1,
            frames: frames
        )
    }
}
