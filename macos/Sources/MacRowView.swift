import SwiftUI
import AppKit

/// Section C row: one Control Center-style Mac target.
/// Media appears ONLY here (line 2). The whole row is the single transfer action.
struct MacRowView: View {
    let row: MenubarViewModel.MacRowData
    @ObservedObject var viewModel: MenubarViewModel

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(iconBackground)
                    .frame(width: 30, height: 30)

                Image(systemName: row.isPlaying ? "waveform" : "laptopcomputer")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(iconForeground)
                    .ahPulse(row.isPlaying)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(row.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)

                    if row.isLocal {
                        Text("This Mac")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }
                }

                Text(row.line2)
                    .font(.system(size: 11))
                    .foregroundStyle(row.isPlaying ? .primary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            if row.isConnecting {
                ProgressView()
                    .scaleEffect(0.6)
                    .frame(width: 24, height: 24)
            } else if row.isActiveRoute {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.green)
                    .help("Headphones are routed here")
            } else if isHovered {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(rowBorder, lineWidth: 0.8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .scaleEffect(isPressed ? 0.98 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                if !row.isConnecting { NSCursor.pointingHand.set() }
            } else {
                NSCursor.arrow.set()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !row.isConnecting { isPressed = true }
                }
                .onEnded { _ in isPressed = false }
        )
        .onTapGesture {
            guard !row.isConnecting else { return }
            viewModel.handleDeviceAction(for: row.device)
        }
        .contextMenu {
            Button("Copy Address") { viewModel.copyAddress(for: row.device) }
            Button("Reveal in Bluetooth Settings") { viewModel.openBluetoothSettings() }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: row.isActiveRoute)
        .animation(.easeOut(duration: 0.12), value: isPressed)
    }

    // MARK: - Subtle tints (no green washes, no chunky borders)

    private var rowFill: Color {
        if row.isActiveRoute { return Color.green.opacity(isHovered ? 0.10 : 0.06) }
        if row.isPlaying { return Color.primary.opacity(isHovered ? 0.06 : 0.03) }
        return isHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.02)
    }

    private var rowBorder: Color {
        if row.isActiveRoute { return Color.green.opacity(0.28) }
        return Color.primary.opacity(0.08)
    }

    private var iconBackground: Color {
        if row.isPlaying { return Color.green.opacity(0.18) }
        if row.isActiveRoute { return Color.green.opacity(0.12) }
        return Color.primary.opacity(0.07)
    }

    private var iconForeground: Color {
        if row.isPlaying || row.isActiveRoute { return Color.green }
        return Color.secondary
    }
}
