import SwiftUI
import AppKit

// MARK: - Shared bits

/// Maps the view-model tint key onto SwiftUI colors.
func menuTintColor(_ tint: MenubarViewModel.MenuBarTint) -> Color {
    switch tint {
    case .automatic: return .primary
    case .secondary: return .secondary
    case .accent: return .accentColor
    case .green: return .green
    case .orange: return .orange
    case .red: return .red
    }
}

extension View {
    /// Pulses the symbol on macOS 14+, renders statically on macOS 13.
    @ViewBuilder
    func ahPulse(_ active: Bool) -> some View {
        if active {
            if #available(macOS 14, *) {
                self.symbolEffect(.pulse)
            } else {
                self
            }
        } else {
            self
        }
    }
}

// MARK: - Now Playing Hero

/// Tier-1 Active Stream hero — ALWAYS visible at the top of the popover.
/// - Local playing/holding: current track/app/route + Transfer/Disconnect CTA.
/// - Idle but a peer holds/plays: peer holder state with takeover CTA.
/// - Fully idle: compact "Ready — no active stream" placeholder (64pt stable).
struct NowPlayingHero: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        Group {
            switch viewModel.heroState {
            case .localActive:
                localActiveContent
            case .peerHolding:
                peerHoldingContent
            case .idle:
                idleContent
            }
        }
        .padding(8)
        .frame(minHeight: 64)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            viewModel.performHeroPrimaryAction()
        }
        .onHover { hovering in
            if hovering {
                if viewModel.heroState != .idle { NSCursor.pointingHand.set() }
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: viewModel.isPlaying)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: viewModel.heroStateHash)
    }

    // MARK: Local active

    private var localActiveContent: some View {
        let local = viewModel.localEcosystemDevice
        let connecting = viewModel.isLocalRowConnecting

        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 40, height: 40)

                Image(systemName: viewModel.isPlaying ? "waveform" : "headphones")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.accentColor)
                    .ahPulse(viewModel.isPlaying)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(viewModel.currentTrackTitle.isEmpty ? "Ready to listen" : viewModel.currentTrackTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text("\(viewModel.currentAppName.isEmpty ? "Media" : viewModel.currentAppName) • \(viewModel.heroOutputRoute)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if connecting {
                ProgressView()
                    .scaleEffect(0.7)
                    .frame(width: 24, height: 24)
            } else if let local {
                if local.hasHeadphones {
                    Button {
                        viewModel.disconnectHeadphones(for: local)
                    } label: {
                        Text(viewModel.heroPrimaryTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        viewModel.connectHeadphones(for: local)
                    } label: {
                        Text(viewModel.heroPrimaryTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: Peer holding

    private var peerHoldingContent: some View {
        let holder = viewModel.heroPeerHolder
        let connecting = viewModel.isLocalRowConnecting
        let isPlaying = holder?.isPlaying ?? false

        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.orange.opacity(0.14))
                    .frame(width: 40, height: 40)

                Image(systemName: isPlaying ? "waveform" : "headphones")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.orange)
                    .ahPulse(isPlaying)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(holder.map { "\($0.name) holds audio" } ?? "Peer holds audio")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(holderPeerSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                holderBadge(isPlaying: isPlaying)
            }

            Spacer(minLength: 4)

            if connecting {
                ProgressView()
                    .scaleEffect(0.7)
                    .frame(width: 24, height: 24)
            } else {
                Button {
                    if let local = viewModel.localEcosystemDevice {
                        viewModel.connectHeadphones(for: local)
                    }
                } label: {
                    Text("Transfer Here")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Take over audio on this Mac")
            }
        }
    }

    private var holderPeerSubtitle: String {
        guard let holder = viewModel.heroPeerHolder else { return "Mac Speakers" }
        var parts: [String] = []
        if let hp = holder.headphoneName, !hp.isEmpty { parts.append(hp) }
        if let app = holder.playbackApp, !app.isEmpty { parts.append(app) }
        if parts.isEmpty { parts.append("Mac Speakers") }
        return parts.joined(separator: " • ")
    }

    private func holderBadge(isPlaying: Bool) -> some View {
        HStack(spacing: 4) {
            if isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 8, weight: .bold))
                Text("PLAYING")
                    .font(.system(size: 8, weight: .bold))
            } else {
                Image(systemName: "headphones")
                    .font(.system(size: 8, weight: .bold))
                Text("HOLDING")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .padding(.horizontal, 4.5)
        .padding(.vertical, 1.5)
        .background((isPlaying ? Color.green : Color.orange).opacity(0.18))
        .foregroundStyle(isPlaying ? Color.green : Color.orange)
        .clipShape(Capsule())
    }

    // MARK: Idle

    private var idleContent: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 40, height: 40)

                Image(systemName: "headphones")
                    .font(.system(size: 18))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Color.secondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Ready — no active stream")
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text("Mac Speakers")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
            } label: {
                Text("Transfer Here")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(true)
        }
    }
}

// MARK: - Inline Banner

/// Sleek inline recovery card: defend / busy / error / permission / offline.
struct BannerCard: View {
    let banner: MenubarViewModel.BannerModel
    @ObservedObject var viewModel: MenubarViewModel

    private var tint: Color {
        switch banner.kind {
        case .defend: return .accentColor
        case .busy: return .orange
        case .error: return .red
        case .permission: return .orange
        case .offline: return .secondary
        }
    }

    private var icon: String {
        switch banner.kind {
        case .defend: return "shield.lefthalf.filled"
        case .busy: return "hourglass"
        case .error: return "exclamationmark.triangle.fill"
        case .permission: return "lock.shield"
        case .offline: return "wifi.slash"
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(banner.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                Text(banner.message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button(banner.fixTitle) {
                if banner.key == "no-hp" {
                    viewModel.requestExpandSettings()
                } else if banner.kind == .busy {
                    // Rescan + retry: refresh peers, then take over locally if possible.
                    viewModel.rescanPeers()
                    if let local = viewModel.localEcosystemDevice {
                        viewModel.connectHeadphones(for: local)
                    }
                } else {
                    viewModel.performBannerFix(banner)
                }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Button {
                viewModel.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(tint.opacity(0.25), lineWidth: 0.8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
    }
}

// MARK: - Headphones Managed Editor

/// Paired-device editor: connected dot, managed check, connect/disconnect icon button.
/// Renders standalone ("HEADPHONES") or folded inside Tier 3 ("PAIRED • MANAGED").
struct HeadphonesSection: View {
    @ObservedObject var viewModel: MenubarViewModel
    var title: String = "HEADPHONES"

    @State private var hoveredAddress: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(viewModel.devices.isEmpty ? "None paired" : "\(viewModel.managedHeadphoneCount) of \(viewModel.devices.count) managed")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            if viewModel.devices.isEmpty {
                Text("No paired headphones found.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 2)
            } else {
                VStack(spacing: 2) {
                    ForEach(viewModel.devices) { device in
                        headphoneRow(device)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func headphoneRow(_ device: DeviceRowModel) -> some View {
        let connecting = viewModel.isConnectingManagedRow(device)
        let isHovered = hoveredAddress == device.address

        HStack(spacing: 8) {
            Circle()
                .fill(device.isConnected ? Color.green : Color.secondary.opacity(0.35))
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 0) {
                Text(device.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if let peer = device.connectedPeerName {
                    Text("Held by \(peer)")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                } else {
                    Text(device.isConnected ? "Connected" : "Paired")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                viewModel.toggleManaged(device: device)
            } label: {
                Image(systemName: device.isManaged ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(device.isManaged ? Color.accentColor : Color.secondary.opacity(0.4))
                    .padding(2)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(device.isManaged ? "Managed — click to exclude from automatic switching" : "Not managed — click to include in automatic switching")

            if connecting {
                ProgressView()
                    .scaleEffect(0.55)
                    .frame(width: 22, height: 22)
            } else if device.isConnected {
                Button {
                    viewModel.disconnect(device: device)
                } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .padding(2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Disconnect \(device.name)")
            } else {
                Button {
                    viewModel.connect(device: device)
                } label: {
                    Image(systemName: "headphones")
                        .font(.system(size: 14))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .padding(2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Connect \(device.name)")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(headphoneWash(isConnected: device.isConnected, isHovered: isHovered))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(headphoneBorder(isConnected: device.isConnected), lineWidth: 0.8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .onHover { hovering in
            hoveredAddress = hovering ? device.address : nil
            if hovering {
                if !connecting { NSCursor.pointingHand.set() }
            } else {
                NSCursor.arrow.set()
            }
        }
        .onTapGesture {
            guard !connecting else { return }
            if device.isConnected {
                viewModel.disconnect(device: device)
            } else {
                viewModel.connect(device: device)
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: device.isConnected)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: isHovered)
    }

    private func headphoneWash(isConnected: Bool, isHovered: Bool) -> Color {
        if isConnected { return Color.green.opacity(isHovered ? 0.12 : 0.08) }
        if isHovered { return Color.primary.opacity(0.05) }
        return Color.primary.opacity(0.02)
    }

    private func headphoneBorder(isConnected: Bool) -> Color {
        if isConnected { return Color.green.opacity(0.25) }
        return Color.primary.opacity(0.08)
    }
}
