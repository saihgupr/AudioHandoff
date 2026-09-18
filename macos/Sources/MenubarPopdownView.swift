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
    @State private var copiedLogFeedback: Bool = false
    @State private var showSettings: Bool = false
    
    public init(viewModel: MenubarViewModel = .shared) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // 1. Header with Master Switch & Mode
            headerSection
            
            // 2. Local Mac Status Card (Media State & Local Headphone)
            localMacStatusCard
            
            // 3. Cluster Device Matrix ("What the App Knows")
            clusterDeviceMatrixSection
            
            // 4. Handoff Diagnostics Panel ("Why did/didn't it pass?")
            diagnosticsSection
            
            // 5. Audio Devices & Auto-Switch Management
            if !viewModel.devices.isEmpty {
                devicesSection
            }
            
            // 6. Settings Drawer (Collapsible)
            if showSettings {
                settingsSection
            }
            
            Divider()
                .padding(.vertical, 2)
            
            // 7. Footer Status Bar
            footerSection
        }
        .padding(14)
        .frame(width: 350)
        .fixedSize(horizontal: false, vertical: true)
    }
    
    // MARK: - 1. Header Section
    
    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "wave.3.forward.circle.fill")
                .foregroundStyle(viewModel.isEnabled ? Color.accentColor : Color.secondary)
                .font(.system(size: 16))
            
            VStack(alignment: .leading, spacing: 1) {
                Text("AudioHandoff")
                    .font(.system(size: 13, weight: .bold))
                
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
    
    // MARK: - 2. Local Mac Status Card
    
    private var localMacStatusCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Media State
            HStack(spacing: 8) {
                mediaPlaybackBadge
                
                VStack(alignment: .leading, spacing: 1) {
                    if viewModel.isPlaying {
                        let track = viewModel.currentTrackTitle.isEmpty ? "Active Audio" : viewModel.currentTrackTitle
                        let app = viewModel.currentAppName.isEmpty ? "" : " • \(viewModel.currentAppName)"
                        Text("\(track)\(app)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    } else if viewModel.playbackState == .paused {
                        let app = viewModel.currentAppName.isEmpty ? "Media" : viewModel.currentAppName
                        Text("Paused (\(app))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No active media playing on Mac")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                
                Spacer()
                
                if !viewModel.lastStateChangeFormatted.isEmpty {
                    Text(viewModel.lastStateChangeFormatted)
                        .font(.system(size: 9.5, weight: .regular, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
            }
            
            Divider()
                .opacity(0.4)
            
            // Local Headphone Connection
            HStack(spacing: 7) {
                Image(systemName: viewModel.localConnectedHeadphone != nil ? "headphones" : "headphones.circle")
                    .foregroundStyle(viewModel.localConnectedHeadphone != nil ? Color.green : Color.secondary.opacity(0.6))
                    .font(.system(size: 12))
                
                if let hp = viewModel.localConnectedHeadphone {
                    Text(hp.name)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    
                    Text("(\(hp.address))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                    
                    Spacer()
                    
                    Text("CONNECTED")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Color.green.opacity(0.18))
                        .foregroundStyle(Color.green)
                        .clipShape(Capsule())
                } else {
                    Text("No headphones connected directly to Mac")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    
                    Spacer()
                    
                    Text("DISCONNECTED")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(Color.primary.opacity(0.06))
                        .foregroundStyle(.secondary)
                        .clipShape(Capsule())
                }
            }
        }
        .padding(9)
        .background(localCardBackgroundColor)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(localCardBorderColor, lineWidth: 0.8)
        )
    }
    
    @ViewBuilder
    private var mediaPlaybackBadge: some View {
        HStack(spacing: 4) {
            switch viewModel.playbackState {
            case .playing:
                Image(systemName: "waveform")
                    .font(.system(size: 9, weight: .bold))
                Text("PLAYING")
                    .font(.system(size: 8.5, weight: .bold))
            case .paused:
                Image(systemName: "pause.fill")
                    .font(.system(size: 8, weight: .bold))
                Text("PAUSED")
                    .font(.system(size: 8.5, weight: .bold))
            case .stopped, .idle:
                Image(systemName: "speaker.slash")
                    .font(.system(size: 8, weight: .regular))
                Text("IDLE")
                    .font(.system(size: 8.5, weight: .bold))
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(badgeBackgroundColor)
        .foregroundStyle(badgeForegroundColor)
        .clipShape(Capsule())
    }
    
    private var localCardBackgroundColor: Color {
        if viewModel.isPlaying {
            return Color.green.opacity(0.08)
        } else if viewModel.localConnectedHeadphone != nil {
            return Color.accentColor.opacity(0.06)
        }
        return Color.primary.opacity(0.03)
    }
    
    private var localCardBorderColor: Color {
        if viewModel.isPlaying {
            return Color.green.opacity(0.25)
        } else if viewModel.localConnectedHeadphone != nil {
            return Color.accentColor.opacity(0.2)
        }
        return Color.primary.opacity(0.08)
    }
    
    private var badgeBackgroundColor: Color {
        switch viewModel.playbackState {
        case .playing:
            return Color.green.opacity(0.2)
        case .paused:
            return Color.orange.opacity(0.2)
        case .stopped, .idle:
            return Color.primary.opacity(0.08)
        }
    }
    
    private var badgeForegroundColor: Color {
        switch viewModel.playbackState {
        case .playing:
            return Color.green
        case .paused:
            return Color.orange
        case .stopped, .idle:
            return Color.secondary
        }
    }
    
    // MARK: - 3. Cluster Device Matrix
    
    private var clusterDeviceMatrixSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Label("Cluster Devices", systemImage: "network")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                Text("\(viewModel.clusterPeers.count) discovered")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            
            if viewModel.clusterPeers.isEmpty {
                HStack {
                    Spacer()
                    Text("Listening for peers on UDP \(MeshNetworkManager.port)...")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                    Spacer()
                }
                .background(Color.primary.opacity(0.03))
                .cornerRadius(6)
            } else {
                VStack(spacing: 4) {
                    ForEach(viewModel.clusterPeers) { peer in
                        peerRow(peer)
                    }
                }
            }
        }
    }
    
    private func peerRow(_ peer: HandoffCoordinator.ClusterPeerInfo) -> some View {
        HStack(spacing: 8) {
            Image(systemName: peer.iconName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(peer.isPlaying ? Color.blue : Color.secondary)
                .frame(width: 16)
            
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(peer.name)
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    
                    if let app = peer.currentApp, !app.isEmpty {
                        Text("• \(app)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                
                if let held = peer.heldDeviceName, !held.isEmpty {
                    Text("🎧 Holds \(held)")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.blue)
                        .lineLimit(1)
                }
            }
            
            Spacer()
            
            // Playback state indicator
            HStack(spacing: 4) {
                if peer.isPlaying {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text("Playing")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.green)
                } else {
                    Circle()
                        .fill(Color.secondary.opacity(0.4))
                        .frame(width: 5, height: 5)
                    Text(peer.playbackState.capitalized)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
                
                Text(peer.relativeTime)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 2)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 7)
        .background(peer.isPlaying ? Color.blue.opacity(0.07) : Color.primary.opacity(0.025))
        .cornerRadius(6)
    }
    
    // MARK: - 4. Handoff Diagnostics Panel
    
    private var diagnosticsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Handoff Diagnostics", systemImage: "stethoscope")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                Button {
                    viewModel.copyDiagnosticLog()
                    copiedLogFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        copiedLogFeedback = false
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: copiedLogFeedback ? "checkmark" : "doc.on.doc")
                        Text(copiedLogFeedback ? "Copied!" : "Copy Log")
                    }
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }
            
            VStack(alignment: .leading, spacing: 0) {
                if viewModel.diagnostics.isEmpty {
                    HStack {
                        Spacer()
                        Text("No handoff events recorded yet")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                        Spacer()
                    }
                } else {
                    VStack(spacing: 3) {
                        ForEach(Array(viewModel.diagnostics.prefix(5).enumerated()), id: \.element.id) { index, diag in
                            diagnosticRow(diag)
                            if index < min(4, viewModel.diagnostics.count - 1) {
                                Divider()
                                    .opacity(0.3)
                                    .padding(.vertical, 1)
                            }
                        }
                    }
                    .padding(6)
                }
            }
            .background(Color.primary.opacity(0.035))
            .cornerRadius(6)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.primary.opacity(0.06), lineWidth: 0.5)
            )
        }
    }
    
    private func diagnosticRow(_ diag: HandoffCoordinator.DiagnosticEntry) -> some View {
        VStack(alignment: .leading, spacing: 1.5) {
            HStack(spacing: 5) {
                Text("[\(diag.decision)]")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(diagnosticTagColor(diag.decision).opacity(0.18))
                    .foregroundStyle(diagnosticTagColor(diag.decision))
                    .cornerRadius(3)
                
                Text(diag.timeFormatted)
                    .font(.system(size: 8.5, design: .monospaced))
                    .foregroundStyle(.tertiary)
                
                if diag.count > 1 {
                    Text("×\(diag.count)")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                
                Spacer()
            }
            
            Text(diag.reason)
                .font(.system(size: 9.5))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            
            if let details = diag.details, !details.isEmpty {
                Text(details)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
    
    private func diagnosticTagColor(_ decision: String) -> Color {
        switch decision {
        case "YIELDED", "RELEASE":
            return Color.green
        case "IGNORED", "MISMATCH", "BUSY", "STANDBY":
            return Color.orange
        case "CLAIMED", "CONNECT", "CONNECTED":
            return Color.blue
        case "ERROR":
            return Color.red
        default:
            return Color.secondary
        }
    }
    
    // MARK: - 5. Audio Devices Section
    
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Bluetooth Headphones")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                let managedCount = viewModel.devices.filter { $0.isManaged }.count
                Text("\(managedCount) auto-managed")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            
            let displayDevices = viewModel.devices.filter { $0.isManaged || $0.isConnected }
            let devicesToShow = displayDevices.isEmpty ? Array(viewModel.devices.prefix(2)) : displayDevices
            
            ForEach(devicesToShow) { dev in
                DeviceRowView(dev: dev, viewModel: viewModel)
            }
        }
    }
    
    // MARK: - 6. Settings Drawer
    
    private var settingsSection: some View {
        VStack(spacing: 4) {
            Divider()
                .padding(.vertical, 2)
            
            Button {
                viewModel.toggleNotifications()
            } label: {
                HStack {
                    Label("Show Notifications", systemImage: "bell")
                        .font(.system(size: 11))
                    Spacer()
                    Image(systemName: viewModel.showNotifications ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.showNotifications ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 12))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 1)
            
            Button {
                viewModel.toggleAutoTransferWhenPlaying()
            } label: {
                HStack {
                    Label("Auto-Transfer When Playing", systemImage: "arrow.triangle.swap")
                        .font(.system(size: 11))
                    Spacer()
                    Image(systemName: viewModel.autoTransferWhenPlaying ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.autoTransferWhenPlaying ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 12))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 1)
            
            Button {
                viewModel.toggleLaunchAtLogin()
            } label: {
                HStack {
                    Label("Launch at Login", systemImage: "arrow.up.right.square")
                        .font(.system(size: 11))
                    Spacer()
                    Image(systemName: viewModel.isLaunchAtLogin ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(viewModel.isLaunchAtLogin ? Color.accentColor : Color.secondary.opacity(0.4))
                        .font(.system(size: 12))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.vertical, 1)
        }
    }
    
    // MARK: - 7. Footer Section
    
    private var footerSection: some View {
        HStack {
            Label("Mesh Online (\(MeshNetworkManager.port))", systemImage: "antenna.radiowaves.left.and.right")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            
            Spacer()
            
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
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
                NSApplication.shared.terminate(nil)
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
