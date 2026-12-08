import AppKit
import Combine
import OpenTuneCore
import SwiftUI

@MainActor
final class MacPairingSheetPresenter {
    static let shared = MacPairingSheetPresenter()

    private weak var syncManager: MacLocalSyncManager?
    private var cancellables: Set<AnyCancellable> = []
    private var sheetWindow: NSWindow?
    private var hostWindow: NSWindow?
    private var presentedSessionID: String?
    private var suppressedRequestID: String?

    private init() {}

    func start(syncManager: MacLocalSyncManager) {
        guard self.syncManager == nil else { return }
        self.syncManager = syncManager
        syncManager.$pairingSessions
            .receive(on: RunLoop.main)
            .sink { [weak self] sessions in
                self?.update(sessions: sessions)
            }
            .store(in: &cancellables)
    }

    private func update(sessions: [PairingSession]) {
        if let suppressedRequestID,
           !sessions.contains(where: { $0.id == suppressedRequestID && !$0.state.isTerminal }) {
            self.suppressedRequestID = nil
        }

        if let presentedSessionID,
           sessions.contains(where: { $0.id == presentedSessionID }) {
            return
        }

        let next = sessions
            .filter { !$0.state.isTerminal && $0.id != suppressedRequestID }
            .sorted { $0.createdAt < $1.createdAt }
            .first
        guard let next else { return }
        present(requestID: next.id)
    }

    func openDeviceSync(for requestID: String?) {
        if let requestID {
            suppressedRequestID = requestID
        }
        dismiss()
        MacSettingsRouter.open(.deviceSync)
    }

    private func present(requestID: String) {
        guard sheetWindow == nil, let syncManager else { return }
        guard let host = preferredHostWindow() else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.sheetWindow == nil else { return }
                self.present(requestID: requestID)
            }
            return
        }

        let root = DevicePairRequestView(
            requestID: requestID,
            onClose: { [weak self] in self?.dismiss() },
            onOpenSettings: { [weak self] in self?.openDeviceSync(for: requestID) }
        )
        .environmentObject(syncManager)

        let hosting = NSHostingController(rootView: root)
        hosting.view.layoutSubtreeIfNeeded()
        let size = hosting.view.fittingSize
        let sheet = NSWindow(contentViewController: hosting)
        sheet.title = "Pair Device"
        sheet.styleMask = [.titled, .fullSizeContentView]
        sheet.titlebarAppearsTransparent = true
        sheet.titleVisibility = .hidden
        sheet.isReleasedWhenClosed = false
        sheet.isMovableByWindowBackground = true
        sheet.setContentSize(NSSize(width: 430, height: max(320, size.height)))

        hostWindow = host
        sheetWindow = sheet
        presentedSessionID = requestID
        host.beginSheet(sheet) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.sheetWindow === sheet else { return }
                self.sheetWindow = nil
                self.hostWindow = nil
                self.presentedSessionID = nil
            }
        }
    }

    private func preferredHostWindow() -> NSWindow? {
        if let key = NSApp.keyWindow, key.canBecomeMain, !(key is NSPanel) {
            return key
        }
        if let main = NSApp.mainWindow, main.canBecomeMain, !(main is NSPanel) {
            return main
        }
        return NSApp.windows.first { $0.isVisible && $0.canBecomeMain && !($0 is NSPanel) }
    }

    private func dismiss() {
        guard let sheet = sheetWindow else { return }
        if let parent = sheet.sheetParent ?? hostWindow {
            parent.endSheet(sheet)
        } else {
            sheet.close()
        }
        sheetWindow = nil
        hostWindow = nil
        presentedSessionID = nil
    }
}
