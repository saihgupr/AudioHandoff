//
//  MenubarPopdownView.swift
//  AudioHandoff
//
//  Unified, streamlined ecosystem device menu bar view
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
        VStack(alignment: .leading, spacing: 10) {
            // 1. Header Section
            headerSection
            
            // 2. Unified Devices Section
            ecosystemDevicesSection
            
            // 3. Settings Drawer (Collapsible)
            if showSettings {
                settingsSection
            }
            
            Divider()
                .padding(.vertical, 1)
            
            // 4. Footer Status Bar
            footerSection
        }
        .padding(12)
        .frame(width: 330)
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
    
    // MARK: - 2. Unified Ecosystem Devices Section
    
    private var ecosystemDevicesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Devices")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                
                Spacer()
                
                let peerCount = viewModel.ecosystemDevices.filter { !$0.isLocal }.count
                Text(peerCount > 0 ? "\(peerCount) mesh peer\(peerCount == 1 ? "" : "s")" : "Local only")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            
            VStack(spacing: 6) {
                ForEach(viewModel.ecosystemDevices) { dev in
                    EcosystemDeviceRowView(dev: dev, viewModel: viewModel)
                }
            }
        }
    }
    
    // MARK: - 3. Settings Drawer
    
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
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Label("Volume after connection", systemImage: "speaker.wave.2")
                        .font(.system(size: 11))
                    Spacer()
                    Text(viewModel.connectedDeviceVolume < 0 ? "Unchanged" : "\(Int(viewModel.connectedDeviceVolume))%")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
                Slider(value: Binding(
                    get: { viewModel.connectedDeviceVolume < 0 ? 70 : viewModel.connectedDeviceVolume },
                    set: { viewModel.setConnectedDeviceVolume($0) }
                ), in: 0...100, step: 1)
                HStack {
                    Text("Off")
                    Spacer()
                    Button("Reset") { viewModel.setConnectedDeviceVolume(-1) }
                }
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 2)
            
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
            .padding(.vertical, 2)
            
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
            .padding(.vertical, 2)
        }
    }
    
    // MARK: - 4. Footer Section
    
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

// MARK: - Ecosystem Device Row View

private struct EcosystemDeviceRowView: View {
    let dev: EcosystemDevice
    @ObservedObject var viewModel: MenubarViewModel
    
    @State private var isHovered: Bool = false
    
    var body: some View {
        HStack(spacing: 9) {
            // Device Category / Platform Icon
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(deviceIconBackground)
                    .frame(width: 30, height: 30)
                
                Image(systemName: dev.iconName)
                    .font(.system(size: 15))
                    .foregroundStyle(deviceIconForeground)
            }
            
            // Middle: Device Identity + Headphone + Playback State
            VStack(alignment: .leading, spacing: 2) {
                // Top line: Name + Local / Peer Indicator
                HStack(spacing: 5) {
                    Text(dev.name)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    
                    if dev.isLocal {
                        Text("This Mac")
                            .font(.system(size: 8.5, weight: .bold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08))
                            .foregroundStyle(.secondary)
                            .clipShape(Capsule())
                    }
                }
                
                // Headphone status line
                HStack(spacing: 4) {
                    Image(systemName: dev.hasHeadphones ? "headphones" : "headphones.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(dev.hasHeadphones ? Color.green : Color.secondary.opacity(0.6))
                    
                    Text(dev.headphoneDisplayName)
                        .font(.system(size: 10, weight: dev.hasHeadphones ? .medium : .regular))
                        .foregroundStyle(dev.hasHeadphones ? .primary : .secondary)
                        .lineLimit(1)
                }
                
                // Playback status badge line
                playbackBadge
            }
            
            Spacer()
            
            // Action Menu / Quick Button
            actionControl
        }
        .padding(8)
        .background(rowBackgroundColor)
        .cornerRadius(8)
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(rowBorderColor, lineWidth: 0.8)
        )
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onHover { hovering in
            isHovered = hovering
        }
        .onTapGesture {
            viewModel.handleDeviceAction(for: dev)
        }
        .contextMenu {
            if dev.hasHeadphones {
                Button {
                    viewModel.disconnectHeadphones(for: dev)
                } label: {
                    Label("Disconnect Headphones", systemImage: "xmark.circle")
                }
            } else {
                Button {
                    viewModel.connectHeadphones(for: dev)
                } label: {
                    Label("Connect Headphones", systemImage: "headphones")
                }
            }
        }
    }
    
    // MARK: - Row Visual Elements
    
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
        Menu {
            if dev.hasHeadphones {
                Button("Disconnect Headphones") {
                    viewModel.disconnectHeadphones(for: dev)
                }
            } else {
                Button("Connect Headphones") {
                    viewModel.connectHeadphones(for: dev)
                }
            }
        } label: {
            HStack(spacing: 3) {
                if dev.hasHeadphones {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(isHovered ? Color.primary : Color.secondary.opacity(0.8))
                }
            }
            .padding(4)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .frame(width: 24, height: 24)
        .help(dev.hasHeadphones ? "Right-click or click to disconnect headphones" : "Right-click or click to connect headphones")
    }
    
    // MARK: - Color Tokens
    
    private var rowBackgroundColor: Color {
        if dev.isPlaying {
            return Color.green.opacity(isHovered ? 0.12 : 0.08)
        } else if dev.hasHeadphones {
            return Color.accentColor.opacity(isHovered ? 0.09 : 0.05)
        }
        return isHovered ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03)
    }
    
    private var rowBorderColor: Color {
        if dev.isPlaying {
            return Color.green.opacity(0.25)
        } else if dev.hasHeadphones {
            return Color.accentColor.opacity(0.2)
        }
        return Color.primary.opacity(0.08)
    }
    
    private var deviceIconBackground: Color {
        if dev.isPlaying {
            return Color.green.opacity(0.2)
        } else if dev.hasHeadphones {
            return Color.accentColor.opacity(0.18)
        }
        return Color.primary.opacity(0.07)
    }
    
    private var deviceIconForeground: Color {
        if dev.isPlaying {
            return Color.green
        } else if dev.hasHeadphones {
            return Color.accentColor
        }
        return Color.secondary
    }
    
    private var playbackBadgeBg: Color {
        switch dev.playbackState {
        case .playing:
            return Color.green.opacity(0.18)
        case .paused:
            return Color.orange.opacity(0.18)
        case .stopped, .idle:
            return Color.primary.opacity(0.06)
        }
    }
    
    private var playbackBadgeFg: Color {
        switch dev.playbackState {
        case .playing:
            return Color.green
        case .paused:
            return Color.orange
        case .stopped, .idle:
            return Color.secondary
        }
    }
}
