import AppKit
import CoreGraphics
import CoreImage
import Foundation

/// Corner / edge placement for a burn-in badge.
public enum OverlayPlacement: String, Codable, Sendable, Equatable {
    case bottomRight
    case topCenter
    case topLeft
    case bottomLeft
}

/// One burn-in badge: text plus placement on the output canvas.
public struct OverlayBadge: Equatable, Sendable {
    public var text: String
    public var placement: OverlayPlacement

    public init(text: String, placement: OverlayPlacement) {
        self.text = text
        self.placement = placement
    }
}

public enum OverlayRenderer {
    /// Relative margin from crop/output edges (matches historical burn-in layout).
    public static let edgeMarginFraction: CGFloat = 0.05

    public static func placement(for overlay: OverlayType) -> OverlayPlacement {
        switch overlay {
        case .none:
            return .bottomRight
        case .date:
            return .bottomRight
        case .frame:
            return .topCenter
        }
    }

    /// Shot name sits opposite the primary overlay so badges never collide.
    public static func shotNamePlacement(for overlay: OverlayType) -> OverlayPlacement {
        switch overlay {
        case .frame:
            return .bottomLeft
        case .none, .date:
            return .topLeft
        }
    }

    /// Primary date/frame badge plus an optional shot-name badge.
    public static func badges(
        overlay: OverlayType,
        overlayText: String,
        shotName: String?
    ) -> [OverlayBadge] {
        var result: [OverlayBadge] = []
        switch overlay {
        case .none:
            break
        case .date, .frame:
            if !overlayText.isEmpty || overlay == .frame {
                result.append(OverlayBadge(text: overlayText, placement: placement(for: overlay)))
            }
        }
        if let shotName {
            let trimmed = shotName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result.append(OverlayBadge(text: trimmed, placement: shotNamePlacement(for: overlay)))
            }
        }
        return result
    }

    /// Burn the overlay into a CGImage using Core Graphics source-over blending.
    ///
    /// This matches SwiftUI's `Color.black.opacity(_:)` plate (gamma-encoded compositing).
    /// Core Image's `composited(over:)` blends in a linear working space and makes the
    /// same alpha look washed out / less solid than the viewer preview.
    public static func burnIn(
        on image: CGImage,
        overlay: OverlayType,
        text: String,
        backgroundOpacity: Double = 0.5
    ) -> CGImage {
        burnIn(
            on: image,
            badges: badges(overlay: overlay, overlayText: text, shotName: nil),
            backgroundOpacity: backgroundOpacity
        )
    }

    /// Burn one or more badges. Empty text is skipped.
    public static func burnIn(
        on image: CGImage,
        badges: [OverlayBadge],
        backgroundOpacity: Double = 0.5
    ) -> CGImage {
        let drawable = badges.filter { !$0.text.isEmpty }
        guard !drawable.isEmpty else { return image }

        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return image }

        let sourceSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let colorSpace: CGColorSpace = (sourceSpace.model == .rgb && sourceSpace.supportsOutput)
            ? sourceSpace
            : (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB())
        let use16Bit = image.bitsPerComponent > 8

        func makeContext(bitsPerComponent: Int, bitmapInfo: UInt32) -> CGContext? {
            CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: bitsPerComponent,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            )
        }

        let ctx: CGContext?
        if use16Bit {
            let info16 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            ctx = makeContext(bitsPerComponent: 16, bitmapInfo: info16)
                ?? makeContext(bitsPerComponent: 8, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        } else {
            ctx = makeContext(bitsPerComponent: 8, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        guard let ctx else {
            return image
        }

        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.draw(image, in: canvas)

        let opacity = RenderSettings.clampOpacity(backgroundOpacity)
        for badge in drawable {
            let layout = layoutMetrics(
                placement: badge.placement,
                text: badge.text,
                canvasWidth: width,
                canvasHeight: height
            )
            ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: CGFloat(opacity))
            ctx.fill(layout.boxRect)

            NSGraphicsContext.saveGraphicsState()
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSGraphicsContext.current = nsCtx
            let font = NSFont(name: "SFMono-Regular", size: layout.fontSize)
                ?? NSFont.monospacedSystemFont(ofSize: layout.fontSize, weight: .regular)
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white,
            ]
            let nsText = NSAttributedString(string: badge.text, attributes: attrs)
            let textOrigin = CGPoint(
                x: layout.boxRect.minX + layout.padding,
                y: layout.boxRect.minY + layout.padding
            )
            nsText.draw(at: textOrigin)
            NSGraphicsContext.restoreGraphicsState()
        }

        return ctx.makeImage() ?? image
    }

    /// Bake overlay into a CI frame by rendering through CG (gamma-correct alpha).
    public static func drawOverlay(
        on image: CIImage,
        overlay: OverlayType,
        text: String,
        outputSize: PixelSize,
        numberWidth _: Int,
        backgroundOpacity: Double = 0.5,
        context: CIContext,
        shotName: String? = nil
    ) -> CIImage {
        let items = badges(overlay: overlay, overlayText: text, shotName: shotName)
        guard !items.filter({ !$0.text.isEmpty }).isEmpty else { return image }
        let rect = CGRect(origin: .zero, size: outputSize.cgSize)
        guard rect.width > 0, rect.height > 0,
              let cg = context.createCGImage(image, from: rect)
        else {
            return image
        }
        let burned = burnIn(
            on: cg,
            badges: items,
            backgroundOpacity: backgroundOpacity
        )
        return CIImage(cgImage: burned)
    }

    /// Font size, padding, and badge rect in canvas pixel coordinates (Y-up, bottom-left origin).
    public static func layoutMetrics(
        overlay: OverlayType,
        text: String,
        canvasWidth: Int,
        canvasHeight: Int
    ) -> OverlayLayoutMetrics {
        layoutMetrics(
            placement: placement(for: overlay),
            text: text,
            canvasWidth: canvasWidth,
            canvasHeight: canvasHeight
        )
    }

    public static func layoutMetrics(
        placement: OverlayPlacement,
        text: String,
        canvasWidth: Int,
        canvasHeight: Int
    ) -> OverlayLayoutMetrics {
        let fontSize = CGFloat(DateOverlayFormatter.overlayFontSize(
            for: text,
            frameWidth: canvasWidth,
            frameHeight: canvasHeight
        ))
        let padding = fontSize * 0.25
        let font = NSFont(name: "SFMono-Regular", size: fontSize)
            ?? NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let textSize = NSAttributedString(string: text, attributes: attrs).size()
        let boxSize = CGSize(
            width: textSize.width + padding * 2,
            height: textSize.height + padding * 2
        )
        let canvas = CGSize(width: canvasWidth, height: canvasHeight)
        let origin = boxOrigin(placement: placement, canvas: canvas, boxSize: boxSize)
        return OverlayLayoutMetrics(
            fontSize: fontSize,
            padding: padding,
            boxRect: CGRect(origin: origin, size: boxSize)
        )
    }

    /// Badge origin in a canvas with bottom-left origin (Core Graphics / AppKit).
    public static func boxOrigin(
        overlay: OverlayType,
        canvas: CGSize,
        boxSize: CGSize
    ) -> CGPoint {
        boxOrigin(placement: placement(for: overlay), canvas: canvas, boxSize: boxSize)
    }

    public static func boxOrigin(
        placement: OverlayPlacement,
        canvas: CGSize,
        boxSize: CGSize
    ) -> CGPoint {
        let marginX = canvas.width * edgeMarginFraction
        let marginY = canvas.height * edgeMarginFraction
        switch placement {
        case .bottomRight:
            return CGPoint(
                x: canvas.width - boxSize.width - marginX,
                y: marginY
            )
        case .topCenter:
            return CGPoint(
                x: (canvas.width - boxSize.width) / 2,
                y: canvas.height - boxSize.height - marginY
            )
        case .topLeft:
            return CGPoint(
                x: marginX,
                y: canvas.height - boxSize.height - marginY
            )
        case .bottomLeft:
            return CGPoint(
                x: marginX,
                y: marginY
            )
        }
    }

    /// Convert a bottom-left-origin rect into top-left-origin coordinates for SwiftUI.
    public static func topLeftBoxRect(
        overlay: OverlayType,
        text: String,
        canvasSize: CGSize
    ) -> CGRect {
        topLeftBoxRect(
            placement: placement(for: overlay),
            text: text,
            canvasSize: canvasSize
        )
    }

    public static func topLeftBoxRect(
        placement: OverlayPlacement,
        text: String,
        canvasSize: CGSize
    ) -> CGRect {
        let w = max(1, Int(canvasSize.width.rounded()))
        let h = max(1, Int(canvasSize.height.rounded()))
        let metrics = layoutMetrics(
            placement: placement,
            text: text,
            canvasWidth: w,
            canvasHeight: h
        )
        let bl = metrics.boxRect
        return CGRect(
            x: bl.origin.x,
            y: CGFloat(h) - bl.origin.y - bl.size.height,
            width: bl.size.width,
            height: bl.size.height
        )
    }

    /// - Parameter sequenceIndex: 0-based index into the loaded sequence (not the in/out subrange).
    public static func frameOverlayText(
        sequenceIndex: Int,
        sourceFrameNumber: Int,
        mode: FrameNumberMode,
        pad: Int,
        totalFrames: Int
    ) -> String {
        let value: Int
        switch mode {
        case .countFromStart:
            value = sequenceIndex + 1
        case .useSourceNumbers:
            value = sourceFrameNumber
        }
        let width = max(1, pad, String(totalFrames).count)
        return String(format: "FRAME %0\(width)d", value)
    }
}

public struct OverlayLayoutMetrics: Sendable, Equatable {
    public var fontSize: CGFloat
    public var padding: CGFloat
    public var boxRect: CGRect

    public init(fontSize: CGFloat, padding: CGFloat, boxRect: CGRect) {
        self.fontSize = fontSize
        self.padding = padding
        self.boxRect = boxRect
    }
}
