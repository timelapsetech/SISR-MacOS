import SwiftUI
import SISRKit

/// Live burn-in badges drawn inside the crop rect (matches encode placement).
struct BurnInOverlayPreview: View {
    @Bindable var project: SequenceProject
    let cropRect: CGRect

    var body: some View {
        let badges = OverlayRenderer.badges(
            overlay: project.render.overlay,
            overlayText: project.previewOverlayText(at: project.playheadIndex),
            shotName: project.shouldShowShotNameOverlay ? project.activeShotName : nil
        )
        Group {
            if !badges.isEmpty, cropRect.width > 8, cropRect.height > 8 {
                ForEach(Array(badges.enumerated()), id: \.offset) { _, badge in
                    badgeView(badge)
                }
            }
        }
    }

    @ViewBuilder
    private func badgeView(_ badge: OverlayBadge) -> some View {
        let box = OverlayRenderer.topLeftBoxRect(
            placement: badge.placement,
            text: badge.text,
            canvasSize: cropRect.size
        )
        let fontSize = OverlayRenderer.layoutMetrics(
            placement: badge.placement,
            text: badge.text,
            canvasWidth: max(1, Int(cropRect.width.rounded())),
            canvasHeight: max(1, Int(cropRect.height.rounded()))
        ).fontSize
        let opacity = RenderSettings.clampOpacity(project.render.overlayBackgroundOpacity)

        Text(badge.text)
            .font(.system(size: max(8, fontSize), design: .monospaced).weight(.regular))
            .foregroundStyle(.white)
            .padding(max(2, fontSize * 0.25))
            .background(Color.black.opacity(opacity))
            .position(
                x: cropRect.minX + box.midX,
                y: cropRect.minY + box.midY
            )
            .allowsHitTesting(false)
            .accessibilityLabel("Burn-in preview")
            .accessibilityValue(badge.text)
    }
}
