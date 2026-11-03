import SwiftUI

/// Section E: ultra-clean 32pt footer — mesh dot + terse state left,
/// icon-only Settings + Quit right. The ONLY settings trigger in the popover.
struct FooterBarView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @Binding var showSettings: Bool

    @State private var settingsHovered: Bool = false
    @State private var quitHovered: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(menuTintColor(viewModel.meshHealthTint))
                .frame(width: 7, height: 7)

            Text(viewModel.footerMeshText)
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    showSettings.toggle()
                }
            } label: {
                Image(systemName: showSettings ? "gearshape.fill" : "gearshape")
                    .font(.system(size: 12))
                    .foregroundStyle(showSettings ? Color.accentColor : Color.secondary)
                    .padding(4)
                    .background(settingsHovered ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showSettings ? "Close Settings" : "Settings")
            .onHover { settingsHovered = $0 }

            Button {
                viewModel.quitApp()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(4)
                    .background(quitHovered ? Color.primary.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Quit AudioHandoff")
            .onHover { quitHovered = $0 }
        }
        .frame(minHeight: 32)
    }
}
