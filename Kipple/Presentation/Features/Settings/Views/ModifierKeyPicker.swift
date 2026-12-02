//
//  ModifierKeyPicker.swift
//  Kipple
//
//  Created by Kipple on 2025/10/13.
//

import SwiftUI
import AppKit

struct ModifierKeyPicker: View {
    @Binding var selection: NSEvent.ModifierFlags

    var body: some View {
        Picker("Open links in history", selection: Binding(
            get: { selection.rawValue }, set: { selection = NSEvent.ModifierFlags(rawValue: $0) }
        )) {
            Text("None").tag(UInt(0))
            Text("⌘ + Click").tag(NSEvent.ModifierFlags.command.rawValue)
            Text("⌥ + Click").tag(NSEvent.ModifierFlags.option.rawValue)
            let combined: NSEvent.ModifierFlags = [.command, .option]
            if selection == combined {
                Text("⌘⌥ + Click").tag(combined.rawValue)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }
}
