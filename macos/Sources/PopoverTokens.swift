import SwiftUI

// MARK: - Popover shared tokens (sole home of these two helpers)

/// Maps the view-model tint key onto SwiftUI colors.
func menuTintColor(_ tint: MenubarViewModel.MenuBarTint) -> Color {
    switch tint {
    case .automatic: return .primary
    case .secondary: return .secondary
    case .accent: return .accentColor
    case .green: return .green
    case .orange: return .orange
    case .red: return .red
    }
}

extension View {
    /// Pulses the symbol on macOS 14+, renders statically on macOS 13.
    @ViewBuilder
    func ahPulse(_ active: Bool) -> some View {
        if active {
            if #available(macOS 14, *) {
                self.symbolEffect(.pulse)
            } else {
                self
            }
        } else {
            self
        }
    }
}
