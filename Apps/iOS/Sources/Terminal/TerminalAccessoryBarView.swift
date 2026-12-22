import SwiftUI
import UIKit

struct TerminalAccessoryBarView: View {
    let keys: [TerminalAccessoryKey]
    @Binding var collapsed: Bool
    let ctrlState: ModifierLatchState
    let altState: ModifierLatchState
    let isDarkTheme: Bool
    let onTapKey: (TerminalAccessoryKey) -> Void
    let onDoubleTapCtrl: () -> Void

    private let feedback = UIImpactFeedbackGenerator(style: .light)

    var body: some View {
        if collapsed {
            HStack {
                Spacer()
                Button {
                    feedback.impactOccurred()
                    withAnimation(.spring(response: 0.25)) {
                        collapsed = false
                    }
                } label: {
                    Label("Keys", systemImage: "keyboard")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .accessibilityLabel("Expand terminal keyboard toolbar")
                .padding(.trailing, 12)
                .padding(.bottom, 6)
            }
        } else {
            HStack(spacing: 6) {
                Button {
                    feedback.impactOccurred()
                    withAnimation(.spring(response: 0.25)) {
                        collapsed = true
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 34)
                }
                .accessibilityLabel("Collapse terminal keyboard toolbar")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(keys) { key in
                            keyButton(key)
                        }
                    }
                    .padding(.vertical, 5)
                    .padding(.trailing, 8)
                }
            }
            .padding(.leading, 4)
            .background(isDarkTheme ? Color(white: 0.12).opacity(0.96) : Color(white: 0.94).opacity(0.96))
            .overlay(alignment: .top) {
                Divider()
            }
        }
    }

    @ViewBuilder
    private func keyButton(_ key: TerminalAccessoryKey) -> some View {
        let isActive = (key == .ctrl && ctrlState != .off) || (key == .alt && altState != .off)
        let isLocked = (key == .ctrl && ctrlState == .locked) || (key == .alt && altState == .locked)

        let buttonLabel = HStack(spacing: 3) {
            if let icon = key.systemImage {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
            } else {
                Text(key.label)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
            }
            if isLocked {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .padding(.horizontal, key.systemImage != nil ? 10 : 11)
        .frame(minWidth: 36, minHeight: 34)
        .foregroundStyle(isActive ? Color.white : (isDarkTheme ? Color.white : Color.primary))
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    isLocked ? Color.accentColor :
                    isActive ? Color.accentColor.opacity(0.78) :
                    (isDarkTheme ? Color(white: 0.22) : Color.white)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isDarkTheme ? Color.white.opacity(0.1) : Color.black.opacity(0.08), lineWidth: 0.5)
        )

        if key == .ctrl {
            buttonLabel
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    feedback.impactOccurred()
                    onDoubleTapCtrl()
                }
                .onTapGesture(count: 1) {
                    feedback.impactOccurred()
                    onTapKey(.ctrl)
                }
                .accessibilityLabel(key.accessibilityName)
                .accessibilityAddTraits(.isButton)
        } else {
            Button {
                feedback.impactOccurred()
                onTapKey(key)
            } label: {
                buttonLabel
            }
            .buttonStyle(.plain)
            .accessibilityLabel(key.accessibilityName)
        }
    }
}
