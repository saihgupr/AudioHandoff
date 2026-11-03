import SwiftUI

/// Section B: managed-headphones hero strip — the visual anchor.
/// Sole owner of the headphone name in the popover.
struct HeadphoneHeroView: View {
    @ObservedObject var viewModel: MenubarViewModel

    var body: some View {
        if let hp = viewModel.heroHeadphone {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 40, height: 40)

                    Image(systemName: hp.iconName)
                        .font(.system(size: 18))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(Color.accentColor)
                        .ahPulse(hp.isConnected && viewModel.isPlaying)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(hp.name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    Text(viewModel.heroSubtitle)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(hp.isConnected ? Color.green.opacity(0.14) : Color.secondary.opacity(0.12), in: Capsule())
                        .foregroundStyle(hp.isConnected ? Color.green : Color.secondary)
                }

                Spacer(minLength: 4)

                if viewModel.isHeroConnecting {
                    ProgressView()
                        .scaleEffect(0.7)
                        .frame(width: 24, height: 24)
                } else if hp.isConnected {
                    Button {
                        viewModel.disconnect(device: hp)
                    } label: {
                        Text(viewModel.heroActionTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else {
                    Button {
                        viewModel.connect(device: hp)
                    } label: {
                        Text(viewModel.heroActionTitle)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
        } else {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.secondary.opacity(0.12))
                        .frame(width: 40, height: 40)

                    Image(systemName: "headphones")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("No headphones paired")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Pair headphones in Bluetooth Settings")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 4)
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.white.opacity(0.12), lineWidth: 1)
            )
        }
    }
}
