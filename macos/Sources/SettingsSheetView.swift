import SwiftUI

/// Section D: clean preferences view. Slides over the main content.
/// The ONLY place with settings controls; the ONLY place with port telemetry.
struct SettingsSheetView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @Binding var showSettings: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                        showSettings = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Back")

                Text("Settings")
                    .font(.system(size: 12, weight: .semibold))

                Spacer()
            }

            Toggle("Auto-Transfer When Playing", isOn: Binding(
                get: { viewModel.autoTransferWhenPlaying },
                set: { _ in viewModel.toggleAutoTransferWhenPlaying() }
            ))
            .font(.system(size: 12))

            if !viewModel.autoTransferWhenPlaying {
                Text("When off, this Mac will not take over automatically.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Show Notifications", isOn: Binding(
                get: { viewModel.showNotifications },
                set: { _ in viewModel.toggleNotifications() }
            ))
            .font(.system(size: 12))

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Toggle("Volume After Connection", isOn: Binding(
                        get: { viewModel.volumeEnabled },
                        set: { viewModel.setVolumeEnabled($0) }
                    ))
                    .font(.system(size: 12))

                    Spacer()

                    Text(viewModel.connectedDeviceVolume < 0 ? "Unchanged" : "\(Int(viewModel.connectedDeviceVolume))%")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                HStack(spacing: 8) {
                    Slider(value: Binding(
                        get: { viewModel.connectedDeviceVolume < 0 ? 70 : viewModel.connectedDeviceVolume },
                        set: { viewModel.setConnectedDeviceVolume($0) }
                    ), in: 0...100, step: 1)

                    Button("Reset") { viewModel.setConnectedDeviceVolume(-1) }
                        .font(.system(size: 11))
                        .buttonStyle(.link)
                }
            }

            Divider()
                .padding(.vertical, 2)

            HStack(spacing: 6) {
                Text(viewModel.settingsMeshLine)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()

                Spacer(minLength: 4)

                Button("Rescan") {
                    viewModel.rescanPeers()
                }
                .font(.system(size: 11))
                .buttonStyle(.link)
            }
        }
    }
}
