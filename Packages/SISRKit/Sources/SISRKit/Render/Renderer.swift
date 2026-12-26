import AppKit
import CoreGraphics
import CoreImage
import Foundation

public actor Renderer {
    private var cancelFlag = false

    public init() {}

    public func cancel() {
        cancelFlag = true
    }

    public func render(
        project: SequenceProjectSnapshot,
        progress: @Sendable @escaping (RenderProgress) -> Void,
        onDeflickerAnalysis: (@Sendable (DeflickerAnalysis) -> Void)? = nil
    ) async throws -> URL {
        cancelFlag = false

        guard let sequence = project.sequence else { throw RenderError.noSequence }
        let range = project.timeline.clamped(to: sequence.frameCount)
        let settings = project.render
        let sourceIndices = settings.sampledSourceIndices(in: range)
        guard !sourceIndices.isEmpty else { throw RenderError.noSequence }
        let rangeFrames = Array(sequence.frames[range.inIndex...range.outIndex])

        let outputSize = project.outputSize
        guard var outputURL = OutputNaming.outputURL(
            settings: settings,
            cropLabel: settings.preset == .original ? nil : settings.preset.rawValue,
            outputSize: outputSize,
            shotName: project.shotName
        ) else {
            throw RenderError.invalidOutput
        }

        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let pipeline = FramePipeline(highPrecision: settings.codec.isImageSequence)
        let start = Date()
        let total = sourceIndices.count

        func emit(
            done: Int,
            thumb: NSImage? = nil,
            finished: Bool = false,
            cancelled: Bool = false,
            error: String? = nil,
            status: String? = nil,
            byteCountOverride: Int64? = nil
        ) {
            let elapsed = Date().timeIntervalSince(start)
            let fps = elapsed > 0 ? Double(done) / elapsed : 0
            let remaining = done > 0 ? (elapsed / Double(done)) * Double(total - done) : nil
            var byteCount = byteCountOverride
            if byteCount == nil,
               FileManager.default.fileExists(atPath: outputURL.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: outputURL.path),
               let size = attrs[.size] as? NSNumber
            {
                byteCount = size.int64Value
            }
            progress(RenderProgress(
                framesDone: done,
                framesTotal: total,
                framesPerSecond: fps,
                elapsed: elapsed,
                eta: remaining,
                outputByteCount: byteCount,
                latestThumbnail: thumb,
                isFinished: finished,
                isCancelled: cancelled,
                errorMessage: error,
                outputURL: finished ? outputURL : nil,
                statusMessage: status
            ))
        }

        emit(done: 0, status: "Preparing…")

        // Deflicker (optional) — analyze the full in/out range, then apply corrections
        // only to sampled output frames. Reuse the inspector's analysis when it matches.
        let deflickerCorrections = try await solvedDeflickerCorrections(
            project: project,
            range: range,
            rangeFrames: rangeFrames,
            pipeline: pipeline,
            start: start,
            progress: progress,
            emitCancelled: { emit(done: 0, cancelled: true) },
            onDeflickerAnalysis: onDeflickerAnalysis
        )

        if settings.codec == .imageSequence {
            guard outputSize.width > 0, outputSize.height > 0 else {
                throw RenderError.invalidOutput
            }
            let seqSettings = settings.imageSequenceEncode
            let resolvedFormat = seqSettings.format.resolved(for: sequence.ext)
            let maxSourceNum = sourceIndices.map { sequence.frames[$0].frameNumber }.max()
            let padWidth = OutputNaming.sequencePadWidth(
                numbering: seqSettings.numbering,
                frameCount: total,
                sourceNumberWidth: sequence.numberWidth,
                maxSourceFrameNumber: maxSourceNum
            )
            let writer = try ImageSequenceWriter(
                directoryURL: outputURL,
                baseName: settings.outputBaseName,
                shotName: project.shotName,
                format: resolvedFormat,
                quality: seqSettings.clampedQuality,
                numbering: seqSettings.numbering,
                padWidth: padWidth
            )
            outputURL = writer.resolvedDirectoryURL
            do {
                for (i, sourceIndex) in sourceIndices.enumerated() {
                    if cancelFlag || Task.isCancelled {
                        writer.cancel()
                        emit(done: i, cancelled: true, byteCountOverride: 0)
                        throw RenderError.cancelled
                    }
                    let frame = sequence.frames[sourceIndex]
                    let sourceOffset = sourceIndex - range.inIndex
                    let wantsThumb = i == 0 || i == total - 1 || i % 8 == 0
                    try autoreleasepool {
                        let overlayText = project.overlayText(at: sourceIndex)
                        let input = FramePipelineInput(
                            imageURL: frame.url,
                            crop: project.crop,
                            adjustments: project.adjustments,
                            outputSize: outputSize,
                            overlay: settings.overlay,
                            overlayText: overlayText,
                            shotNameOverlayText: project.shotNameOverlayText,
                            overlayBackgroundOpacity: settings.overlayBackgroundOpacity,
                            showOriginal: false,
                            deflicker: deflickerCorrections[sourceOffset]
                        )
                        let result = try writer.writeFrame(
                            sourceURL: frame.url,
                            outputIndex: i,
                            sourceFrameNumber: frame.frameNumber,
                            input: input,
                            pipeline: pipeline,
                            makeThumbnail: wantsThumb
                        )
                        let thumb = result.thumbnail.map {
                            NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                        }
                        emit(
                            done: i + 1,
                            thumb: thumb,
                            byteCountOverride: writer.totalBytesWritten
                        )
                    }
                    if i % 24 == 0 {
                        pipeline.clearCaches()
                    }
                    await Task.yield()
                }
                pipeline.clearCaches()
                emit(done: total, finished: true, byteCountOverride: writer.totalBytesWritten)
                return outputURL
            } catch {
                writer.cancel()
                pipeline.clearCaches()
                throw error
            }
        }

        if settings.codec == .gif {
            let stream = try GIFWriter.Stream(
                url: outputURL,
                fps: settings.suggestedFPS,
                frameCount: total
            )
            outputURL = stream.resolvedURL
            do {
                for (i, sourceIndex) in sourceIndices.enumerated() {
                    if cancelFlag {
                        stream.cancel()
                        emit(done: i, cancelled: true)
                        throw RenderError.cancelled
                    }
                    let frame = sequence.frames[sourceIndex]
                    let sourceOffset = sourceIndex - range.inIndex
                    try autoreleasepool {
                        let overlayText = project.overlayText(at: sourceIndex)
                        let input = FramePipelineInput(
                            imageURL: frame.url,
                            crop: project.crop,
                            adjustments: project.adjustments,
                            outputSize: outputSize,
                            overlay: settings.overlay,
                            overlayText: overlayText,
                            shotNameOverlayText: project.shotNameOverlayText,
                            overlayBackgroundOpacity: settings.overlayBackgroundOpacity,
                            showOriginal: false,
                            deflicker: deflickerCorrections[sourceOffset]
                        )
                        guard let cg = pipeline.renderCGImage(from: input) else {
                            throw RenderError.frameFailed(i)
                        }
                        stream.append(cg)

                        if i == 0 || i == total - 1 || i % 8 == 0 {
                            let thumb = progressThumbnail(pipeline: pipeline, cgImage: cg)
                            emit(done: i + 1, thumb: thumb)
                        } else {
                            emit(done: i + 1)
                        }
                    }
                    if i % 24 == 0 {
                        pipeline.clearCaches()
                    }
                    await Task.yield()
                }
                try stream.finish()
                pipeline.clearCaches()
                emit(done: total, finished: true)
                return outputURL
            } catch {
                stream.cancel()
                pipeline.clearCaches()
                throw error
            }
        }

        let writer = VideoWriter(
            outputURL: outputURL,
            size: outputSize,
            fps: settings.fps,
            codec: settings.codec,
            encode: settings.videoEncode
        )
        try writer.start()
        outputURL = writer.outputURL

        do {
            for (i, sourceIndex) in sourceIndices.enumerated() {
                if cancelFlag {
                    writer.cancel()
                    emit(done: i, cancelled: true)
                    throw RenderError.cancelled
                }
                let frame = sequence.frames[sourceIndex]
                let sourceOffset = sourceIndex - range.inIndex
                try autoreleasepool {
                    let overlayText = project.overlayText(at: sourceIndex)
                    let input = FramePipelineInput(
                        imageURL: frame.url,
                        crop: project.crop,
                        adjustments: project.adjustments,
                        outputSize: outputSize,
                        overlay: settings.overlay,
                        overlayText: overlayText,
                        shotNameOverlayText: project.shotNameOverlayText,
                        overlayBackgroundOpacity: settings.overlayBackgroundOpacity,
                        showOriginal: false,
                        deflicker: deflickerCorrections[sourceOffset]
                    )
                    guard let ci = pipeline.makeImage(from: input) else {
                        writer.cancel()
                        throw RenderError.frameFailed(i)
                    }
                    try writer.append(ciImage: ci, context: pipeline.ciContext)

                    if i == 0 || i == total - 1 || i % 8 == 0 {
                        let thumb = progressThumbnail(pipeline: pipeline, ciImage: ci)
                        emit(done: i + 1, thumb: thumb)
                    } else {
                        emit(done: i + 1)
                    }
                }
                if i % 24 == 0 {
                    pipeline.clearCaches()
                }
                await Task.yield()
            }
            try await writer.finish()
            pipeline.clearCaches()
            emit(done: total, finished: true)
            return outputURL
        } catch {
            writer.cancel()
            pipeline.clearCaches()
            throw error
        }
    }

    private func analyzeDeflicker(
        project: SequenceProjectSnapshot,
        urls: [URL],
        start: Date,
        progress: @Sendable @escaping (RenderProgress) -> Void,
        emitCancelled: () -> Void
    ) async throws -> [DeflickerFrameStats] {
        do {
            return try await DeflickerAnalyzer().analyze(
                urls: urls,
                crop: project.crop,
                adjustments: project.adjustments,
                outputSize: project.outputSize,
                progress: { done, frameTotal in
                    let elapsed = Date().timeIntervalSince(start)
                    let fps = elapsed > 0 ? Double(done) / elapsed : 0
                    let remaining = done > 0
                        ? (elapsed / Double(done)) * Double(frameTotal - done)
                        : nil
                    progress(RenderProgress(
                        framesDone: done,
                        framesTotal: frameTotal,
                        framesPerSecond: fps,
                        elapsed: elapsed,
                        eta: remaining,
                        statusMessage: "Analyzing deflicker…"
                    ))
                },
                isCancelled: { Task.isCancelled }
            )
        } catch RenderError.cancelled {
            emitCancelled()
            throw RenderError.cancelled
        }
    }

    private func progressThumbnail(pipeline: FramePipeline, ciImage: CIImage) -> NSImage? {
        guard let cg = pipeline.renderProgressThumbnail(from: ciImage, maxLongEdge: 240) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private func progressThumbnail(pipeline: FramePipeline, cgImage: CGImage) -> NSImage? {
        guard let cg = pipeline.renderProgressThumbnail(from: cgImage, maxLongEdge: 240) else {
            return nil
        }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    /// Full-resolution still at `sequenceIndex`, using the same crop, grade, deflicker,
    /// overlay, and output size as a video / GIF encode of that frame.
    public func renderStill(
        project: SequenceProjectSnapshot,
        sequenceIndex: Int,
        progress: @Sendable @escaping (RenderProgress) -> Void = { _ in },
        onDeflickerAnalysis: (@Sendable (DeflickerAnalysis) -> Void)? = nil
    ) async throws -> CGImage {
        cancelFlag = false

        guard let sequence = project.sequence else { throw RenderError.noSequence }
        guard sequence.frames.indices.contains(sequenceIndex) else {
            throw RenderError.frameFailed(sequenceIndex)
        }

        let outputSize = project.outputSize
        guard outputSize.width > 0, outputSize.height > 0 else {
            throw RenderError.invalidOutput
        }

        let range = project.timeline.clamped(to: sequence.frameCount)
        let pipeline = FramePipeline()
        let start = Date()

        progress(RenderProgress(
            framesDone: 0,
            framesTotal: 1,
            statusMessage: "Preparing…"
        ))

        var correction = DeflickerCorrection.identity
        let deflicker = project.adjustments.deflicker
        if deflicker.enabled,
           sequenceIndex >= range.inIndex,
           sequenceIndex <= range.outIndex
        {
            let rangeFrames = Array(sequence.frames[range.inIndex...range.outIndex])
            let corrections = try await solvedDeflickerCorrections(
                project: project,
                range: range,
                rangeFrames: rangeFrames,
                pipeline: pipeline,
                start: start,
                progress: progress,
                emitCancelled: {
                    progress(RenderProgress(
                        framesTotal: 1,
                        isCancelled: true
                    ))
                },
                onDeflickerAnalysis: onDeflickerAnalysis
            )
            let offset = sequenceIndex - range.inIndex
            if corrections.indices.contains(offset) {
                correction = corrections[offset]
            }
        }

        if cancelFlag || Task.isCancelled {
            progress(RenderProgress(framesTotal: 1, isCancelled: true))
            throw RenderError.cancelled
        }

        let frame = sequence.frames[sequenceIndex]
        let overlayText = project.overlayText(at: sequenceIndex)
        let input = FramePipelineInput(
            imageURL: frame.url,
            crop: project.crop,
            adjustments: project.adjustments,
            outputSize: outputSize,
            overlay: project.render.overlay,
            overlayText: overlayText,
            shotNameOverlayText: project.shotNameOverlayText,
            overlayBackgroundOpacity: project.render.overlayBackgroundOpacity,
            showOriginal: false,
            deflicker: correction
        )
        guard let image = pipeline.renderCGImage(from: input) else {
            pipeline.clearCaches()
            throw RenderError.frameFailed(sequenceIndex)
        }
        pipeline.clearCaches()
        progress(RenderProgress(
            framesDone: 1,
            framesTotal: 1,
            isFinished: true
        ))
        return image
    }

    /// Render the playhead-quality still and write it to `url` (PNG, JPEG, HEIC, or TIFF).
    public func exportStill(
        project: SequenceProjectSnapshot,
        sequenceIndex: Int,
        to url: URL,
        format: StillImageFormat? = nil,
        quality: Double = 0.92,
        progress: @Sendable @escaping (RenderProgress) -> Void = { _ in },
        onDeflickerAnalysis: (@Sendable (DeflickerAnalysis) -> Void)? = nil
    ) async throws -> URL {
        let image = try await renderStill(
            project: project,
            sequenceIndex: sequenceIndex,
            progress: progress,
            onDeflickerAnalysis: onDeflickerAnalysis
        )
        let resolvedFormat = format ?? StillImageFormat.inferred(from: url)
        return try StillWriter.write(image, to: url, format: resolvedFormat, quality: quality)
    }

    private func solvedDeflickerCorrections(
        project: SequenceProjectSnapshot,
        range: TimelineRange,
        rangeFrames: [ImageSequenceFrame],
        pipeline: FramePipeline,
        start: Date,
        progress: @Sendable @escaping (RenderProgress) -> Void,
        emitCancelled: () -> Void,
        onDeflickerAnalysis: (@Sendable (DeflickerAnalysis) -> Void)? = nil
    ) async throws -> [DeflickerCorrection] {
        let rangeFrameCount = rangeFrames.count
        var corrections = Array(
            repeating: DeflickerCorrection.identity,
            count: rangeFrameCount
        )
        let deflicker = project.adjustments.deflicker
        guard deflicker.enabled else { return corrections }

        let key = DeflickerAnalysisKey(project: project)
        var stats: [DeflickerFrameStats]?
        var analysis = project.deflickerAnalysis
        if let key, let cached = analysis {
            stats = cached.stats(for: range, key: key)
            if stats == nil {
                analysis = nil
            }
        }
        if stats == nil {
            let measured = try await analyzeDeflicker(
                project: project,
                urls: rangeFrames.map(\.url),
                start: start,
                progress: progress,
                emitCancelled: emitCancelled
            )
            if cancelFlag || Task.isCancelled {
                emitCancelled()
                throw RenderError.cancelled
            }
            pipeline.clearCaches()
            stats = measured
            if let key {
                analysis = DeflickerAnalysis(key: key, startIndex: range.inIndex, stats: measured)
            }
        }
        if let analysis {
            onDeflickerAnalysis?(analysis)
        }
        let solution = DeflickerSolver.solve(
            stats: stats ?? [],
            settings: deflicker,
            referenceIndex: deflicker.referenceFrame.map { $0 - range.inIndex }
        )
        if solution.corrections.count == rangeFrameCount {
            corrections = solution.corrections
        }
        return corrections
    }
}

/// Sendable snapshot of project state for rendering off the main actor.
public struct SequenceProjectSnapshot: Sendable {
    public var sequence: ImageSequenceSpec?
    public var crop: CropState
    public var adjustments: Adjustments
    public var render: RenderSettings
    public var timeline: TimelineRange
    public var outputSize: PixelSize
    public var frameDates: [String]
    /// Previously measured deflicker stats; used only when its key matches this snapshot.
    public var deflickerAnalysis: DeflickerAnalysis?
    /// Active shot name, used in filenames and optional burn-in.
    public var shotName: String?

    public init(
        sequence: ImageSequenceSpec?,
        crop: CropState,
        adjustments: Adjustments,
        render: RenderSettings,
        timeline: TimelineRange,
        outputSize: PixelSize,
        frameDates: [String] = [],
        deflickerAnalysis: DeflickerAnalysis? = nil,
        shotName: String? = nil
    ) {
        self.sequence = sequence
        self.crop = crop
        self.adjustments = adjustments
        self.render = render
        self.timeline = timeline
        self.outputSize = outputSize
        self.frameDates = frameDates
        self.deflickerAnalysis = deflickerAnalysis
        self.shotName = shotName
    }

    public init(from project: SequenceProject, deflickerAnalysis: DeflickerAnalysis? = nil) {
        self.init(
            sequence: project.sequence,
            crop: project.crop,
            adjustments: project.adjustments,
            render: project.render,
            timeline: project.timeline,
            outputSize: project.outputPixelSize,
            frameDates: project.frameDates,
            deflickerAnalysis: deflickerAnalysis,
            shotName: project.activeShotName
        )
    }

    /// Shot name burned into frames when the overlay toggle is on.
    public var shotNameOverlayText: String {
        guard render.showShotNameOverlay, let shotName else { return "" }
        return shotName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Burn-in text for a source frame, matching video / GIF encode.
    public func overlayText(at sequenceIndex: Int) -> String {
        guard let sequence, sequence.frames.indices.contains(sequenceIndex) else { return "" }
        let sourceFrame = sequence.frames[sequenceIndex]
        switch render.overlay {
        case .none:
            return ""
        case .date:
            let raw = frameDates.indices.contains(sequenceIndex)
                ? frameDates[sequenceIndex]
                : MetadataReader.extractDateTime(from: sourceFrame.url)
            return DateOverlayFormatter.format(raw, parts: render.dateParts)
        case .frame:
            return OverlayRenderer.frameOverlayText(
                sequenceIndex: sequenceIndex,
                sourceFrameNumber: sourceFrame.frameNumber,
                mode: render.frameNumberMode,
                pad: sequence.numberWidth,
                totalFrames: max(1, sequence.frameCount)
            )
        }
    }
}
