//
//  MenubarPopdownView.swift
//  AudioHandoff
//
//  380pt menu bar popover: header hero, now-playing hero, inline banners,
//  grouped device list, headphones editor, settings disclosure, footer.
//

import SwiftUI
import AppKit

public struct MenubarPopdownView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @State private var showSettings: Bool = false

    public init(viewModel: MenubarViewModel = .shared) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerHero

            // Tier 1: Active Stream hero — always visible, stable 64pt height.
            NowPlayingHero(viewModel: viewModel)
                .transition(.opacity.combined(with: .move(edge: .top)))

            if let banner = viewModel.bannerToShow {
                BannerCard(banner: banner, viewModel: viewModel)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            devicesSection

            settingsDisclosure

            Divider()
                .padding(.vertical, 1)

            footerBar
        }
        .padding(14)
        .frame(width: 380)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: viewModel.heroStateHash)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: viewModel.bannerToShow?.id)
        .onReceive(NotificationCenter.default.publisher(for: MenubarViewModel.expandSettingsNotification)) { _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                showSettings = true
            }
        }
    }

    // MARK: - Header Hero

    private var headerHero: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill(.ultraThinMaterial)
                    .frame(width: 28, height: 28)
                Circle()
                    .fill(menuTintColor(viewModel.menuBarTint).opacity(0.14))
                    .frame(width: 28, height: 28)
                Circle()
                    .strokeBorder(.white.opacity(0.12), lineWidth: 1)
                    .frame(width: 28, height: 28)

                Image(systemName: viewModel.menuBarIconName)
                    .font(.system(size: 14))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(menuTintColor(viewModel.menuBarTint))
                    .ahPulse(viewModel.isPlaying && viewModel.localConnectedHeadphone != nil)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("AudioHandoff")
                    .font(.system(size: 13, weight: .semibold))

                Text(viewModel.statusSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(viewModel.headerSubline)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { viewModel.isEnabled },
                set: { _ in viewModel.toggleEnabled() }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
    }

    // MARK: - Tier 2 + Tier 3

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    // Tier 2: Available / nearby — local + all non-stale peers in rank order.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("AVAILABLE • NEARBY")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Spacer()

                            Text(peerCountText)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }

                        VStack(spacing: 6) {
                            if let local = viewModel.localEcosystemDevice {
                                EcosystemRowView(dev: local, viewModel: viewModel)
                            }

                            ForEach(viewModel.availablePeers) { dev in
                                EcosystemRowView(dev: dev, viewModel: viewModel)
                            }
                        }
                    }

                    // Tier 3: Offline / recent — stale peers + managed headphones.
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("OFFLINE • RECENT")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)

                            Spacer()

                            Text(staleCountText)
                                .font(.system(size: 9))
                                .foregroundStyle(.tertiary)
                        }

                        VStack(spacing: 6) {
                            ForEach(viewModel.stalePeers) { dev in
                                EcosystemRowView(dev: dev, viewModel: viewModel)
                            }

                            if viewModel.stalePeers.isEmpty {
                                Text("No recent devices")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 2)
                            }
                        }

                        HeadphonesSection(viewModel: viewModel, title: "PAIRED • MANAGED")
                    }
                }
            }
            .frame(maxHeight: 300)
        }
    }

    private var peerCountText: String {
        let count = viewModel.sortedPeerDevices.count
        return count > 0 ? "\(count) mesh peer\(count == 1 ? "" : "s")" : "Local only"
    }

    private var staleCountText: String {
        let count = viewModel.stalePeers.count
        return count > 0 ? "\(count) recent" : "No stale"
    }

    // MARK: - Settings Disclosure

    private var settingsDisclosure: some View {
        DisclosureGroup(isExpanded: $showSettings) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Automatic Switching", isOn: Binding(
                    get: { viewModel.isEnabled },
                    set: { _ in viewModel.toggleEnabled() }
                ))
                .font(.system(size: 11))

                Toggle("Auto-Transfer When Playing", isOn: Binding(
                    get: { viewModel.autoTransferWhenPlaying },
                    set: { _ in viewModel.toggleAutoTransferWhenPlaying() }
                ))
                .font(.system(size: 11))

                if !viewModel.autoTransferWhenPlaying {
                    Text("When off, this Mac will not take over automatically.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle("Notifications", isOn: Binding(
                    get: { viewModel.showNotifications },
                    set: { _ in viewModel.toggleNotifications() }
                ))
                .font(.system(size: 11))

                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Toggle("Volume After Connection", isOn: Binding(
                            get: { viewModel.volumeEnabled },
                            set: { viewModel.setVolumeEnabled($0) }
                        ))
                        .font(.system(size: 11))

                        Spacer()

                        Text(viewModel.connectedDeviceVolume < 0 ? "Unchanged" : "\(Int(viewModel.connectedDeviceVolume))%")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    HStack(spacing: 8) {
                        Text("Off")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { viewModel.connectedDeviceVolume < 0 ? 70 : viewModel.connectedDeviceVolume },
                            set: { viewModel.setConnectedDeviceVolume($0) }
                        ), in: 0...100, step: 1)
                        Button("Reset") { viewModel.setConnectedDeviceVolume(-1) }
                            .font(.system(size: 9))
                    }
                }
                .padding(.vertical, 2)

                Toggle("Launch at Login", isOn: Binding(
                    get: { viewModel.isLaunchAtLogin },
                    set: { _ in viewModel.toggleLaunchAtLogin() }
                ))
                .font(.system(size: 11))

                HStack(spacing: 8) {
                    Button("Copy Diagnostics") { viewModel.copyDiagnosticLog() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Clear Activity") { viewModel.clearActivity() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Reveal Log") { viewModel.revealLog() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.top, 4)
            }
            .padding(.top, 4)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 11))
                    .symbolRenderingMode(.hierarchical)
                Text("Settings")
                    .font(.system(size: 11, weight: .medium))
                Spacer()
            }
            .foregroundStyle(showSettings ? Color.accentColor : Color.secondary)
            .contentShape(Rectangle())
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(menuTintColor(viewModel.meshHealthTint))
                .frame(width: 7, height: 7)

            Text("Mesh • \(MeshNetworkManager.port) • \(viewModel.meshPeerCount) peer\(viewModel.meshPeerCount == 1 ? "" : "s") • last RX \(viewModel.meshLastRxText)")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(showSettings ? Color.accentColor : Color.secondary)
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Preferences")

            Button {
                viewModel.quitApp()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(3)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Quit AudioHandoff")
        }
    }
}
