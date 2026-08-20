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
        .padding(.horizontal, 14)
        .padding(.bottom, 14)
        .padding(.top, 22) // Space for popover pointer beak
        .frame(width: 320)
        .background(
            TahoeGlassBackdrop(showArrow: true)
        )
    }
    
    // MARK: - Header
    
    private var headerSection: some View {
        HStack(alignment: .center, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.accentColor.opacity(0.35),
                                Color.accentColor.opacity(0.15)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 0.75)
                    )
                    .frame(width: 30, height: 30)
                
                Image(systemName: "headphones")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.accentColor)
                    .shadow(color: Color.accentColor.opacity(0.4), radius: 3, x: 0, y: 1)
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
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 1.5)
                    .background(Color.secondary.opacity(0.15))
                    .foregroundColor(.secondary)
                    .clipShape(Capsule())
            } else if viewModel.devices.contains(where: { $0.isConnected }) {
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 4.5, height: 4.5)
                        .shadow(color: Color.green.opacity(0.6), radius: 2, x: 0, y: 0)
                    Text("Active")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 1.5)
                .background(
                    Capsule()
                        .fill(Color.green.opacity(0.14))
                        .overlay(Capsule().strokeBorder(Color.green.opacity(0.3), lineWidth: 0.5))
                )
                .foregroundColor(.green)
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
                    .shadow(color: Color.accentColor.opacity(0.5), radius: 2)
                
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
        .padding(.vertical, 6.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCardBackground(cornerRadius: 8)
    }
    
    // MARK: - Devices Section
    
    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("AUDIO DEVICES")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.secondary.opacity(0.85))
                
                Spacer()
                
                let managedCount = viewModel.devices.filter { $0.isManaged }.count
                Text("\(managedCount) auto-managed")
                    .font(.system(size: 9.5))
                    .foregroundColor(.secondary.opacity(0.85))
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
                        VStack(spacing: 4) {
                            ForEach(viewModel.devices) { dev in
                                deviceRow(for: dev)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: viewModel.devices.count > 3 ? 140 : CGFloat(max(viewModel.devices.count * 45, 45)))
                }
            }
            .padding(5)
            .glassCardBackground(cornerRadius: 8)
        }
    }
    
    private func deviceRow(for dev: DeviceRowModel) -> some View {
        HStack(spacing: 8) {
            // Auto-switch toggle button (Checkbox)
            Button(action: {
                viewModel.toggleManaged(device: dev)
            }) {
                Image(systemName: dev.isManaged ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundColor(dev.isManaged ? .accentColor : .secondary.opacity(0.35))
                    .shadow(color: dev.isManaged ? Color.accentColor.opacity(0.4) : .clear, radius: 2)
            }
            .buttonStyle(.plain)
            .help(dev.isManaged ? "Included in automatic handoff" : "Click to include in automatic handoff")
            
            // Device Type Icon
            Image(systemName: dev.iconName)
                .font(.system(size: 13))
                .foregroundColor(dev.isConnected ? .accentColor : .primary.opacity(0.7))
                .frame(width: 18)
            
            // Device Info
            VStack(alignment: .leading, spacing: 1) {
                Text(dev.name)
                    .font(.system(size: 12, weight: dev.isConnected ? .semibold : .medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                if dev.isConnected {
                    Text("Connected")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.green)
                } else if dev.isManaged {
                    Text("Auto-switch enabled")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                } else {
                    Text("Paired")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary.opacity(0.6))
                }
            }
            
            Spacer()
            
            // Connect / Disconnect Action
            if viewModel.connectingDeviceId == dev.address {
                ProgressView()
                    .controlSize(.mini)
                    .frame(width: 54)
            } else if dev.isConnected {
                Button(action: {
                    viewModel.disconnect(device: dev)
                }) {
                    Text("Disconnect")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.red.opacity(0.15))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.red.opacity(0.3), lineWidth: 0.5)
                                )
                        )
                        .foregroundColor(.red)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: {
                    viewModel.connect(device: dev)
                }) {
                    Text("Connect")
                        .font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(Color.accentColor.opacity(0.15))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 0.5)
                                )
                        )
                        .foregroundColor(.accentColor)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(dev.isConnected ? Color.accentColor.opacity(0.09) : Color.clear)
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
                .opacity(0.2)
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
        .glassCardBackground(cornerRadius: 8)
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
                                .background(Color.secondary.opacity(0.18))
                                .foregroundColor(.secondary)
                                .clipShape(Capsule())
                        }
                    }
                }
            )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .glassCardBackground(cornerRadius: 8)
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
            Spacer()
            
            Button(action: {
                viewModel.quitApp()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 9.5))
                    Text("Quit")
                        .font(.system(size: 11))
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

// MARK: - Glass Card Modifier

private extension View {
    func glassCardBackground(cornerRadius: CGFloat) -> some View {
        self.background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.22),
                                    Color.white.opacity(0.06)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.6
                        )
                )
        )
    }
}

// MARK: - Tahoe Liquid Glass Backdrop

private struct TahoeGlassBackdrop: View {
    var showArrow: Bool = true
    
    var body: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                GlassEffectView(
                    style: .clear,
                    tintColor: NSColor(red: 0.02, green: 0.02, blue: 0.02, alpha: 0.89),
                    cornerRadius: 16
                )
            } else {
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, cornerRadius: 16)
                Color.black.opacity(0.4)
            }
            
            // macOS Golden Gate / Tahoe liquid glass light-reflection overlay
            LinearGradient(
                colors: [
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.06),
                    Color.clear,
                    Color.white.opacity(0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(PopoverBubbleShape(showArrow: showArrow))
        .overlay(
            PopoverBubbleShape(showArrow: showArrow)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.35),
                            Color.white.opacity(0.12),
                            Color.white.opacity(0.05),
                            Color.white.opacity(0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.75
                )
        )
        .ignoresSafeArea()
    }
}

// MARK: - PopoverBubbleShape (SmartClipboard Spec)

public struct PopoverBubbleShape: Shape {
    public var arrowHeight: CGFloat = 10
    public var arrowWidth: CGFloat = 24
    public var cornerRadius: CGFloat = 16
    public var showArrow: Bool
    
    public init(arrowHeight: CGFloat = 10, arrowWidth: CGFloat = 24, cornerRadius: CGFloat = 16, showArrow: Bool = true) {
        self.arrowHeight = arrowHeight
        self.arrowWidth = arrowWidth
        self.cornerRadius = cornerRadius
        self.showArrow = showArrow
    }
    
    public func path(in rect: CGRect) -> Path {
        if !showArrow {
            return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        }
        
        var path = Path()
        
        let minX = rect.minX
        let maxX = rect.maxX
        let minY = rect.minY + arrowHeight
        let maxY = rect.maxY
        
        let midX = rect.midX
        let arrowLeft = midX - arrowWidth / 2
        let arrowRight = midX + arrowWidth / 2
        
        // Start from top-left corner (after the radius)
        path.move(to: CGPoint(x: minX + cornerRadius, y: minY))
        
        // Go to left side of the arrow
        path.addLine(to: CGPoint(x: arrowLeft, y: minY))
        
        // Draw the gentle popover arrow using S-curves and a rounded cap
        let tipOffset: CGFloat = 2.2
        let tipHeightOffset: CGFloat = 1.3
        
        path.addCurve(
            to: CGPoint(x: midX - tipOffset, y: rect.minY + tipHeightOffset),
            control1: CGPoint(x: arrowLeft + 3.5, y: minY),
            control2: CGPoint(x: midX - 4.5, y: rect.minY + 2.5)
        )
        
        path.addQuadCurve(
            to: CGPoint(x: midX + tipOffset, y: rect.minY + tipHeightOffset),
            control: CGPoint(x: midX, y: rect.minY)
        )
        
        path.addCurve(
            to: CGPoint(x: arrowRight, y: minY),
            control1: CGPoint(x: midX + 4.5, y: rect.minY + 2.5),
            control2: CGPoint(x: arrowRight - 3.5, y: minY)
        )
        
        // Go to top-right corner before radius
        path.addLine(to: CGPoint(x: maxX - cornerRadius, y: minY))
        
        // Top-right corner arc
        path.addArc(
            center: CGPoint(x: maxX - cornerRadius, y: minY + cornerRadius),
            radius: cornerRadius,
            startAngle: Angle(radians: -Double.pi / 2),
            endAngle: Angle(radians: 0),
            clockwise: false
        )
        
        // Right side
        path.addLine(to: CGPoint(x: maxX, y: maxY - cornerRadius))
        
        // Bottom-right corner arc
        path.addArc(
            center: CGPoint(x: maxX - cornerRadius, y: maxY - cornerRadius),
            radius: cornerRadius,
            startAngle: Angle(radians: 0),
            endAngle: Angle(radians: Double.pi / 2),
            clockwise: false
        )
        
        // Bottom side
        path.addLine(to: CGPoint(x: minX + cornerRadius, y: maxY))
        
        // Bottom-left corner arc
        path.addArc(
            center: CGPoint(x: minX + cornerRadius, y: maxY - cornerRadius),
            radius: cornerRadius,
            startAngle: Angle(radians: Double.pi / 2),
            endAngle: Angle(radians: Double.pi),
            clockwise: false
        )
        
        // Left side
        path.addLine(to: CGPoint(x: minX, y: minY + cornerRadius))
        
        // Top-left corner arc
        path.addArc(
            center: CGPoint(x: minX + cornerRadius, y: minY + cornerRadius),
            radius: cornerRadius,
            startAngle: Angle(radians: Double.pi),
            endAngle: Angle(radians: -Double.pi / 2),
            clockwise: false
        )
        
        path.closeSubpath()
        return path
    }
}

// MARK: - GlassEffectView (macOS 26.0+)

@available(macOS 26.0, *)
private struct GlassEffectView: NSViewRepresentable {
    var style: NSGlassEffectView.Style = .regular
    var tintColor: NSColor? = nil
    var cornerRadius: CGFloat = 0
    
    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = style
        if cornerRadius > 0 {
            view.cornerRadius = cornerRadius
        }
        view.tintColor = tintColor
        return view
    }
    
    func updateNSView(_ nsView: NSGlassEffectView, context: Context) {
        nsView.style = style
        if cornerRadius > 0 {
            nsView.cornerRadius = cornerRadius
        }
        nsView.tintColor = tintColor
    }
}

// MARK: - VisualEffectView Fallback

private struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var cornerRadius: CGFloat = 0
    
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        if cornerRadius > 0 {
            view.wantsLayer = true
            view.layer?.cornerRadius = cornerRadius
            view.layer?.masksToBounds = true
        }
        return view
    }
    
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        if cornerRadius > 0 {
            nsView.layer?.cornerRadius = cornerRadius
        }
    }
}
