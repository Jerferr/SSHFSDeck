import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep menu bar agent alive if menu bar icon is visible; Launchpad click re-opens window.
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in sender.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                break
            }
        }
        sender.activate(ignoringOtherApps: true)
        return true
    }
}

@main
struct SSHFSDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var viewModel = AppViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("SSHFS Deck", id: "main") {
            ContentView(viewModel: viewModel)
        }
        .defaultSize(width: 780, height: 540)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("刷新主机列表") {
                    viewModel.refreshAll()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("手动添加服务器…") {
                    viewModel.showAddManualHost = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }

        MenuBarExtra(isInserted: Binding(
            get: { viewModel.preferences.showMenuBarExtra },
            set: { newValue in
                viewModel.setMenuBarExtraVisible(newValue)
            }
        )) {
            MenuBarView(viewModel: viewModel) {
                NSApp.activate(ignoringOtherApps: true)
                openWindow(id: "main")
                for window in NSApp.windows where window.title == "SSHFS Deck" {
                    window.makeKeyAndOrderFront(nil)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: viewModel.degradedCount > 0 ? "externaldrive.badge.exclamationmark" : (viewModel.mountedCount > 0 ? "externaldrive.fill.badge.checkmark" : "externaldrive"))
                if viewModel.degradedCount > 0 {
                    Text("\(viewModel.degradedCount)!")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                } else if viewModel.mountedCount > 0 {
                    Text("\(viewModel.mountedCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
