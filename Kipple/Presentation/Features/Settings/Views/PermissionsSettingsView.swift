//
//  PermissionsSettingsView.swift
//  Kipple
//
//  Created by Kipple on 2025/10/13.
//

import SwiftUI
import AppKit
import CoreGraphics
import ApplicationServices

struct PermissionsSettingsView: View {
    @State private var hasScreenCapturePermission = CGPreflightScreenCaptureAccess()
    @State private var hasAccessibilityPermission = AXIsProcessTrusted()
    @State private var permissionPollingTimer: Timer?
    @ObservedObject private var clipboardReader = ClipboardReader.shared

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsLayoutMetrics.sectionSpacing) {
            permissionSection("Screen & System Audio Recording",
                              granted: hasScreenCapturePermission,
                              usage: "settings.permission.screen.help",
                              action: requestPermissionAgain)
                .id(SettingsSection.screenRecording)
            permissionSection(AccessibilityPermissionLabel.title,
                              granted: hasAccessibilityPermission,
                              usage: "settings.permission.accessibility.help",
                              action: requestAccessibilityPermission)
                .id(SettingsSection.accessibility)
            SettingsGroup("Clipboard Access") {
                HStack {
                    Text(clipboardStatus).foregroundStyle(.secondary)
                    Spacer()
                    Button("Check Clipboard Access") { _ = clipboardReader.read(retry: true) }
                        .disabled(clipboardReader.accessBehavior == .alwaysDeny)
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Text("settings.permission.clipboard.help").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("If a permission change does not take effect") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("settings.permission.recovery.help")
                    Text("settings.permission.recovery.entry")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 5)
            }
        }
        .onAppear(perform: startPermissionPolling)
        .onDisappear(perform: stopPermissionPolling)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private func permissionSection(
        _ title: LocalizedStringKey,
        granted: Bool,
        usage: LocalizedStringKey,
        action: @escaping () -> Void
    ) -> some View {
        SettingsGroup(title) {
            HStack {
                PermissionStatusBadge(isGranted: granted)
                Spacer()
                Button(granted ? "Open System Settings" : "Request Permission", action: action)
            }
            Text(usage).font(.caption).foregroundStyle(.secondary)
        }
    }

    private var clipboardStatus: LocalizedStringKey {
        if clipboardReader.readFailed { return "Clipboard could not be read. Check access and try again." }
        switch clipboardReader.accessBehavior {
        case .alwaysAllow: return "Clipboard reading is allowed"
        case .alwaysDeny: return "Clipboard reading is blocked"
        case .ask: return "macOS asks before reading"
        default: return "Controlled by macOS"
        }
    }

    @MainActor
    private func refreshScreenCapturePermission() {
        let granted = CGPreflightScreenCaptureAccess()
        if granted != hasScreenCapturePermission {
            hasScreenCapturePermission = granted
        }
    }

    @MainActor
    private func refreshAccessibilityPermission() {
        let granted = AXIsProcessTrusted()
        if granted != hasAccessibilityPermission {
            hasAccessibilityPermission = granted
        }
    }

    @MainActor
    private func refreshPermissions() {
        refreshScreenCapturePermission()
        refreshAccessibilityPermission()
        clipboardReader.refreshAccess()
        SystemDiagnostics.permissions(
            screenCapture: hasScreenCapturePermission,
            accessibility: hasAccessibilityPermission,
            clipboard: clipboardReader.accessBehavior
        )
    }

    private func openSystemSettings() {
        startPermissionPolling()
        ScreenRecordingPermissionOpener.openSystemSettings()
    }

    private func requestPermissionAgain() {
        if hasScreenCapturePermission {
            openSystemSettings()
            return
        }

        startPermissionPolling()
        let didPrompt = CGRequestScreenCaptureAccess()
        if !didPrompt {
            openSystemSettings()
        }
    }

    @MainActor
    private func openAccessibilityPreferences() {
        startPermissionPolling()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    private func requestAccessibilityPermission() {
        if hasAccessibilityPermission {
            openAccessibilityPreferences()
            return
        }

        startPermissionPolling()
        let options: [CFString: Bool] = ["AXTrustedCheckOptionPrompt" as CFString: true]
        let didPrompt = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if !didPrompt {
            openAccessibilityPreferences()
        }
    }

    private func startPermissionPolling() {
        permissionPollingTimer?.invalidate()
        permissionPollingTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { _ in
            Task { @MainActor in
                refreshPermissions()
            }
        }
        if let timer = permissionPollingTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshPermissions()
    }

    private func stopPermissionPolling() {
        permissionPollingTimer?.invalidate()
        permissionPollingTimer = nil
    }
}

enum AccessibilityPermissionLabel {
    static var title: LocalizedStringKey {
        if #available(macOS 27.0, *) {
            return "Device Control and Data Access"
        }
        return "Accessibility"
    }
}

extension Notification.Name {
    static let screenRecordingPermissionRequested = Notification.Name("ScreenRecordingPermissionRequested")
    static let queuePastePermissionRequested = Notification.Name("QueuePastePermissionRequested")
}

// MARK: - PermissionStatusBadge

struct PermissionStatusBadge: View {
    let isGranted: Bool

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(isGranted ? Color.green : Color.orange)
                .frame(width: 10, height: 10)

            Text(isGranted ? "Granted" : "Not Granted")
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.secondary.opacity(0.12))
        )
    }
}
