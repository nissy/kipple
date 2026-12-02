//
//  ModifierKeyPicker.swift
//  Kipple
//
//  Created by Kipple on 2025/10/13.
//

import SwiftUI
import AppKit

struct ModifierKeyPicker: View {
    @Binding var selection: Int

    private let allowedModifiers: NSEvent.ModifierFlags = [.command, .option]

    var body: some View {
        Picker("Open links in history", selection: $selection) {
            Text("None").tag(0)
            Text("⌘ + Click").tag(Int(NSEvent.ModifierFlags.command.rawValue))
            Text("⌥ + Click").tag(Int(NSEvent.ModifierFlags.option.rawValue))
            if currentSelection == allowedModifiers {
                Text("⌘⌥ + Click").tag(Int(allowedModifiers.rawValue))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .onAppear(perform: normalizeSelection)
        .onChange(of: selection) { _, _ in
            normalizeSelection()
        }
    }

    private var currentSelection: NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: UInt(selection)).intersection(allowedModifiers)
    }

    private func normalizeSelection() {
        let normalized = currentSelection
        if normalized.rawValue != UInt(selection) {
            selection = Int(normalized.rawValue)
        }
    }
}
