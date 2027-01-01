import AppKit

enum AppIdentity {
    static let displayName = "Leið"
}

enum MainWindowConfiguration {
    static let size = NSSize(width: 960, height: 640)
    static let minimumSize = NSSize(width: 480, height: 320)
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let applicationStart = ContinuousClock.now
    private var mainWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installMenus()
        NSApp.activate(ignoringOtherApps: true)
        showMainWindow()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMainWindow() }
        return true
    }

    func windowWillClose(_ notification: Notification) { NSApp.terminate(nil) }

    private func showMainWindow() {
        if let mainWindow {
            mainWindow.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: MainWindowConfiguration.size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = AppIdentity.displayName
        window.contentMinSize = MainWindowConfiguration.minimumSize
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentViewController = BrowserViewController(applicationStart: applicationStart)
        window.center()
        mainWindow = window
        window.makeKeyAndOrderFront(nil)
    }

    func installMenus() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem(title: AppIdentity.displayName, action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: AppIdentity.displayName)
        let aboutItem = NSMenuItem(
            title: "About \(AppIdentity.displayName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = NSApp
        appMenu.addItem(aboutItem)
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem("Hide \(AppIdentity.displayName)", action: #selector(NSApplication.hide(_:)), key: "h", target: NSApp))
        appMenu.addItem(menuItem("Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), key: "h", modifiers: [.command, .option], target: NSApp))
        appMenu.addItem(menuItem("Show All", action: #selector(NSApplication.unhideAllApplications(_:)), key: "", target: NSApp))
        appMenu.addItem(.separator())
        appMenu.addItem(menuItem("Quit \(AppIdentity.displayName)", action: #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let goMenuItem = NSMenuItem(title: "Go", action: nil, keyEquivalent: "")
        let goMenu = NSMenu(title: "Go")
        goMenu.addItem(menuItem("Back", action: #selector(BrowserViewController.goBack), key: ""))
        goMenu.addItem(menuItem("Forward", action: #selector(BrowserViewController.goForward), key: ""))
        goMenu.addItem(menuItem("Parent Directory", action: #selector(BrowserViewController.goToParent), key: ""))
        goMenu.addItem(.separator())
        goMenu.addItem(menuItem("Enter Path…", action: #selector(BrowserViewController.focusPathEntry), key: "l"))
        goMenu.addItem(menuItem("Refresh", action: #selector(BrowserViewController.refresh), key: "r"))
        goMenu.addItem(menuItem("Show Hidden Items", action: #selector(BrowserViewController.toggleHiddenItems), key: "h", modifiers: [.command, .shift]))
        goMenuItem.submenu = goMenu
        mainMenu.addItem(goMenuItem)

        let previewMenuItem = NSMenuItem(title: "Preview", action: nil, keyEquivalent: "")
        let previewMenu = NSMenu(title: "Preview")
        previewMenu.addItem(menuItem("Previous Resource (← / ↑)", action: #selector(ImagePreviewWindow.previousImage(_:)), key: "", modifiers: []))
        previewMenu.addItem(menuItem("Next Resource (→ / ↓)", action: #selector(ImagePreviewWindow.nextImage(_:)), key: "", modifiers: []))
        let panHelpItem = NSMenuItem(title: "Pan with Option + Arrow Keys", action: nil, keyEquivalent: "")
        panHelpItem.isEnabled = false
        previewMenu.addItem(panHelpItem)
        previewMenu.addItem(.separator())
        previewMenu.addItem(menuItem("Natural Fit", action: #selector(ImagePreviewWindow.previewNaturalFit(_:)), key: "2"))
        previewMenu.addItem(menuItem("Fit to Viewport", action: #selector(ImagePreviewWindow.previewFit(_:)), key: "0"))
        previewMenu.addItem(menuItem("Pixel-Accurate 1:1", action: #selector(ImagePreviewWindow.previewOneToOne(_:)), key: "1"))
        previewMenu.addItem(menuItem("Develop RAW", action: #selector(ImagePreviewWindow.developRAW(_:)), key: "d"))
        previewMenu.addItem(.separator())
        previewMenu.addItem(menuItem("Play / Pause Module", action: #selector(ImagePreviewWindow.toggleTrackerPlayback(_:)), key: "p", modifiers: []))
        previewMenu.addItem(menuItem("Stop Module", action: #selector(ImagePreviewWindow.stopTrackerPlayback(_:)), key: "s", modifiers: []))
        previewMenu.addItem(menuItem("Toggle Fullscreen", action: #selector(ImagePreviewWindow.togglePreviewFullscreen(_:)), key: "f", modifiers: [.control, .command]))
        previewMenuItem.submenu = previewMenu
        mainMenu.addItem(previewMenuItem)

        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(menuItem("Minimize", action: #selector(NSWindow.miniaturize(_:)), key: "m"))
        windowMenu.addItem(menuItem("Close", action: #selector(NSWindow.performClose(_:)), key: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)
        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func menuItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags = .command,
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }
}
