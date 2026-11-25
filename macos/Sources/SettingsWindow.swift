import AppKit
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case headphones
    case devices
    case advanced

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .headphones: return "Headphones"
        case .devices: return "Devices"
        case .advanced: return "Advanced"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .headphones: return "headphones"
        case .devices: return "rectangle.connected.to.line"
        case .advanced: return "wrench.and.screwdriver"
        }
    }
}

final class SettingsUIState: ObservableObject {
    @Published var tab: SettingsTab = .general
}

/// A real Settings window, not a popover sheet. One window, four panes.
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private let ui = SettingsUIState()

    private init() {}

    func show(tab: SettingsTab) {
        ui.tab = tab

        if window == nil {
            let hosting = NSHostingView(rootView: SettingsView(ui: ui, viewModel: .shared))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 452),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "AudioHandoff Settings"
            window.contentView = hosting
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }

        MenubarViewModel.shared.refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct SettingsView: View {
    @ObservedObject var ui: SettingsUIState
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        TabView(selection: $ui.tab) {
            GeneralPane(viewModel: viewModel)
                .tabItem { Label(SettingsTab.general.title, systemImage: SettingsTab.general.symbol) }
                .tag(SettingsTab.general)

            HeadphonesPane(viewModel: viewModel)
                .tabItem { Label(SettingsTab.headphones.title, systemImage: SettingsTab.headphones.symbol) }
                .tag(SettingsTab.headphones)

            DevicesPane(viewModel: viewModel)
                .tabItem { Label(SettingsTab.devices.title, systemImage: SettingsTab.devices.symbol) }
                .tag(SettingsTab.devices)

            AdvancedPane(viewModel: viewModel)
                .tabItem { Label(SettingsTab.advanced.title, systemImage: SettingsTab.advanced.symbol) }
                .tag(SettingsTab.advanced)
        }
        .padding(.top, 6)
        .frame(width: 560, height: 452)
    }
}

// MARK: - General

private struct GeneralPane: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        Form {
            Section {
                Toggle("Automatic switching", isOn: Binding(
                    get: { viewModel.isEnabled },
                    set: { _ in viewModel.toggleEnabled() }
                ))
                Toggle("Take over when audio starts here", isOn: Binding(
                    get: { viewModel.autoTransferWhenPlaying },
                    set: { _ in viewModel.toggleAutoTransferWhenPlaying() }
                ))
                Toggle("Show notifications", isOn: Binding(
                    get: { viewModel.showNotifications },
                    set: { _ in viewModel.toggleNotifications() }
                ))
                Toggle("Launch at login", isOn: Binding(
                    get: { viewModel.isLaunchAtLogin },
                    set: { _ in viewModel.toggleLaunchAtLogin() }
                ))
            } header: {
                Text("Handoff")
            } footer: {
                Text("When automatic switching is off, this Mac only changes the route when you ask.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Set volume on connect", isOn: Binding(
                    get: { viewModel.volumeEnabled },
                    set: { viewModel.setVolumeEnabled($0) }
                ))

                HStack(spacing: 10) {
                    // No `step:` here: macOS draws a row of tick marks under a stepped
                    // slider, which read as a stray dotted line beneath the track.
                    Slider(
                        value: Binding(
                            get: { viewModel.connectedDeviceVolume < 0 ? 70 : viewModel.connectedDeviceVolume },
                            set: { viewModel.setConnectedDeviceVolume($0.rounded()) }
                        ),
                        in: 0...100
                    )
                    .disabled(!viewModel.volumeEnabled)

                    Text(viewModel.connectedDeviceVolume < 0 ? "Unchanged" : "\(Int(viewModel.connectedDeviceVolume))%")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                }
            } header: {
                Text("Audio")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Headphones

private struct HeadphonesPane: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose which paired headphones AudioHandoff may move between your devices.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if viewModel.devices.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No paired headphones found")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Pair your headphones in System Settings → Bluetooth, then rescan.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.devices.enumerated()), id: \.element.address) { index, device in
                            DeviceToggleRow(device: device, viewModel: viewModel)
                            if index < viewModel.devices.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(maxHeight: 250)
            }

            HStack {
                Text("\(viewModel.managedHeadphoneCount) of \(viewModel.devices.count) managed")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Button("Rescan") { viewModel.rescanPeers() }
                    .font(.system(size: 11))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct DeviceToggleRow: View {
    let device: DeviceRowModel
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.iconName)
                .font(.system(size: 14))
                .foregroundStyle(device.isConnected ? Color.accentColor : Color.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(device.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(statusLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { device.isManaged },
                set: { _ in viewModel.toggleManaged(device: device) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var statusLine: String {
        var parts: [String] = []
        parts.append(device.isConnected ? "Connected" : "Paired")
        if let peer = device.connectedPeerName {
            parts.append("held by \(peer)")
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Devices

private struct DevicesPane: View {
    @ObservedObject var viewModel: MenubarViewModel

    private var rows: [DeviceVisibilityRow] { viewModel.deviceVisibilityRows }
    private var peerCount: Int { rows.filter { !$0.isLocal }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose which devices appear in the menu bar. Hiding one only removes it from this Mac's list; it does not unpair or disable it.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if peerCount == 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No other devices yet")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Start AudioHandoff on your iPhone, iPad or TV and it will appear here.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            DeviceVisibilityToggleRow(row: row, viewModel: viewModel)
                            if index < rows.count - 1 {
                                Divider()
                            }
                        }
                    }
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .frame(maxHeight: 250)
            }

            Text("\(rows.count) device\(rows.count == 1 ? "" : "s") · \(rows.filter { !$0.isVisible }.count) hidden")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct DeviceVisibilityToggleRow: View {
    let row: DeviceVisibilityRow
    @ObservedObject var viewModel: MenubarViewModel
    @State private var renaming = false
    @State private var draft = ""

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: row.iconName)
                .font(.system(size: 14))
                .foregroundStyle(row.isOnline ? Color.accentColor : Color.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(row.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Text(row.statusText)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if row.isLocal {
                Text("This Mac")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            } else {
                Button {
                    draft = row.name
                    renaming = true
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Rename device")
                .accessibilityLabel("Rename \(row.name)")

                Toggle("", isOn: Binding(
                    get: { row.isVisible },
                    set: { viewModel.setDeviceVisible(row.id, $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .alert("Rename Device", isPresented: $renaming) {
            TextField("Name", text: $draft, prompt: Text(row.deviceName))
            Button("Cancel", role: .cancel) {}
            if row.name != row.deviceName {
                Button("Use Device Name") {
                    viewModel.setDeviceName(row.id, nil)
                }
            }
            Button("Save") {
                viewModel.setDeviceName(row.id, draft)
            }
            .keyboardShortcut(.defaultAction)
        }
    }
}

// MARK: - Advanced

private struct AdvancedPane: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Circle()
                    .fill(viewModel.clusterPeers.isEmpty ? Color.orange : AHPalette.green)
                    .frame(width: 6, height: 6)
                Text("Mesh port \(MeshNetworkManager.port)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                Text("·")
                    .foregroundStyle(.tertiary)
                Text("\(viewModel.clusterPeers.count) peer\(viewModel.clusterPeers.count == 1 ? "" : "s")")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Rescan") { viewModel.rescanPeers() }
                    .font(.system(size: 11))
            }

            Text("Recent decisions")
                .font(.system(size: 11, weight: .semibold))

            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    if viewModel.diagnostics.isEmpty {
                        Text("No decisions recorded yet.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(viewModel.diagnostics) { entry in
                            HStack(alignment: .top, spacing: 6) {
                                Text(entry.timeFormatted)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                                Text(entry.decision)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(color(for: entry.decision))
                                    .frame(width: 62, alignment: .leading)
                                Text(entry.reason)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 12) {
                Button("Copy Diagnostics") { viewModel.copyDiagnosticLog() }
                    .font(.system(size: 11))
                Button("Open Bluetooth Settings") { viewModel.openBluetoothSettings() }
                    .font(.system(size: 11))
                Button("Clear Activity") { viewModel.clearActivity() }
                    .font(.system(size: 11))
                Spacer()
                Button("Quit AudioHandoff") { viewModel.quitApp() }
                    .font(.system(size: 11))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func color(for decision: String) -> Color {
        switch decision {
        case "ERROR": return AHPalette.red
        case "BUSY", "MISMATCH": return AHPalette.orange
        case "CLAIMED", "CONNECTED": return AHPalette.green
        default: return .secondary
        }
    }
}
