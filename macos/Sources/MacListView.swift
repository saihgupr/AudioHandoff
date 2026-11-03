import SwiftUI

/// Section C: Mac / audio-target list — "where audio is playing".
/// No tier headers, no counters, no stale dump. One quiet caption when solo.
struct MacListView: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Macs")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(viewModel.macRows) { row in
                        MacRowView(row: row, viewModel: viewModel)
                    }
                }
            }
            .frame(maxHeight: 280)

            if !viewModel.hasRemoteMacs {
                HStack(spacing: 4) {
                    Text("No other Macs found on local network.")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)

                    Button("Rescan") {
                        viewModel.rescanPeers()
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.link)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
