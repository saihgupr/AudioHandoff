import SwiftUI
import AudioHandoffPresentation

// MARK: - Palette (values taken from design/popover-v2.html)

enum AHPalette {
    static let blue = Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255)
    static let green = Color(red: 40 / 255, green: 200 / 255, blue: 64 / 255)
    static let orange = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)
    static let red = Color(red: 255 / 255, green: 69 / 255, blue: 58 / 255)

    static let quiet = Color.primary.opacity(0.055)
    static let hover = Color.primary.opacity(0.07)
    static let separator = Color.primary.opacity(0.10)
}

/// Hooks the content needs. The live popover wires these to `PopoverStore`;
/// the gallery passes no-ops so every state can be rendered without hardware.
struct PopoverActions {
    var send: (String) -> Void = { _ in }
    var performAction: (PopoverActionID) -> Void = { _ in }
    var performMessage: (MessageAction) -> Void = { _ in }
    var resume: () -> Void = {}
    var openSettings: (SettingsTab) -> Void = { _ in }
    var copyName: () -> Void = {}
    var togglePaused: () -> Void = {}

    static let inert = PopoverActions()
}

private extension View {
    /// macOS gives the first focusable control a blue halo as soon as the popover
    /// opens, which lands on “⋯” and reads as a stray selection. The design has no
    /// focus ring, so it is suppressed here; keyboard focus still works, it just has
    /// no halo until a designed focus indicator exists.
    @ViewBuilder
    func ahWithoutFocusHalo() -> some View {
        if #available(macOS 14.0, *) {
            self.focusEffectDisabled()
        } else {
            self
        }
    }
}

/// The whole popover. 320pt wide, height follows the decision.
struct PopoverContent: View {
    let model: PopoverModel
    var actions: PopoverActions = .inert

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.isPaused {
                PausedBanner(resume: actions.resume)
                    .padding(.bottom, 9)
            }

            if let hero = model.hero {
                HeroRow(hero: hero, isPaused: model.isPaused, actions: actions)
                    .padding(.bottom, 11)
            }

            if let coach = model.coach {
                CoachCard(coach: coach) { actions.openSettings(.headphones) }
            }

            if let action = model.action {
                ActionBar(action: action) { actions.performAction(action.id) }
            }

            if let quiet = model.quiet {
                Text(quiet)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }

            if let title = model.targetsTitle {
                TargetsSection(title: title, targets: model.targets, send: actions.send)
            }

            if let message = model.message {
                MessageCard(message: message) { actions.performMessage($0) }
                    .padding(.top, 9)
            }
        }
        .padding(12)
        .frame(width: 320, alignment: .leading)
        .fixedSize(horizontal: true, vertical: true)
        .ahWithoutFocusHalo()
        .animation(.easeOut(duration: 0.16), value: model)
    }
}

struct PopoverView: View {
    @ObservedObject var store: PopoverStore

    var body: some View {
        PopoverContent(
            model: store.model,
            actions: PopoverActions(
                send: { store.send(to: $0) },
                performAction: { store.perform($0) },
                performMessage: { store.performMessageAction($0) },
                resume: { store.resume() },
                openSettings: { store.openSettings($0) },
                copyName: { store.copyHeadphoneName() },
                togglePaused: { store.togglePaused() }
            )
        )
    }
}

// MARK: - Hero (the object is the header)

private struct HeroRow: View {
    let hero: HeroModel
    let isPaused: Bool
    let actions: PopoverActions

    private var tint: Color {
        switch hero.tone {
        case .blue: return AHPalette.blue
        case .green: return AHPalette.green
        case .orange: return AHPalette.orange
        case .red: return AHPalette.red
        case .muted: return .secondary
        }
    }

    private var fill: Color {
        switch hero.tone {
        case .blue: return AHPalette.blue.opacity(0.14)
        case .green: return AHPalette.green.opacity(0.15)
        case .orange: return AHPalette.orange.opacity(0.16)
        case .red: return AHPalette.red.opacity(0.16)
        case .muted: return AHPalette.quiet
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(fill)
                Image(systemName: hero.symbolName)
                    .font(.system(size: 23, weight: .regular))
                    .foregroundStyle(tint)
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 1) {
                Text(hero.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 5) {
                    if hero.showsPlayingDot {
                        Circle()
                            .fill(AHPalette.green)
                            .frame(width: 5, height: 5)
                    }
                    Text(hero.metaText)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 0) {
                MoreButton(isPaused: isPaused, actions: actions)
                Spacer(minLength: 0)
            }
            .frame(height: 50)
        }
        .padding(.top, 1)
    }
}

/// The prototype's 22pt “⋯”, backed by a real NSMenu so the popup is native.
private struct MoreButton: View {
    let isPaused: Bool
    let actions: PopoverActions

    @State private var handler = MenuHandler()
    @State private var anchor: NSView?

    var body: some View {
        Button {
            guard let anchor else { return }
            let menu = NSMenu()
            handler.actions = [actions.copyName, actions.togglePaused, { actions.openSettings(.general) }]
            let titles = [
                Copy.copyHeadphoneName,
                isPaused ? Copy.resumeAutomatic : Copy.pauseAutomatic,
                Copy.settings
            ]
            for (index, title) in titles.enumerated() {
                if index == 2 { menu.addItem(.separator()) }
                let item = NSMenuItem(title: title, action: #selector(MenuHandler.fire(_:)), keyEquivalent: "")
                item.tag = index
                item.target = handler
                menu.addItem(item)
            }
            // Context-menu placement follows the click, which is exactly where the user is.
            NSMenu.popUpContextMenu(menu, with: NSApp.currentEvent ?? NSEvent(), for: anchor)
        } label: {
            Text("⋯")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(MenuAnchor { anchor = $0 })
        .accessibilityLabel("More actions")
    }
}

private final class MenuHandler: NSObject {
    var actions: [() -> Void] = []

    @objc func fire(_ sender: NSMenuItem) {
        guard sender.tag >= 0, sender.tag < actions.count else { return }
        actions[sender.tag]()
    }
}

private struct MenuAnchor: NSViewRepresentable {
    let onView: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { onView(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

// MARK: - Paused banner

private struct PausedBanner: View {
    let resume: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(AHPalette.orange)
            Text(Copy.pausedBanner)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Resume", action: resume)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(AHPalette.blue)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 9)
        .background(AHPalette.orange.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(AHPalette.orange.opacity(0.30), lineWidth: 0.5)
        )
    }
}

// MARK: - Coach

private struct CoachCard: View {
    let coach: CoachModel
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(coach.title)
                .font(.system(size: 12, weight: .semibold))
            Text(coach.body)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
                .padding(.bottom, 9)

            Button(action: choose) {
                Text(coach.actionTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(AHPalette.quiet, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(AHPalette.separator, lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AHPalette.quiet, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AHPalette.separator, lineWidth: 0.5)
        )
    }
}

// MARK: - The state's one verb

private struct ActionBar: View {
    let action: PopoverActionModel
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 7) {
                if action.isBusy { Spinner() }
                Text(action.title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 32)
            .foregroundStyle(action.kind == .primary ? Color.white : Color.primary)
            .background(
                action.kind == .primary ? AHPalette.blue : AHPalette.quiet,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(action.kind == .secondary ? AHPalette.separator : .clear, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.title)
    }
}

private struct Spinner: View {
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            .foregroundStyle(.secondary)
            .frame(width: 11, height: 11)
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.7).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

// MARK: - Targets, not rows

private struct TargetsSection: View {
    let title: String
    let targets: [TargetModel]
    let send: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(.tertiary)
                .padding(.leading, 1)
                .padding(.top, 11)

            TargetWrapLayout(spacing: 6, minimumWidth: 64) {
                ForEach(targets) { target in
                    TargetTile(target: target) { send(target.id) }
                }
            }
            .padding(.top, 8)
        }
    }
}

private struct TargetTile: View {
    let target: TargetModel
    let activate: () -> Void

    var body: some View {
        Button(action: activate) {
            VStack(spacing: 3) {
                Image(systemName: target.symbolName)
                    .font(.system(size: 15, weight: .regular))
                    .frame(height: 18)
                    .foregroundStyle(target.isActive ? AHPalette.green : Color.secondary)

                Text(target.name)
                    .font(.system(size: 9.5))
                    .foregroundStyle(target.isActive ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 4)
            .padding(.top, 7)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity)
            .background(
                target.isActive ? AHPalette.green.opacity(0.13) : AHPalette.quiet,
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        target.isActive ? AHPalette.green.opacity(0.42) : AHPalette.separator,
                        lineWidth: 0.5
                    )
            )
            .overlay(alignment: .topTrailing) {
                if target.isPlaying {
                    Circle()
                        .fill(AHPalette.green)
                        .frame(width: 4, height: 4)
                        .padding(.top, 6)
                        .padding(.trailing, 7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target.isDisabled)
        .opacity(target.isDimmed ? (target.isStale ? 0.42 : 0.45) : 1)
        .accessibilityLabel(target.accessibilityLabel)
    }
}

/// Equal-width, wrapping tiles: `flex: 1 1 64px` from the prototype.
private struct TargetWrapLayout: Layout {
    var spacing: CGFloat
    var minimumWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = proposal.width ?? 296
        let rowIndices = rows(for: width, count: subviews.count)
        var height: CGFloat = 0
        for (index, row) in rowIndices.enumerated() {
            if index > 0 { height += spacing }
            let width = itemWidth(for: row.count, width: width)
            height += row.map {
                subviews[$0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }.max() ?? 0
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let rowIndices = rows(for: bounds.width, count: subviews.count)
        var y = bounds.minY
        for (index, row) in rowIndices.enumerated() {
            if index > 0 { y += spacing }
            let width = itemWidth(for: row.count, width: bounds.width)
            let rowHeight = row.map {
                subviews[$0].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
            }.max() ?? 0
            for (offset, subviewIndex) in row.enumerated() {
                let x = bounds.minX + CGFloat(offset) * (width + spacing)
                subviews[subviewIndex].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: rowHeight)
                )
            }
            y += rowHeight
        }
    }

    private func itemWidth(for count: Int, width: CGFloat) -> CGFloat {
        guard count > 0 else { return width }
        return (width - spacing * CGFloat(count - 1)) / CGFloat(count)
    }

    private func rows(for width: CGFloat, count: Int) -> [[Int]] {
        guard count > 0 else { return [] }
        let perRow = max(1, min(count, Int((width + spacing) / (minimumWidth + spacing))))
        return stride(from: 0, to: count, by: perRow).map {
            Array($0..<min($0 + perRow, count))
        }
    }
}

// MARK: - Exceptions own their recovery

private struct MessageCard: View {
    let message: MessageModel
    let perform: (MessageAction) -> Void

    private var tint: Color {
        message.kind == .failure ? AHPalette.red : AHPalette.orange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
                Text(message.title)
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text(message.body)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            HStack(spacing: 10) {
                Button {
                    perform(message.primaryAction)
                } label: {
                    Text(message.primaryTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(AHPalette.quiet, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(AHPalette.separator, lineWidth: 0.5)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    perform(message.secondaryAction)
                } label: {
                    Text(message.secondaryTitle)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(AHPalette.blue)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.top, 8)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(tint.opacity(0.30), lineWidth: 0.5)
        )
    }
}
