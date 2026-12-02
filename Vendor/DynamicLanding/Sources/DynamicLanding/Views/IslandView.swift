// DynamicLanding — IslandView.swift
import SwiftUI

/// Draws the island from the model's layout. Every container is top-aligned and the shape's
/// frame comes from the geometry, so growth is always downward from the top edge and
/// symmetric about the centre — on any screen.
struct IslandView: View {
    let model: IslandModel

    var body: some View {
        let layout = model.layout
        let size = CGSize(width: layout.rect.width, height: layout.rect.height + model.verticalPull)
        IslandSurface(model: model, layout: layout, presentedSize: size, presentedPull: model.verticalPull)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(model.configuration.animation(toward: model.state), value: layout)
            .animation(model.configuration.animation, value: model.isHovering)
    }
}

/// Animates the size once. The outline, mask and contents all use that frame's size.
private struct IslandSurface: View, Animatable {
    let model: IslandModel
    let layout: IslandLayout
    var presentedSize: CGSize
    var presentedPull: CGFloat

    var animatableData: AnimatablePair<CGSize.AnimatableData, CGFloat> {
        get { AnimatablePair(presentedSize.animatableData, presentedPull) }
        set {
            presentedSize.animatableData = newValue.first
            presentedPull = newValue.second
        }
    }

    var body: some View {
        let config = model.configuration
        let width = max(0, presentedSize.width)
        let height = max(0, presentedSize.height)
        let widthRatio = layout.expandedWidth > 0 ? width / layout.expandedWidth : 1
        let pullScale = layout.rect.height > 0 && model.state == .expanded
            ? 1 + presentedPull / layout.rect.height : 1
        let excess = model.state == .expanded ? max(0, widthRatio - 1) : 0
        // The stretch starts with zero slope at rest and scales the entire panel.
        let stretch = config.expandedOvershootScale * excess * (excess / (excess + 0.01))
        let shape = IslandShape(look: layout.look, topCornerRadius: layout.topCornerRadius,
                                bottomCornerRadius: layout.bottomCornerRadius, expandedNotchCurves: layout.expandedNotchCurves)
        // The shape is drawn at the shown size, so its flared top corners meet the screen's
        // top edge for as long as any of it shows. The content is laid out for the expanded
        // island, `slide` taller, and shifted up by as much: while the island rises into the
        // notch or drops out of it, the content slides with it behind the top edge.
        let drawn = height + layout.slide
        ZStack(alignment: .top) {
            shape
                .fill(backgroundStyle(config.background))
                .overlay(hoverHighlight(config, shape: shape))
                .islandShadow(model.state == .expanded ? config.expandedShadow ?? config.shadow : config.shadow)
                .frame(width: width, height: height, alignment: .top)

            // Clipped to the island's own shape, not its bounding rectangle: while the island
            // grows, new content is laid out for its final size at once, and the parts that fall
            // in the flares or the rounded corners would otherwise show outside the black.
            compactContent(layout: layout)
                .frame(width: width, height: drawn, alignment: .top)
                .overlay(alignment: .top) {
                    expandedContent(scale: config.scalesExpandedContentWithWidth ? widthRatio : 1,
                                    pullScale: pullScale)
                }
                .offset(y: -layout.slide)
                .frame(width: width, height: height, alignment: .top)
                .clipShape(shape)
        }
        // The whole island is the tap target: buttons in the content take precedence, a tap
        // anywhere else inside the island fires `onTap`.
        .frame(width: width, height: height, alignment: .top)
        .contentShape(Rectangle())
        .onTapGesture { model.onTap?() }
        .scaleEffect(1 + stretch, anchor: .top)
        .foregroundStyle(config.foreground)
    }

    private func compactContent(layout: IslandLayout) -> some View {
        let centre = layout.rect.width / 2
        return ZStack(alignment: .top) {
            if let l = layout.leadingSlot, let t = layout.trailingSlot {
                model.compactLeading
                    .fixedSize().readSize { model.leadingSize = $0 }
                    .id(model.contentEpoch)
                    .frame(width: l.width, height: l.height, alignment: .center)
                    .offset(x: l.midX - centre, y: l.minY)
                    .islandContentVisibility(model.state == .compact, configuration: model.configuration)
                model.compactTrailing
                    .fixedSize().readSize { model.trailingSize = $0 }
                    .id(model.contentEpoch)
                    .frame(width: t.width, height: t.height, alignment: .center)
                    .offset(x: t.midX - centre, y: t.minY)
                    .islandContentVisibility(model.state == .compact, configuration: model.configuration)
            }
        }
    }

    /// The top-centred overlay keeps its anchor as the content is first measured.
    @ViewBuilder
    private func expandedContent(scale: CGFloat, pullScale: CGFloat) -> some View {
        if let content = layout.contentRect {
            let config = model.configuration
            model.expandedContent
                .fixedSize().readSize { model.contentSize = $0 }
                .id(model.contentEpoch)
                .scaleEffect(x: scale, y: scale * pullScale, anchor: .top)
                .blur(radius: model.contentBlur)
                .offset(y: content.minY)
                .islandContentVisibility(model.state == .expanded, configuration: config,
                                         outgoing: model.contentBlur > 0 ? .easeOut(duration: 0.16) : nil)
        }
    }

    private func backgroundStyle(_ background: IslandBackground) -> AnyShapeStyle {
        switch background {
        case .black: AnyShapeStyle(Color.black)
        case .color(let color): AnyShapeStyle(color)
        case .material: AnyShapeStyle(.ultraThinMaterial)
        }
    }

    @ViewBuilder
    private func hoverHighlight(_ config: IslandConfiguration, shape: IslandShape) -> some View {
        if config.hoverBehavior.contains(.highlight), model.isHovering {
            shape.fill(Color.white.opacity(0.08))
        }
    }
}

private extension View {
    @ViewBuilder
    func islandContentVisibility(_ visible: Bool, configuration: IslandConfiguration,
                                 outgoing: Animation? = nil) -> some View {
        if let fade = configuration.contentFade {
            animation(visible ? fade.incoming : outgoing ?? fade.outgoing) {
                $0.opacity(visible ? 1 : 0)
            }
        } else {
            opacity(visible ? 1 : 0)
        }
    }

    func islandShadow(_ shadow: IslandShadow) -> some View {
        let style: (radius: CGFloat, opacity: Double) = switch shadow {
        case .none: (0, 0)
        case .soft(let radius, let opacity): (radius, opacity)
        }
        return self.shadow(color: .black.opacity(style.opacity), radius: style.radius)
    }
}
