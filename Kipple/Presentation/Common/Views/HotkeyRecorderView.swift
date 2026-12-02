//
//  HotkeyRecorderView.swift
//  Kipple
//
//  Created by Kipple on 2025/06/29.
//

import SwiftUI
import Carbon

@MainActor
private final class ShortcutRecording: ObservableObject {
    static let shared = ShortcutRecording()
    @Published private(set) var active: UUID?

    func start(_ id: UUID) {
        let shouldSuspend = active == nil
        active = id
        if shouldSuspend {
            NotificationCenter.default.post(name: Notification.Name("SuspendGlobalHotkeyCapture"), object: nil)
        }
    }

    func finish(_ id: UUID) {
        guard active == id else { return }
        active = nil
        NotificationCenter.default.post(name: Notification.Name("ResumeGlobalHotkeyCapture"), object: nil)
    }
}

struct HotkeyRecorderField: View {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var keyCode: UInt16
    @Binding var modifierFlags: NSEvent.ModifierFlags
    var allowsRecording = true
    var onMissingModifier: (() -> Void)?
    let onCommit: (UInt16, NSEvent.ModifierFlags) -> Void
    @ObservedObject private var recording = ShortcutRecording.shared
    @State private var id = UUID()
    private var isRecording: Bool { recording.active == id }
    
    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording.start(id)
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
            .disabled(!allowsRecording)
            .help("Click the shortcut field to change it. Clear disables the shortcut.")
            Button("Clear") {
                guard isEnabled else { return }
                keyCode = 0
                modifierFlags = .init()
                onCommit(0, [])
                recording.finish(id)
            }
            .buttonStyle(.borderless)
            .font(.caption)
            .disabled(shortcutText.isEmpty)
        }
        .background(KeyEventHandler(isRecording: Binding(
            get: { isRecording }, set: { if !$0 { recording.finish(id) } }
        )) { code, flags in
            if flags.isDisjoint(with: KeyCombination.globalModifiers), let onMissingModifier {
                onMissingModifier()
                return
            }
            keyCode = code
            modifierFlags = flags
            onCommit(code, flags)
        }.disabled(!allowsRecording))
        .onChange(of: isEnabled && allowsRecording) { _, enabled in
            if !enabled { recording.finish(id) }
        }
        .onDisappear { recording.finish(id) }
    }

    private var shortcutText: String {
        KeyCombination(keyCode: keyCode, modifiers: modifierFlags).displayName
    }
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
                return true
            }
            return false
        }
        view.onFocusLost = {
            if isRecording {
                DispatchQueue.main.async { isRecording = false }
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
            guard oldValue != isActive else { return }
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
