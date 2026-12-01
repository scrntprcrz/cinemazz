import SwiftUI

enum TVTheme {
    static let background = Color.black
    static let panel = Color(white: 0.105)
    static let inset: CGFloat = 42
    static let muted = Color(white: 0.75)
}

struct TVButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        FocusAppearance(configuration: configuration, selected: selected)
    }

    private struct FocusAppearance: View {
        let configuration: Configuration
        let selected: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .foregroundStyle(focused ? Color.black : Color.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 12)
                .frame(minHeight: 55)
                .background(focused ? Color.white : Color(white: selected ? 0.26 : 0.14), in: RoundedRectangle(cornerRadius: 13))
                .overlay {
                    if selected && !focused {
                        RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.7), lineWidth: 2)
                    }
                }
                .opacity(enabled ? 1 : 0.48)
                .scaleEffect(configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.16), value: focused)
        }
    }
}

/// tvOS doesn't expose Slider. Left/right adjust a focusable thumb, and up/down move between rows.
struct TVRangeControl: View {
    let label: String
    let value: Double
    let limits: ClosedRange<Double>
    var available: Double? = nil
    let step: Double
    var deferred = false
    let formatted: (Double) -> String
    let setValue: (Double) -> Void
    @FocusState private var focused: Bool
    @State private var draft: Double?
    @State private var pending: Task<Void, Never>?

    private var shown: Double { draft ?? value }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(label).font(.callout.weight(.semibold))
                Spacer()
                Text(formatted(shown)).font(.callout.monospacedDigit()).foregroundStyle(.white)
            }
            GeometryReader { geometry in
                let width = max(1, geometry.size.width - 24)
                let fraction = portion(shown)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.27)).frame(width: width, height: 8)
                    if let available {
                        Capsule().fill(.white.opacity(0.45)).frame(width: width * portion(available), height: 8)
                    }
                    Capsule().fill(.white).frame(width: width * fraction, height: 8)
                    Circle().fill(.white)
                        .overlay { Circle().strokeBorder(.black.opacity(0.5), lineWidth: 2) }
                        .frame(width: focused ? 27 : 20, height: focused ? 27 : 20)
                        .offset(x: width * fraction - (focused ? 13.5 : 10))
                }
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 27)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(focused ? Color(white: 0.19) : Color(white: 0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay { if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 3) } }
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            if direction == .left { change(-step) }
            else if direction == .right { change(step) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(formatted(shown))
        .onDisappear { pending?.cancel() }
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(step)
            case .decrement: change(-step)
            @unknown default: break
            }
        }
    }

    private func portion(_ value: Double) -> Double {
        let range = max(0.001, limits.upperBound - limits.lowerBound)
        guard value.isFinite else { return 0 }
        return max(0, min(1, (value - limits.lowerBound) / range))
    }

    private func change(_ delta: Double) {
        let highest = max(limits.lowerBound, min(limits.upperBound, available ?? limits.upperBound))
        let next = min(highest, max(limits.lowerBound, shown + delta))
        guard next != shown, next.isFinite else { return }
        if deferred {
            draft = next
            pending?.cancel()
            pending = Task {
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled else { return }
                setValue(next)
                try? await Task.sleep(for: .milliseconds(900))
                if !Task.isCancelled { draft = nil }
            }
        } else {
            setValue(next)
        }
    }
}
