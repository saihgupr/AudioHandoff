import SwiftUI

/// Section A: minimal top bar — title + status pill left, master toggle right.
/// Nothing else lives here: no subtitles, no counters, no media.
struct TopBarView: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        HStack(spacing: 8) {
            Text("AudioHandoff")
                .font(.system(size: 13, weight: .semibold))

            Text(viewModel.topBarPillText)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(viewModel.isEnabled ? Color.green.opacity(0.14) : Color.secondary.opacity(0.12), in: Capsule())
                .foregroundStyle(viewModel.isEnabled ? Color.green : Color.secondary)

            Spacer(minLength: 4)

            Toggle("", isOn: Binding(
                get: { viewModel.isEnabled },
                set: { _ in viewModel.toggleEnabled() }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
            .help(viewModel.isEnabled ? "Pause automatic handoff" : "Resume automatic handoff")
        }
    }
}
