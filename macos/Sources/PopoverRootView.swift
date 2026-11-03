import SwiftUI

/// Blank-canvas popover root: A top bar, B hero OR D settings, C Mac list, E footer.
/// Replaces the old header-hero / now-playing-hero / banner / tiered-list stack.
struct PopoverRootView: View {
    @ObservedObject var viewModel: MenubarViewModel
    @State private var showSettings: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TopBarView(viewModel: viewModel)

            if showSettings {
                SettingsSheetView(viewModel: viewModel, showSettings: $showSettings)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                HeadphoneHeroView(viewModel: viewModel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))

                MacListView(viewModel: viewModel)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            Divider()

            FooterBarView(viewModel: viewModel, showSettings: $showSettings)
        }
        .padding(14)
        .frame(width: 380)
        .animation(.spring(response: 0.32, dampingFraction: 0.82), value: showSettings)
    }
}
