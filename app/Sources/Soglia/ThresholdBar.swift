import AppKit
import SogliaKit
import SwiftUI

/// The charge limit as a place on the battery: the fill is the current level,
/// the hatched stretch is what macOS will not charge, and the marker is the
/// limit, dragged or moved with the arrow keys in steps of 5.
struct ThresholdBar: View {
    let percent: Int?
    let limit: Int
    let state: ChargeState
    @Binding var dragLimit: Int?
    let onCommit: (Int) -> Void

    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let step = 5
    private static let range = ChargeSettings.limitRange
    private static let barHeight: CGFloat = 30
    private static let bubbleHeight: CGFloat = 26
    private static let ticks = [0, 20, 40, 60, 80, 100]

    private var shownLimit: Int { dragLimit ?? limit }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .topLeading) {
                bubble
                    .position(x: clampedX(for: shownLimit, width: width, margin: 44), y: Self.bubbleHeight / 2)

                bar(width: width)
                    .frame(width: width, height: Self.barHeight)
                    .offset(y: Self.bubbleHeight + 8)

                marker
                    .position(x: x(for: shownLimit, width: width), y: Self.bubbleHeight + 8 + Self.barHeight / 2)

                ForEach(Self.ticks, id: \.self) { tick in
                    Text("\(tick)")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .position(x: clampedX(for: tick, width: width, margin: 8), y: Self.bubbleHeight + 8 + Self.barHeight + 12)
                }
            }
            .contentShape(Rectangle())
            .gesture(drag(width: width))
        }
        .frame(height: Self.bubbleHeight + 8 + Self.barHeight + 20)
        .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.18), value: percent)
        .animation(reduceMotion || dragLimit != nil ? nil : .spring(duration: 0.35, bounce: 0.25), value: shownLimit)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { nudge(-Self.step) }
        .onKeyPress(.rightArrow) { nudge(Self.step) }
        .onKeyPress(.downArrow) { nudge(-Self.step) }
        .onKeyPress(.upArrow) { nudge(Self.step) }
        .accessibilityElement()
        .accessibilityLabel("Limite di carica")
        .accessibilityValue(shownLimit >= 100 ? "Nessun limite" : "\(shownLimit) per cento")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: _ = nudge(Self.step)
            case .decrement: _ = nudge(-Self.step)
            @unknown default: break
            }
        }
    }

    private var bubble: some View {
        Text(shownLimit >= 100 ? "Nessun limite" : "Limite \(shownLimit)%")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .contentTransition(.numericText(value: Double(shownLimit)))
            .padding(.horizontal, 9)
            .frame(height: Self.bubbleHeight - 4)
            .background(Capsule().fill(dragLimit != nil || focused ? Color.accentColor : Color(nsColor: .controlColor)))
            .foregroundStyle(dragLimit != nil || focused ? Color.white : Color.primary)
            .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor), lineWidth: dragLimit != nil || focused ? 0 : 1))
            .fixedSize()
    }

    private var marker: some View {
        Capsule()
            .fill(Color(nsColor: .controlColor))
            .frame(width: 6, height: Self.barHeight + 12)
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
            .scaleEffect(dragLimit != nil ? 1.15 : 1)
    }

    private func bar(width: CGFloat) -> some View {
        let fillWidth = percent.map { width * CGFloat(min(max($0, 0), 100)) / 100 } ?? 0
        let limitX = x(for: shownLimit, width: width)
        return ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07))
            Rectangle()
                .fill(Labels.color(state).gradient)
                .frame(width: fillWidth)
            Canvas { context, size in
                guard limitX < size.width else { return }
                let area = CGRect(x: limitX, y: 0, width: size.width - limitX, height: size.height)
                context.clip(to: Path(area))
                var stripes = Path()
                var position = limitX - size.height
                while position < size.width {
                    stripes.move(to: CGPoint(x: position, y: size.height))
                    stripes.addLine(to: CGPoint(x: position + size.height, y: 0))
                    position += 7
                }
                context.stroke(stripes, with: .color(.primary.opacity(0.16)), lineWidth: 1.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor)))
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let next = snapped(value.location.x / max(width, 1) * 100)
                if next != dragLimit {
                    if next % 10 == 0 || next == Self.range.lowerBound {
                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                    }
                    dragLimit = next
                }
            }
            .onEnded { _ in
                if let dragLimit, dragLimit != limit {
                    onCommit(dragLimit)
                }
                dragLimit = nil
            }
    }

    private func nudge(_ delta: Int) -> KeyPress.Result {
        let next = min(max(limit + delta, Self.range.lowerBound), Self.range.upperBound)
        guard next != limit else { return .handled }
        onCommit(next)
        return .handled
    }

    private func snapped(_ raw: CGFloat) -> Int {
        let stepped = Int((raw / CGFloat(Self.step)).rounded()) * Self.step
        return min(max(stepped, Self.range.lowerBound), Self.range.upperBound)
    }

    private func x(for value: Int, width: CGFloat) -> CGFloat {
        width * CGFloat(value) / 100
    }

    private func clampedX(for value: Int, width: CGFloat, margin: CGFloat) -> CGFloat {
        min(max(x(for: value, width: width), margin), width - margin)
    }
}
