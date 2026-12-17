// State shared by the menu and the windows.
// Copyright © 2026 Dimitris Vavatsioulas
// SPDX-License-Identifier: MIT

import ServiceManagement
import SwiftUI

/// What the menu and the window share.
@MainActor
final class AppState: ObservableObject {
    @Published var helperInstalled = Helper.isInstalled
    @Published var search = ""
    @Published var selection = Set<PrintJob.ID>()
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled
    let archive: Archive

    init(archive: Archive) { self.archive = archive }

    func installHelper() {
        do {
            try Helper.install()
            helperInstalled = Helper.isInstalled
            // The helper runs at once and copies whatever is in the spool; follow its inbox.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [archive] in archive.start() }
        } catch let failure as Helper.Failure where failure.cancelled {
        } catch {
            Reprint.alert("Could not turn on Reprinto", error.localizedDescription)
        }
    }

    func setOpenAtLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            Reprint.alert("Could not change Open at Login", error.localizedDescription)
        }
        openAtLogin = service.status == .enabled
    }

    func uninstallHelper() {
        archive.importInbox() // keep anything still waiting
        do {
            archive.stop()
            try Helper.uninstall()
            helperInstalled = Helper.isInstalled
        } catch let failure as Helper.Failure where failure.cancelled {
            archive.start()
        } catch {
            archive.start()
            Reprint.alert("Could not turn off Reprinto", error.localizedDescription)
        }
    }
}
