// Reprinto: keeps a copy of everything you print, sorted by year and month, ready to print again.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import AppKit
import ServiceManagement
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    private let archive = Archive()
    private lazy var state = AppState(archive: archive)
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var window: NSWindow?
    private var settingsWindow: NSWindow?
    private var updating = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua) // always dark, whatever the system uses
        statusItem.button?.image = NSImage(systemSymbolName: "printer", accessibilityDescription: "Reprinto")
        statusItem.button?.toolTip = "Reprinto"
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        archive.start()
        if !Helper.isInstalled { showHistory() } // first run: explain and offer to turn it on
        if Helper.isOutdated { offerHelperUpdate() }

        // Look for updates a minute after launch, then once a day.
        let updates = Timer(fire: Date(timeIntervalSinceNow: 60), interval: 86_400, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(userInitiated: false) }
        }
        updates.tolerance = 30
        RunLoop.main.add(updates, forMode: .common)
    }

    // MARK: About

    /// The standard panel: icon, name, version and copyright from Info.plist, then a link to the project.
    private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let link = NSMutableAttributedString(string: "github.com/dvavatsioulas/Reprinto", attributes: [
            .link: Updater.homepage, .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
        ])
        link.setAlignment(.center, range: NSRange(location: 0, length: link.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: link])
    }

    // MARK: Updates

    private func update(userInitiated: Bool) {
        guard !updating else { return }
        updating = true
        Updater.check { [weak self] result in
            guard let self else { return }
            switch result {
            case .available(let latest, let url) where confirmUpdate(to: latest):
                Updater.install(from: url) { [weak self] failure in
                    self?.updating = false
                    if let failure { Reprint.alert("Couldn’t update Reprinto", failure) } else { Updater.relaunch() }
                }
                return
            case .upToDate where userInitiated:
                NSApp.activate(ignoringOtherApps: true)
                Reprint.alert("You’re up to date", "Reprinto \(Updater.version) is the latest version.")
            case .failed(let reason) where userInitiated:
                NSApp.activate(ignoringOtherApps: true)
                Reprint.alert("Couldn’t check for updates", reason)
            default: break
            }
            updating = false
        }
    }

    /// Asks before installing. Return does nothing, so typing can't accept an update by accident.
    private func confirmUpdate(to latest: String) -> Bool {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Update to Reprinto \(latest)?"
        alert.informativeText = "You have version \(Updater.version). Reprinto will restart. Your prints, history and settings stay as they are."
        alert.addButton(withTitle: "Update").keyEquivalent = ""
        alert.addButton(withTitle: "Later").keyEquivalent = "\u{1b}"
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// The root helper is a copy made at install time, so an app update that changes it needs the password once.
    private func offerHelperUpdate() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Finish updating Reprinto"
        alert.informativeText = "This version comes with a new helper. Enter your password once to install it. Until then, the old helper keeps saving your prints."
        alert.addButton(withTitle: "Install…")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn { state.installHelper() }
    }

    /// Opening the app again while it runs shows the history.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showHistory()
        return false
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        state.helperInstalled = Helper.isInstalled
        archive.importInbox()
        menu.removeAllItems()

        // Turning it on or off installs or removes the root helper, so both ask for the password.
        let enabled = ActionItem("Enable Reprinto") { [state] in
            if state.helperInstalled { state.uninstallHelper() } else { state.installHelper() }
        }
        enabled.state = state.helperInstalled ? .on : .off
        enabled.toolTip = state.helperInstalled ? "Reprinto saves a copy of everything you print." : "Turn on to save a copy of everything you print."
        menu.addItem(enabled)
        state.openAtLogin = SMAppService.mainApp.status == .enabled // may have changed in System Settings
        let login = ActionItem("Open at Login") { [state] in state.setOpenAtLogin(!state.openAtLogin) }
        login.state = state.openAtLogin ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())

        let recent = archive.jobs.prefix(10)
        menu.addItem(.sectionHeader(title: recent.isEmpty ? "Nothing printed yet" : "Recent Prints"))
        for job in recent { menu.addItem(item(for: job)) }

        menu.addItem(.separator())
        menu.addItem(ActionItem("Show History…", key: "h") { [weak self] in self?.showHistory() })
        menu.addItem(ActionItem("Open Archive Folder", key: "o") { [archive] in archive.openFolder() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Settings…", key: ",") { [weak self] in self?.showSettings() })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Check for Updates…") { [weak self] in self?.update(userInitiated: true) })
        menu.addItem(ActionItem("About Reprinto") { [weak self] in self?.showAbout() })
        menu.addItem(ActionItem("Quit Reprinto", key: "q") { NSApp.terminate(nil) })
    }

    private func item(for job: PrintJob) -> NSMenuItem {
        let title = job.name.count > 42 ? String(job.name.prefix(40)) + "…" : job.name
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: job.hasFile ? "doc.richtext" : "doc", accessibilityDescription: nil)
        let submenu = NSMenu()
        var details = [job.created.formatted(date: .abbreviated, time: .shortened)]
        if !job.printer.isEmpty { details.append(job.printerName) }
        if let pages = job.pages { details.append(pages == 1 ? "1 page" : "\(pages) pages") }
        let info = NSMenuItem(title: details.joined(separator: " · "), action: nil, keyEquivalent: "")
        info.isEnabled = false
        submenu.addItem(info)
        submenu.addItem(.separator())
        if job.hasFile {
            submenu.addItem(ActionItem("Reprint…") { Reprint.run(job) })
            submenu.addItem(ActionItem("Open") { [archive] in archive.open(job) })
            submenu.addItem(ActionItem("Show in Finder") { [archive] in archive.reveal(job) })
        } else {
            let missing = NSMenuItem(title: "Not saved, only the name is known", action: nil, keyEquivalent: "")
            missing.isEnabled = false
            submenu.addItem(missing)
        }
        item.submenu = submenu
        return item
    }

    // MARK: Window

    func showHistory() {
        if window == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "Reprinto"
            window.contentViewController = NSHostingController(rootView: HistoryView(archive: archive, state: state))
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("History")
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        state.openAtLogin = SMAppService.mainApp.status == .enabled // may have changed in System Settings
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(archive: archive, state: state))
            controller.sizingOptions = .preferredContentSize
            let window = NSWindow(contentViewController: controller)
            window.styleMask = [.titled, .closable]
            window.title = "Reprinto Settings"
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        archive.tidy() // fresh usage figures
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

/// A menu item that runs a closure.
final class ActionItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { handler() }
}
