//
//  MenubarPopdownView.swift
//  AudioHandoff
//
//  Thin popover shell: hosts PopoverRootView (blank-canvas 5-section layout).
//  The 380pt sizing contract with AppDelegate is preserved here.
//

import SwiftUI
import AppKit

public struct MenubarPopdownView: View {
    @ObservedObject var viewModel: MenubarViewModel

    public init(viewModel: MenubarViewModel = .shared) {
        self.viewModel = viewModel
    }

    public var body: some View {
        PopoverRootView(viewModel: viewModel)
    }
}
