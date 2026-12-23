import AppKit
import ListenerCore
import QuartzCore
import SwiftUI

// The things in the window that move on their own, the recording light, the bars for who
// is speaking and the answer placeholder's shimmer, are Core Animation layers rather than
// SwiftUI animations. Core Animation runs them in the render server, so a call that lasts
// an hour costs the main thread nothing per frame. They stop while the window is hidden or
// covered, and stay still with Reduce Motion.

/// The recording light, with a halo that keeps expanding from it.
struct ListeningPulse: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> PulseView {
        PulseView()
    }

    func updateNSView(_ view: PulseView, context: Context) {
        view.reduceMotion = reduceMotion
    }
}

/// Who is speaking right now, as a call's picture has them: the user above the line, the
/// other side below it. A silent "Them" shows before anyone wonders why there are no words.
struct HearingBars: NSViewRepresentable {
    let hearing: Set<Speaker>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> HearingView {
        HearingView()
    }

    func updateNSView(_ view: HearingView, context: Context) {
        view.reduceMotion = reduceMotion
        view.hearing = hearing
    }
}

/// Three rounded bars with a highlight sweeping across them, while an answer has no
/// words yet.
struct ShimmerBars: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeNSView(context: Context) -> ShimmerView {
        ShimmerView()
    }

    func updateNSView(_ view: ShimmerView, context: Context) {
        view.reduceMotion = reduceMotion
    }
}

/// A layer-backed view whose repeating animation runs only while its window is on
/// screen and Reduce Motion is off.
class OcclusionAwareLayerView: NSView {
    var reduceMotion = false {
        didSet {
            if reduceMotion != oldValue {
                updateAnimation()
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var isFlipped: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        if let window {
            center.removeObserver(self, name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        if let newWindow {
            center.addObserver(
                self, selector: #selector(occlusionChanged), name: NSWindow.didChangeOcclusionStateNotification,
                object: newWindow)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateColors()
        updateAnimation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layoutLayers()
        CATransaction.commit()
    }

    @objc private func occlusionChanged(_ notification: Notification) {
        updateAnimation()
    }

    private func updateAnimation() {
        let visible = window?.occlusionState.contains(.visible) ?? false
        setAnimating(visible && !reduceMotion)
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            applyColors(dark: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        }
    }

    func layoutLayers() {}
    func applyColors(dark: Bool) {}
    func setAnimating(_ animating: Bool) {}
}

final class PulseView: OcclusionAwareLayerView {
    private let halo = CALayer()
    private let dot = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.addSublayer(halo)
        layer?.addSublayer(dot)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutLayers() {
        let size: CGFloat = 8
        let rect = CGRect(x: bounds.midX - size / 2, y: bounds.midY - size / 2, width: size, height: size)
        for circle in [halo, dot] {
            circle.frame = rect
            circle.cornerRadius = size / 2
        }
    }

    override func applyColors(dark: Bool) {
        halo.backgroundColor = NSColor(Theme.recording).cgColor
        dot.backgroundColor = NSColor(Theme.recording).cgColor
    }

    override func setAnimating(_ animating: Bool) {
        halo.removeAnimation(forKey: "pulse")
        guard animating else {
            // A still ring keeps the dot recognisable as the recording light.
            halo.opacity = 0.25
            halo.transform = CATransform3DMakeScale(1.75, 1.75, 1)
            return
        }
        halo.opacity = 0
        halo.transform = CATransform3DIdentity
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = 2.4
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.45
        fade.toValue = 0
        let pulse = CAAnimationGroup()
        pulse.animations = [grow, fade]
        pulse.duration = 1.6
        pulse.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pulse.repeatCount = .infinity
        halo.add(pulse, forKey: "pulse")
    }
}

final class HearingView: OcclusionAwareLayerView {
    private static let reaches: [CGFloat] = [0.55, 0.9, 0.7, 1, 0.6, 0.8]
    private static let barWidth: CGFloat = 2
    private static let step: CGFloat = 4

    private let bars: [Speaker: [CALayer]]
    private var isAnimating = false

    var hearing: Set<Speaker> = [] {
        didSet {
            for speaker in hearing.symmetricDifference(oldValue) {
                animate(speaker)
            }
        }
    }

    override init(frame frameRect: NSRect) {
        bars = Dictionary(uniqueKeysWithValues: Speaker.allCases.map { ($0, Self.reaches.map { _ in CALayer() }) })
        super.init(frame: frameRect)
        for (speaker, bars) in bars {
            for bar in bars {
                // Each bar grows away from the line between the two sides.
                bar.anchorPoint = CGPoint(x: 0.5, y: speaker == .me ? 1 : 0)
                bar.cornerRadius = Self.barWidth / 2
                layer?.addSublayer(bar)
            }
            animate(speaker)
        }
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutLayers() {
        for (speaker, bars) in bars {
            for (index, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: Self.barWidth, height: bounds.midY - 1)
                bar.position = CGPoint(
                    x: CGFloat(index) * Self.step + Self.barWidth / 2, y: bounds.midY + (speaker == .me ? -1 : 1))
            }
        }
    }

    override func applyColors(dark: Bool) {
        for (speaker, bars) in bars {
            let color = NSColor(speaker == .me ? Theme.accent : Theme.secondaryText).cgColor
            for bar in bars {
                bar.backgroundColor = color
            }
        }
    }

    override func setAnimating(_ animating: Bool) {
        isAnimating = animating
        Speaker.allCases.forEach(animate)
    }

    /// Speech keeps the bars moving at slightly different speeds; quiet leaves a row of dots.
    private func animate(_ speaker: Speaker) {
        let isHeard = hearing.contains(speaker)
        for (index, bar) in (bars[speaker] ?? []).enumerated() {
            let reach = Self.reaches[speaker == .me ? index : Self.reaches.count - 1 - index]
            bar.removeAnimation(forKey: "speech")
            bar.transform = CATransform3DMakeScale(1, isHeard ? reach : 0.22, 1)
            guard isHeard, isAnimating else {
                continue
            }
            let move = CABasicAnimation(keyPath: "transform.scale.y")
            move.fromValue = reach
            move.toValue = 0.3
            move.duration = 0.24 + 0.04 * Double((index * 5) % 7)
            move.autoreverses = true
            move.repeatCount = .infinity
            move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            bar.add(move, forKey: "speech")
        }
    }
}

final class ShimmerView: OcclusionAwareLayerView {
    private static let widths: [CGFloat] = [0.94, 1, 0.58]
    private static let barHeight: CGFloat = 12
    private static let barGap: CGFloat = 10

    private let bars = ShimmerView.widths.map { _ in CALayer() }
    private let shine = CAGradientLayer()
    private let shineMask = CAShapeLayer()

    static var height: CGFloat {
        CGFloat(widths.count) * barHeight + CGFloat(widths.count - 1) * barGap
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        for bar in bars {
            bar.cornerRadius = Self.barHeight / 2
            layer?.addSublayer(bar)
        }
        shine.startPoint = CGPoint(x: 0, y: 0.5)
        shine.endPoint = CGPoint(x: 1, y: 0.5)
        shine.locations = [0, 0.15, 0.3]
        shine.mask = shineMask
        layer?.addSublayer(shine)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutLayers() {
        let path = CGMutablePath()
        for (index, bar) in bars.enumerated() {
            let y = CGFloat(index) * (Self.barHeight + Self.barGap)
            let rect = CGRect(x: 0, y: y, width: bounds.width * Self.widths[index], height: Self.barHeight)
            bar.frame = rect
            path.addRoundedRect(in: rect, cornerWidth: Self.barHeight / 2, cornerHeight: Self.barHeight / 2)
        }
        shine.frame = bounds
        shineMask.frame = bounds
        shineMask.path = path
    }

    override func applyColors(dark: Bool) {
        let bar = dark ? NSColor(white: 1, alpha: 0.1) : NSColor(white: 0, alpha: 0.07)
        let highlight = dark ? NSColor(white: 1, alpha: 0.14) : NSColor(white: 1, alpha: 0.75)
        for layer in bars {
            layer.backgroundColor = bar.cgColor
        }
        shine.colors = [NSColor.clear.cgColor, highlight.cgColor, NSColor.clear.cgColor]
    }

    override func setAnimating(_ animating: Bool) {
        shine.removeAnimation(forKey: "sweep")
        shine.isHidden = !animating
        guard animating else {
            return
        }
        let sweep = CABasicAnimation(keyPath: "locations")
        sweep.fromValue = [-0.3, -0.15, 0]
        sweep.toValue = [1, 1.15, 1.3]
        sweep.duration = 1.3
        sweep.repeatCount = .infinity
        shine.add(sweep, forKey: "sweep")
    }
}
