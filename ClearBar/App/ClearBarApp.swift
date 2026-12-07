import AppKit
import SwiftUI

@main
struct ClearBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store = ClearBarStore.shared

    var body: some Scene {
        MenuBarExtra(isInserted: $store.isMenuBarIconVisible) {
            PopoverRootView(store: store)
                .onAppear {
                    appDelegate.bind(store: store)
                }
        } label: {
            Image("MenuBarIcon")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private weak var store: ClearBarStore?
    private let hotKeyManager = GlobalHotKeyManager()
    private var isBound = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        bind(store: ClearBarStore.shared)
    }

    func bind(store: ClearBarStore) {
        self.store = store
        guard !isBound else { return }
        isBound = true

        hotKeyManager.register { [weak store] in
            store?.toggleCleanMode()
        }
    }

    /// 当处于极简模式（自身图标已隐藏）或后台 Intent 会话时，通过 Spotlight 或双击再次打开 App 即可立即恢复交互
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let store {
            store.isEphemeralIntentLaunch = false
            if store.isCleanMode || !store.isMenuBarIconVisible || store.pendingRestoreSnapshotCount > 0 {
                store.exitCleanMode()
            }
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKeyManager.unregister()
        store?.restoreAllSynchronouslyOnQuit()
    }
}
