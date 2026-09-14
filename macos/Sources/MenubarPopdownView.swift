//
//  MenubarPopdownView.swift
//  AudioHandoff
//
//  Design inspired by GoogleDriveSync MenuBarView
//

import SwiftUI
import AppKit

public struct MenubarPopdownView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @State private var isActivityExpanded: Bool = false
    
    public init(viewModel: MenubarViewModel = .shared) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Header with status
            headerSection
            
            // Live media banner (when playing or syncing)
            mediaStatusBanner
            
            Divider()
                .padding(.vertical, 8)
            
            // Audio devices section
            if viewModel.devices.isEmpty {
                emptyDevicesSection
            } else {
                devicesSection
            }
            
            Divider()
                .padding(.vertical, 8)
            
            // Actions & Preferences
            actionsSection
            
            // Recent activity (when expanded)
            activitySection
            
            Divider()
                .padding(.vertical, 8)
            
            // Footer (icon-only actions, no text)
            footerSection
        }
        .padding(12)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }
    
    // MARK: - Header Section
    
    private var headerSection: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("AudioHandoff")
                    .font(.system(size: 13, weight: .semibold))
                
                Text(viewModel.statusSummary)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            
            Spacer()
            
            Toggle("", isOn: Binding(
                get: { viewModel.isEnabled },
                set: { _ in viewModel.toggleEnabled() }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
    }
    
    // MARK: - Media Status Banner
    
    private var mediaStatusBanner: some View {
        HStack(spacing: 9) {
            // State icon
            mediaStateIcon
            
            // Text details
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    mediaStatusBadge
                    
                    if !viewModel.lastStateChangeFormatted.isEmpty {
                        Text(viewModel.lastStateChangeFormatted)
                            .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                
                if let holder = viewModel.activePeerHolder, viewModel.playbackState != .playing {
                    let appStr = (holder.app != nil && !holder.app!.isEmpty) ? " • \(holder.app!)" : ""
                    Text("\(holder.deviceName)\(appStr)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else if viewModel.playbackState == .idle {
                    Text("No active media playing")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    let track = viewModel.currentTrackTitle.isEmpty ? "Unknown Track" : viewModel.currentTrackTitle
                    let app = viewModel.currentAppName.isEmpty ? "" : " • \(viewModel.currentAppName)"
                    
                    Text("\(track)\(app)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            
            Spacer()
        }
        .padding(9)
        .background(mediaCardBackgroundColor)
        .cornerRadius(7)
        .overlay(
            RoundedRectangle(cornerRadius: 7)
                .stroke(mediaCardBorderColor, lineWidth: 0.75)
        )
        .padding(.top, 8)
    }
    
    @ViewBuilder
    private var mediaStateIcon: some View {
        if let holder = viewModel.activePeerHolder, viewModel.playbackState != .playing {
            let icon = holder.peerName.lowercased().contains("ipad") ? "ipad" : (holder.peerName.lowercased().contains("tv") ? "tv" : "iphone")
            Image(systemName: icon)
                .foregroundStyle(Color.blue)
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 18)
        } else {
            switch viewModel.playbackState {
            case .playing:
                Image(systemName: "waveform")
                    .foregroundStyle(Color.green)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 18)
            case .paused:
                Image(systemName: "pause.fill")
                    .foregroundStyle(Color.orange)
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 18)
            case .stopped, .idle:
                Image(systemName: "speaker.slash")
                    .foregroundStyle(Color.secondary.opacity(0.7))
                    .font(.system(size: 12, weight: .regular))
                    .frame(width: 18)
            }
        }
    }
    
    @ViewBuilder
    private var mediaStatusBadge: some View {
        if let holder = viewModel.activePeerHolder, viewModel.playbackState != .playing {
            Text(holder.peerName.uppercased())
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.blue.opacity(0.18))
                .foregroundStyle(Color.blue)
                .clipShape(Capsule())
        } else {
            switch viewModel.playbackState {
            case .playing:
                Text("PLAYING")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.green.opacity(0.18))
                    .foregroundStyle(Color.green)
                    .clipShape(Capsule())
            case .paused:
                Text("PAUSED")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.orange.opacity(0.18))
                    .foregroundStyle(Color.orange)
                    .clipShape(Capsule())
            case .stopped, .idle:
                Text("IDLE")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.07))
                    .foregroundStyle(Color.secondary)
                    .clipShape(Capsule())
            }
        }
    }
    
    private var mediaCardBackgroundColor: Color {
        if viewModel.activePeerHolder != nil && viewModel.playbackState != .playing {
            return Color.blue.opacity(0.08)
        }
        switch viewModel.playbackState {
        case .playing:
            return Color.green.opacity(0.08)
        case .paused:
            return Color.orange.opacity(0.08)
        case .stopped, .idle:
            return Color.primary.opacity(0.03)
        }
    }
    
    private var mediaCardBorderColor: Color {
        if viewModel.activePeerHolder != nil && viewModel.playbackState != .playing {
            return Color.blue.opacity(0.25)
        }
        switch viewModel.playbackState {
        case .playing:
            return Color.green.opacity(0.25)
        case .paused:
            return Color.orange.opacity(0.22)
        case .stopped, .idle:
            return Color.primary.opacity(0.07)
        }
    }
    
    // MARK: - Empty Devices Section
    
    private var emptyDevicesSection: some View {
        VStack(spacing: 8) {
            Image(systemName: "headphones")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            
            Text("No audio devices found")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            
            Text("Pair Bluetooth headphones in System Settings to enable automatic switching.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
    }
    
    // MARK: - Devices Section
    
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Audio Devices")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                let managedCount = viewModel.devices.filter { $0.isManaged }.count
                Text("\(managedCount) auto-managed")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(.bottom, 2)
            
            let deviceListHeight: CGFloat = {
                let count = viewModel.devices.count
                if count == 0 { return 0 }
                if count > 3 { return 140 }
                return CGFloat(count * 46)
            }()
            
            ScrollView(showsIndicators: false) {
                VStack(spacing: 4) {
                    ForEach(viewModel.devices) { dev in
                        DeviceRowView(dev: dev, viewModel: viewModel)
                    }
                }
            }
            .frame(height: deviceListHeight)
        }
    }
    
    // MARK: - Actions Section
    
    private var actionsSection: some View {
        VStack(spacing: 4) {
            Button {
                viewModel.toggleNotifications()
            } label: {
                HStack {
                    Label("Show Notifications", systemImage: "bell")
                        .font(.system(size: 12))
                    Spacer()
                    Image(systemName: viewModel.showNotifications ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.showNotifications ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 13))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)
            
            Button {
                viewModel.toggleAutoTransferWhenPlaying()
            } label: {
                HStack {
                    Label("Auto-Transfer When Playing", systemImage: "arrow.triangle.swap")
                        .font(.system(size: 12))
                    Spacer()
                    Image(systemName: viewModel.autoTransferWhenPlaying ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.autoTransferWhenPlaying ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 13))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)
            
            Button {
                viewModel.toggleLaunchAtLogin()
            } label: {
                HStack {
                    Label("Launch at Login", systemImage: "arrow.up.right.square")
                        .font(.system(size: 12))
                    Spacer()
                    Image(systemName: viewModel.isLaunchAtLogin ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.isLaunchAtLogin ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 13))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)
        }
    }
    
    // MARK: - Activity Section
    
    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isActivityExpanded.toggle()
                }
            } label: {
                HStack {
                    Label("Live Mesh Activity", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 12))
                    
                    Spacer()
                    
                    if !viewModel.recentEvents.isEmpty {
                        Text("\(viewModel.recentEvents.count)")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }
                    
                    Image(systemName: isActivityExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 2)
            
            if isActivityExpanded {
                VStack(alignment: .leading, spacing: 0) {
                    if viewModel.recentEvents.isEmpty {
                        Text("No recent activity recorded")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(viewModel.recentEvents.prefix(5).enumerated()), id: \.element.id) { index, item in
                                if index > 0 {
                                    Divider()
                                        .opacity(0.4)
                                        .padding(.vertical, 4)
                                }
                                logItemRow(item)
                            }
                        }
                        
                        HStack {
                            Text("UDP \(MeshNetworkManager.port)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Button("Clear Activity") {
                                viewModel.clearActivity()
                            }
                            .font(.system(size: 10, weight: .medium))
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.accentColor)
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(8)
                .background(Color.primary.opacity(0.04))
                .cornerRadius(6)
                .padding(.top, 2)
            }
        }
    }
    
    private func logItemRow(_ item: HandoffCoordinator.LogItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(item.timestamp)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(.secondary)
                
                Text(item.tag)
                    .font(.system(size: 8.5, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(tagColor(for: item.tag).opacity(0.15))
                    .foregroundStyle(tagColor(for: item.tag))
                    .cornerRadius(4)
                
                Text(item.sender)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                
                Spacer()
            }
            
            let messageText = item.count > 1 ? "\(item.message) (x\(item.count))" : item.message
            Text(messageText)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
    }
    
    private func tagColor(for tag: String) -> Color {
        switch tag {
        case "REQUEST", "CONNECT":
            return Color(red: 10/255, green: 132/255, blue: 255/255) // colorPrimary #0A84FF
        case "RELEASE", "YIELD":
            return Color(red: 48/255, green: 209/255, blue: 88/255) // colorSecondary #30D158
        case "PLAY":
            return Color(red: 191/255, green: 90/255, blue: 242/255) // status_playing #BF5AF2
        case "ERROR":
            return Color(red: 255/255, green: 69/255, blue: 58/255) // colorError #FF453A
        case "ANNOUNCE":
            return Color(red: 255/255, green: 159/255, blue: 10/255) // status_connecting #FF9F0A
        default:
            return Color.secondary
        }
    }
    
    // MARK: - Footer Section (Icon-only, no 'Quit' text)
    
    private var footerSection: some View {
        HStack {
            Label("Mesh Online", systemImage: "antenna.radiowaves.left.and.right")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            
            Spacer()
            
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Quit AudioHandoff")
            .keyboardShortcut("q", modifiers: .command)
        }
    }
}

// MARK: - Device Row (GoogleDriveSync FolderRow Style)

private struct DeviceRowView: View {
    let dev: DeviceRowModel
    @ObservedObject var viewModel: MenubarViewModel
    
    var body: some View {
        HStack(spacing: 8) {
            statusIcon
            
            VStack(alignment: .leading, spacing: 1) {
                Text(dev.name)
                    .font(.subheadline)
                    .lineLimit(1)
                
                let statusText: String = {
                    if dev.isConnected {
                        return "Connected to Mac"
                    } else if let peer = dev.connectedPeerName {
                        return "Connected to \(peer)"
                    } else if dev.isManaged {
                        return "Auto-switch enabled"
                    } else {
                        return "Paired"
                    }
                }()
                
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(dev.connectedPeerName != nil ? Color.blue : .secondary)
                    .lineLimit(1)
            }
            
            Spacer()
            
            // Dropdown menu (GoogleDriveSync style)
            Menu {
                if dev.isConnected {
                    Button("Disconnect") {
                        viewModel.disconnect(device: dev)
                    }
                } else {
                    Button("Connect Now") {
                        viewModel.connect(device: dev)
                    }
                }
                
                Divider()
                
                Button(dev.isManaged ? "Exclude from Auto-Switch" : "Include in Auto-Switch") {
                    viewModel.toggleManaged(device: dev)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 20)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .background(dev.isConnected ? Color.accentColor.opacity(0.08) : (dev.connectedPeerName != nil ? Color.blue.opacity(0.08) : Color.primary.opacity(0.04)))
        .cornerRadius(6)
    }
    
    private var statusIcon: some View {
        Group {
            if viewModel.connectingDeviceId == dev.address {
                ProgressView()
                    .controlSize(.mini)
            } else if dev.isConnected {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.system(size: 14))
            } else if let peer = dev.connectedPeerName {
                let icon = peer.lowercased().contains("ipad") ? "ipad" : (peer.lowercased().contains("tv") ? "tv" : "iphone")
                Image(systemName: icon)
                    .foregroundStyle(Color.blue)
                    .font(.system(size: 13, weight: .semibold))
            } else if dev.isManaged {
                Image(systemName: "headphones")
                    .foregroundStyle(Color.accentColor)
                    .font(.system(size: 13))
            } else {
                Image(systemName: "circle")
                    .foregroundStyle(.secondary.opacity(0.5))
                    .font(.system(size: 13))
            }
        }
        .frame(width: 16)
    }
}
