import SwiftUI

/// The little gear that sits on the camera's corner.
struct CameraGearButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Color.black.opacity(0.72), in: Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(width: 28, height: 28)
        .accessibilityLabel("Camera settings")
    }
}

/// Style and shape of the camera, opened from the gear. (Size is the corner handle.)
struct CameraSettingsView: View {
    @ObservedObject var state: AppState
    let close: () -> Void

    private var plain: Bool { state.bubbleStyle == .plain }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Camera").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close camera settings")
            }

            heading("Style")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(BubbleStyle.allCases, id: \.self) { style in
                    chip(style.shortLabel, selected: state.bubbleStyle == style) { state.bubbleStyle = style }
                }
            }

            heading("Shape")
            HStack(spacing: 6) {
                ForEach(BubbleShape.allCases, id: \.self) { shape in
                    chip(shape.shortLabel, selected: plain && state.bubbleShape == shape) { state.bubbleShape = shape }
                }
            }
            .disabled(!plain)
            .opacity(plain ? 1 : 0.4)

            HStack(spacing: 6) {
                chip("Border", selected: plain && state.bubbleBorder) { state.bubbleBorder.toggle() }
                    .disabled(!plain)
                    .opacity(plain ? 1 : 0.4)
                chip("Mirror", selected: state.bubbleMirror) { state.bubbleMirror.toggle() }
            }
            .padding(.top, 4)
        }
        .padding(14)
        .frame(width: 240)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.25), lineWidth: 1))
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 2)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .foregroundStyle(selected ? Color.white : Color.primary)
                .background(selected ? Color.accentColor : Color.primary.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

extension BubbleStyle {
    var shortLabel: String {
        switch self {
        case .plain: return "Plain"
        case .window: return "Retro Window"
        case .instant: return "Instant Photo"
        case .neon: return "Neon Ring"
        }
    }
}

extension BubbleShape {
    var shortLabel: String {
        switch self {
        case .circle: return "Circle"
        case .rounded: return "Rounded"
        case .square: return "Square"
        }
    }
}
