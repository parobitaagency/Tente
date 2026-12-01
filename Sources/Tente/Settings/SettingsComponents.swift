import SwiftUI

/// Warm, softly lit backdrop behind the settings window.
struct SettingsBackdrop: View {
    var body: some View {
        ZStack {
            Color(red: 0.14, green: 0.145, blue: 0.165)
            Circle().fill(Color(red: 0.55, green: 0.36, blue: 0.20)).frame(width: 620).blur(radius: 160)
                .offset(x: 260, y: -330).opacity(0.75)
            Circle().fill(Color(red: 0.20, green: 0.32, blue: 0.62)).frame(width: 520).blur(radius: 170)
                .offset(x: 360, y: 60).opacity(0.6)
            Circle().fill(Color(red: 0.50, green: 0.28, blue: 0.24)).frame(width: 600).blur(radius: 180)
                .offset(x: 160, y: 420).opacity(0.7)
        }
        .ignoresSafeArea()
    }
}

/// The blurred blue-grey art behind style pickers, drawn from shapes.
struct PickerArt: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.42, green: 0.55, blue: 0.66), Color(red: 0.12, green: 0.18, blue: 0.24)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            ForEach(0..<9, id: \.self) { i in
                Ellipse()
                    .fill(i % 2 == 0 ? Color(red: 0.75, green: 0.84, blue: 0.9).opacity(0.55) : Color(red: 0.08, green: 0.12, blue: 0.16).opacity(0.7))
                    .frame(width: 90 + CGFloat(i % 3) * 30, height: 60 + CGFloat(i % 4) * 14)
                    .offset(x: CGFloat(i * 73 % 420) - 200, y: CGFloat(i * 41 % 140) - 60)
                    .rotationEffect(.degrees(Double(i) * 23))
            }
        }
        .blur(radius: 16)
        .clipped()
    }
}

struct PageHeader: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 28, weight: .semibold))
            Text(title).font(.system(size: 34, weight: .bold))
        }
        .foregroundStyle(.white)
        .padding(.bottom, 10)
    }
}

struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white.opacity(0.45))
            .padding(.leading, 26)
            .padding(.top, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct Footnote: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.white.opacity(0.5))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 30)
    }
}

/// A rounded glass card holding rows separated by hairlines.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    if index > 0 {
                        Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 22)
                    }
                    subview
                }
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .fill(.white.opacity(0.055))
                .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.08)))
        }
    }
}

struct Row<Trailing: View>: View {
    let title: String
    var symbol: String?
    var badge: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 19)).frame(width: 26)
            }
            Text(title).font(.system(size: 17, weight: .medium))
            if let badge {
                Text(badge).font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.12)))
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 12)
            trailing
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 24)
        .frame(minHeight: 64)
    }
}

struct ToggleRow: View {
    let title: String
    var symbol: String?
    var badge: String?
    @Binding var isOn: Bool

    var body: some View {
        Row(title: title, symbol: symbol, badge: badge) {
            Toggle("", isOn: $isOn)
                .toggleStyle(.switch)
                .tint(Color(red: 0.2, green: 0.47, blue: 0.96))
                .controlSize(.large)
                .labelsHidden()
        }
    }
}

/// Two or three options in a capsule, like "Notch | Apple Style".
struct SegmentOption: Hashable {
    let value: String
    let label: String
    init(_ value: String, _ label: String) {
        self.value = value
        self.label = label
    }
}

struct SegmentRow: View {
    let title: String
    let options: [SegmentOption]
    @Binding var selection: String

    var body: some View {
        Row(title: title) {
            HStack(spacing: 0) {
                ForEach(options, id: \.value) { option in
                    Text(option.label)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(selection == option.value ? 0.95 : 0.55))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 9)
                        .background {
                            if selection == option.value {
                                Capsule().fill(.white.opacity(0.14))
                            }
                        }
                        .contentShape(Capsule())
                        .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = option.value } }
                }
            }
            .padding(4)
            .background(Capsule().fill(.white.opacity(0.06)).overlay(Capsule().strokeBorder(.white.opacity(0.08))))
        }
    }
}

struct SliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    let format: (Double) -> String

    var body: some View {
        Row(title: title) {
            HStack(spacing: 18) {
                Slider(value: $value, in: range, step: step)
                    .tint(.white)
                    .frame(width: 230)
                Text(format(value))
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 96)
                    .padding(.vertical, 8)
                    .background(Capsule().strokeBorder(.white.opacity(0.18)).background(Capsule().fill(.white.opacity(0.05))))
            }
        }
    }
}

/// A strip of visual options over soft art, with a dot under the chosen one.
struct StylePicker: View {
    struct Option: Identifiable {
        let id: String
        let title: String
        let preview: AnyView
    }

    var title: String?
    let options: [Option]
    @Binding var selection: String
    var height: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                Text(title).font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.92))
                    .padding(.leading, 24).padding(.top, 20)
            }
            ZStack {
                PickerArt()
                HStack(spacing: 0) {
                    ForEach(options) { option in
                        VStack(spacing: 12) {
                            Text(option.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white.opacity(selection == option.id ? 0.95 : 0.6))
                            option.preview.frame(height: 70)
                            Circle().fill(.white.opacity(selection == option.id ? 0.9 : 0)).frame(width: 6, height: 6)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = option.id } }
                    }
                }
                .padding(.vertical, 20)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 1.5))
            .padding(.horizontal, title == nil ? 0 : 12)
            .padding(.bottom, title == nil ? 0 : 12)
        }
        .background {
            if title != nil {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.white.opacity(0.055))
                    .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.08)))
            }
        }
    }
}
