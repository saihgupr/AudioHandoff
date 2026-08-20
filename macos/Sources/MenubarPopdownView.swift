import SwiftUI
import AppKit

public struct MenubarPopdownView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @State private var isActivityExpanded: Bool = false
    
    public init(viewModel: MenubarViewModel = .shared) {
        self.viewModel = viewModel
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // MARK: - 1. Header & Master Switch
            headerSection
            
            // MARK: - 2. Live Media / Mesh Status Card
            liveStatusCard
            
            // MARK: - 3. Audio Devices Card
            devicesSection
            
            // MARK: - 4. Preferences Card (Control Center Style)
            preferencesSection
            
            // MARK: - 5. Activity Log (Collapsible)
            activitySection
            
            // MARK: - 6. Footer
            footerSection
        }
        .padding(12)
        .frame(width: 300)
        .background(VisualEffectBackground())
    }
    
    // MARK: - Header
    
    private var headerSection: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 28, height: 28)
                
                Image(systemName: "headphones")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
            }
            
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("AudioHandoff")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                    
                    statusPill
                }
                
                Text("Automatic audio handoff")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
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
    
    private var statusPill: some View {
        Group {
            if !viewModel.isEnabled {
                Text("Off")
                    .font(.system(size: 9.5, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.15))
                    .foregroundColor(.secondary)
                    .clipShape(Capsule())
            } else if viewModel.devices.contains(where: { $0.isConnected }) {
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 4.5, height: 4.5)
                    Text("Active")
                        .font(.system(size: 9.5, weight: .medium))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.green.opacity(0.12))
                .foregroundColor(.green)
                .clipShape(Capsule())
            } else {
                Text("Standby")
                    .font(.system(size: 9.5, weight: .medium))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.primary.opacity(0.06))
                    .foregroundColor(.secondary)
                    .clipShape(Capsule())
            }
        }
    }
    
    // MARK: - Live Status Card
    
    private var liveStatusCard: some View {
        HStack(spacing: 7) {
            if viewModel.isPlaying {
                Image(systemName: "waveform")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.accentColor)
                
                Text(viewModel.currentMedia)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.secondary)
                
                Text("Mesh Network Standby")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                
                Spacer()
                
                Text("UDP Active")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
                )
        )
    }
    
    // MARK: - Devices Section
    
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("AUDIO DEVICES")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary)
                
                Spacer()
                
                let managedCount = viewModel.devices.filter { $0.isManaged }.count
                Text("\(managedCount) auto-managed")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 2)
            
            VStack(spacing: 0) {
                if viewModel.devices.isEmpty {
                    HStack {
                        Spacer()
                        VStack(spacing: 3) {
                            Image(systemName: "headphones")
                                .font(.system(size: 16))
                                .foregroundColor(.secondary.opacity(0.5))
                            Text("No paired audio headphones found")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 10)
                        Spacer()
                    }
                } else {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 2) {
                            ForEach(viewModel.devices) { dev in
                                deviceRow(for: dev)
                            }
                        }
                    }
                    .frame(maxHeight: viewModel.devices.count > 3 ? 130 : CGFloat(viewModel.devices.count * 38))
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
                    )
            )
        }
    }
    
    private func deviceRow(for dev: DeviceRowModel) -> some View {
        HStack(spacing: 7) {
            // Auto-switch toggle button (Checkbox)
            Button(action: {
                viewModel.toggleManaged(device: dev)
            }) {
                Image(systemName: dev.isManaged ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundColor(dev.isManaged ? .accentColor : .secondary.opacity(0.35))
            }
            .buttonStyle(.plain)
            .help(dev.isManaged ? "Included in automatic handoff" : "Click to include in automatic handoff")
            
            // Device Type Icon
            Image(systemName: dev.iconName)
                .font(.system(size: 12))
                .foregroundColor(dev.isConnected ? .accentColor : .primary.opacity(0.65))
                .frame(width: 16)
            
            // Device Info
            VStack(alignment: .leading, spacing: 0.5) {
                Text(dev.name)
                    .font(.system(size: 11.5, weight: dev.isConnected ? .semibold : .regular))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                if dev.isConnected {
                    Text("Connected")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(.green)
                } else if dev.isManaged {
                    Text("Auto-switch enabled")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                } else {
                    Text("Paired")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary.opacity(0.6))
                }
            }
            
            Spacer()
            
            // Connect / Disconnect Action
            if viewModel.connectingDeviceId == dev.address {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 48)
            } else if dev.isConnected {
                Button(action: {
                    viewModel.disconnect(device: dev)
                }) {
                    Text("Disconnect")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(Color.red.opacity(0.1))
                        .foregroundColor(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Button(action: {
                    viewModel.connect(device: dev)
                }) {
                    Text("Connect")
                        .font(.system(size: 10, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.accentColor.opacity(0.12))
                        .foregroundColor(.accentColor)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(dev.isConnected ? Color.accentColor.opacity(0.06) : Color.clear)
        )
    }
    
    // MARK: - Preferences Section
    
    private var preferencesSection: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "bell.badge")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 16)
                
                Text("Show Notifications")
                    .font(.system(size: 11.5))
                    .foregroundColor(.primary)
                
                Spacer()
                
                Toggle("", isOn: Binding(
                    get: { viewModel.showNotifications },
                    set: { _ in viewModel.toggleNotifications() }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            
            Divider()
                .opacity(0.3)
                .padding(.horizontal, 4)
            
            HStack {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .frame(width: 16)
                
                Text("Launch at Login")
                    .font(.system(size: 11.5))
                    .foregroundColor(.primary)
                
                Spacer()
                
                Toggle("", isOn: Binding(
                    get: { viewModel.isLaunchAtLogin },
                    set: { _ in viewModel.toggleLaunchAtLogin() }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.mini)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
        }
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
                )
        )
    }
    
    // MARK: - Activity Section
    
    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 3) {
            DisclosureGroup(
                isExpanded: $isActivityExpanded,
                content: {
                    VStack(alignment: .leading, spacing: 3) {
                        if viewModel.recentEvents.isEmpty {
                            Text("No recent activity")
                                .font(.system(size: 9.5))
                                .foregroundColor(.secondary)
                                .padding(.vertical, 3)
                        } else {
                            ForEach(viewModel.recentEvents.prefix(4), id: \.self) { evt in
                                Text(cleanEventString(evt))
                                    .font(.system(size: 9.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            
                            HStack {
                                Spacer()
                                Button("Clear") {
                                    viewModel.clearActivity()
                                }
                                .font(.system(size: 9.5, weight: .medium))
                                .buttonStyle(.plain)
                                .foregroundColor(.accentColor)
                            }
                            .padding(.top, 1)
                        }
                    }
                    .padding(.top, 2)
                },
                label: {
                    HStack {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        Text("Recent Activity")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                        
                        Spacer()
                        
                        if !viewModel.recentEvents.isEmpty {
                            Text("\(viewModel.recentEvents.count)")
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.15))
                                .foregroundColor(.secondary)
                                .clipShape(Capsule())
                        }
                    }
                }
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.primary.opacity(0.05), lineWidth: 0.5)
                )
        )
    }
    
    private func cleanEventString(_ raw: String) -> String {
        return raw.replacingOccurrences(of: "🎧 ", with: "")
            .replacingOccurrences(of: "📡 ", with: "")
            .replacingOccurrences(of: "🎵 ", with: "")
            .replacingOccurrences(of: "⏸️ ", with: "")
            .replacingOccurrences(of: "⏹️ ", with: "")
            .replacingOccurrences(of: "❌ ", with: "")
            .replacingOccurrences(of: "⚠️ ", with: "")
    }
    
    // MARK: - Footer
    
    private var footerSection: some View {
        HStack {
            Text("AudioHandoff 1.0")
                .font(.system(size: 9.5))
                .foregroundColor(.secondary.opacity(0.6))
            
            Spacer()
            
            Button(action: {
                viewModel.quitApp()
            }) {
                HStack(spacing: 3) {
                    Image(systemName: "power")
                        .font(.system(size: 9.5))
                    Text("Quit")
                        .font(.system(size: 10.5))
                }
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q", modifiers: .command)
        }
        .padding(.horizontal, 2)
        .padding(.top, 1)
    }
}

// MARK: - Visual Effect View

private struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
