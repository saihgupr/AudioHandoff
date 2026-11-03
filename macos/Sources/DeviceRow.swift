import SwiftUI
import AppKit

/// Single ecosystem device row: 30px icon well, identity + headphone + playback badge,
/// per-row CTA bound to connectingDeviceId. Full-row tap = 1-click handoff.
struct EcosystemRowView: View {
    let dev: EcosystemDevice
    @ObservedObject var viewModel: MenubarViewModel

    @State private var isHovered: Bool = false
    @State private var isPressed: Bool = false

    private var isStale: Bool { viewModel.isStaleDevice(dev) }
    private var isConnecting: Bool { viewModel.isConnectingRow(dev) }
    private var isHolding: Bool { dev.hasHeadphones }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(iconBackground)
                    .frame(width: 30, height: 30)

                Image(systemName: dev.iconName)
                    .font(.system(size: 15))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(iconForeground)
                    .ahPulse(dev.isPlaying && !isStale)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(dev.name)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if dev.isLocal {
                        Text("THIS MAC")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }

                    if !dev.isLocal {
                        Spacer(minLength: 4)
                        Text(dev.relativeTime)
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 4) {
                    Circle()
                        .fill(dev.hasHeadphones ? Color.green : Color.secondary.opacity(0.5))
                        .frame(width: 6, height: 6)
                    Text(dev.headphoneDisplayName)
                        .font(.system(size: 11, weight: dev.hasHeadphones ? .medium : .regular))
                        .foregroundStyle(dev.hasHeadphones ? .primary : .secondary)
                        .lineLimit(1)
                }

                playbackBadge
            }

            Spacer(minLength: 4)

            actionControl
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(rowBorder, lineWidth: 0.8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .opacity(isStale ? 0.4 : 1)
        .scaleEffect(isPressed ? 0.98 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onHover { hovering in
            isHovered = hovering
            if hovering {
                if !isStale && !isConnecting { NSCursor.pointingHand.set() }
            } else {
                NSCursor.arrow.set()
            }
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    if !isStale && !isConnecting { isPressed = true }
                }
                .onEnded { _ in isPressed = false }
        )
        .onTapGesture {
            guard !isStale, !isConnecting else { return }
            viewModel.handleDeviceAction(for: dev)
        }
        .contextMenu {
            Button("Copy Address") { viewModel.copyAddress(for: dev) }
            Button("Reveal in Bluetooth Settings") { viewModel.openBluetoothSettings() }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: dev.hasHeadphones)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: dev.playbackState)
        .animation(.easeOut(duration: 0.12), value: isPressed)
    }

    // MARK: - Badge + CTA

    @ViewBuilder
    private var playbackBadge: some View {
        HStack(spacing: 4) {
            switch dev.playbackState {
            case .playing:
                Image(systemName: "waveform")
                    .font(.system(size: 8, weight: .bold))
                Text(dev.playbackSummary.uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .lineLimit(1)
            case .paused:
                Image(systemName: "pause.fill")
                    .font(.system(size: 7.5, weight: .bold))
                Text(dev.playbackSummary.uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .lineLimit(1)
            case .stopped, .idle:
                Circle()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 4, height: 4)
                Text("IDLE")
                    .font(.system(size: 8, weight: .medium))
            }
        }
        .padding(.horizontal, 4.5)
        .padding(.vertical, 1.5)
        .background(playbackBadgeBg)
        .foregroundStyle(playbackBadgeFg)
        .clipShape(Capsule())
    }

    @ViewBuilder
    private var actionControl: some View {
        if isConnecting {
            ProgressView()
                .scaleEffect(0.6)
                .frame(width: 24, height: 24)
        } else if isStale {
            EmptyView()
        } else if dev.hasHeadphones {
            Button {
                viewModel.disconnectHeadphones(for: dev)
            } label: {
                Text("Disconnect")
                    .font(.system(size: 11, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Disconnect headphones from \(dev.name)")
        } else {
            Button {
                viewModel.connectHeadphones(for: dev)
            } label: {
                Text("Transfer Here")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Hand headphones off to \(dev.name)")
        }
    }

    // MARK: - Color tokens

    private var rowBackground: Color {
        if isStale { return Color.primary.opacity(0.03) }
        if dev.isPlaying { return Color.green.opacity(isHovered ? 0.12 : 0.08) }
        if isHolding { return Color.accentColor.opacity(isHovered ? 0.09 : 0.05) }
        return isHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03)
    }

    private var rowBorder: Color {
        if dev.isPlaying { return Color.green.opacity(0.25) }
        if isHolding { return Color.accentColor.opacity(0.2) }
        return Color.primary.opacity(0.08)
    }

    private var iconBackground: Color {
        if dev.isPlaying { return Color.green.opacity(0.2) }
        if isHolding { return Color.accentColor.opacity(0.18) }
        return Color.primary.opacity(0.07)
    }

    private var iconForeground: Color {
        if dev.isPlaying { return Color.green }
        if isHolding { return Color.accentColor }
        return Color.secondary
    }

    private var playbackBadgeBg: Color {
        switch dev.playbackState {
        case .playing: return Color.green.opacity(0.18)
        case .paused: return Color.orange.opacity(0.18)
        case .stopped, .idle: return Color.primary.opacity(0.06)
        }
    }

    private var playbackBadgeFg: Color {
        switch dev.playbackState {
        case .playing: return Color.green
        case .paused: return Color.orange
        case .stopped, .idle: return Color.secondary
        }
    }
}
