//
//  HotkeyRecorderView.swift
//  Kipple
//
//  Created by Kipple on 2025/06/29.
//

import SwiftUI
import Carbon

struct HotkeyRecorderField: View {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var keyCode: UInt16
    @Binding var modifierFlags: NSEvent.ModifierFlags
    var onUnmodifiedKey: (() -> Void)?
    let onCommit: (UInt16, NSEvent.ModifierFlags) -> Void
    @State private var isRecording = false
    
    var body: some View {
        HStack(spacing: 6) {
            Button {
                isRecording = true
                NotificationCenter.default.post(name: NSNotification.Name("SuspendGlobalHotkeyCapture"), object: nil)
            } label: {
                Group {
                    if isRecording {
                        Text("Press shortcut…")
                    } else if shortcutText.isEmpty {
                        Text("Not assigned")
                    } else {
                        Text(verbatim: shortcutText)
                    }
                }
                .frame(minWidth: 106)
            }
            .help("Click the shortcut field to change it. Clear disables the shortcut.")
            Button("Clear") {
                guard isEnabled else { return }
                keyCode = 0
                modifierFlags = .init()
                onCommit(0, [])
                isRecording = false
                NotificationCenter.default.post(
                    name: NSNotification.Name("ResumeGlobalHotkeyCapture"),
                    object: nil
                )
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(shortcutText.isEmpty)
        }
        .background(KeyEventHandler(isRecording: $isRecording) { code, flags in
            if flags.isEmpty, let onUnmodifiedKey {
                onUnmodifiedKey()
                return
            }
            keyCode = code
            modifierFlags = flags
            onCommit(code, flags)
        })
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { isRecording = false }
        }
        .onChange(of: isRecording) { _, recording in
            if !recording {
                NotificationCenter.default.post(
                    name: NSNotification.Name("ResumeGlobalHotkeyCapture"),
                    object: nil
                )
            }
        }
        .onDisappear {
            if isRecording {
                isRecording = false
            }
            NotificationCenter.default.post(
                name: NSNotification.Name("ResumeGlobalHotkeyCapture"),
                object: nil
            )
        }
    }

    private var shortcutText: String {
        guard keyCode != 0 || !modifierFlags.isEmpty else { return "" }
        var text = ""
        if modifierFlags.contains(.control) { text += "⌃" }
        if modifierFlags.contains(.option) { text += "⌥" }
        if modifierFlags.contains(.shift) { text += "⇧" }
        if modifierFlags.contains(.command) { text += "⌘" }
        return text + (Self.keyNames[keyCode] ?? "[\(keyCode)]")
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`",
        51: "⌫", 53: "⎋", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
}

struct KeyEventHandler: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var isRecording: Bool
    let onCommit: (UInt16, NSEvent.ModifierFlags) -> Void
    
    func makeNSView(context: Context) -> NSView {
        let view = KeyCaptureView()
        configure(view)
        return view
    }

    private func configure(_ view: KeyCaptureView) {
        view.onKeyDown = { event in
            if isEnabled && isRecording {
                onCommit(event.keyCode, event.modifierFlags.intersection([.command, .control, .option, .shift]))
                isRecording = false
                NotificationCenter.default.post(name: NSNotification.Name("ResumeGlobalHotkeyCapture"), object: nil)
                return true
            }
            return false
        }
        view.onFocusLost = {
            if isRecording {
                isRecording = false
            }
        }
    }
    
    func updateNSView(_ nsView: NSView, context: Context) {
        if let view = nsView as? KeyCaptureView {
            configure(view)
            view.isActive = isEnabled && isRecording
        }
    }
}

final class KeyCaptureView: NSView {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onFocusLost: (() -> Void)?
    var isActive = false {
        didSet {
            if isActive {
                window?.makeFirstResponder(self)
                installLocalMonitor()
                installFocusObservers()
            } else {
                removeLocalMonitor()
                removeFocusObservers()
            }
        }
    }
    private var localMonitor: Any?
    private var windowResignObserver: NSObjectProtocol?
    private var appResignObserver: NSObjectProtocol?
    
    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if isActive {
            window?.makeFirstResponder(self)
            installLocalMonitor()
            installFocusObservers()
        }
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign {
            finishRecordingIfFocusLost()
        }
        return didResign
    }
    
    override func keyDown(with event: NSEvent) {
        if isActive, onKeyDown?(event) ?? false {
            return
        }
        super.keyDown(with: event)
    }

    private func installLocalMonitor() {
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if self.isActive, self.onKeyDown?(event) == true {
                return nil // consume
            }
            return event
        }
    }

    private func removeLocalMonitor() {
        if let m = localMonitor {
            NSEvent.removeMonitor(m)
            localMonitor = nil
        }
    }

    private func installFocusObservers() {
        removeFocusObservers()

        if let window {
            windowResignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.finishRecordingIfFocusLost()
                }
            }
        }

        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finishRecordingIfFocusLost()
            }
        }
    }

    private func removeFocusObservers() {
        if let observer = windowResignObserver {
            NotificationCenter.default.removeObserver(observer)
            windowResignObserver = nil
        }
        if let observer = appResignObserver {
            NotificationCenter.default.removeObserver(observer)
            appResignObserver = nil
        }
    }

    private func finishRecordingIfFocusLost() {
        guard isActive else { return }
        onFocusLost?()
    }

    isolated deinit {
        removeLocalMonitor()
        removeFocusObservers()
    }
}
