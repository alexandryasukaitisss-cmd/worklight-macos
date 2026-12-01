import AppKit
import SwiftUI
import WorkLightCore

@main
@MainActor
enum WorkLightApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = MenuBarDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
public final class MenuBarDelegate: NSObject, NSApplicationDelegate {
    private let lamp: LampController
    private let tokenStore: TokenStore
    private let callMonitor: CallActivitySource
    private let updater = GitHubCommitUpdater(
        repository: "alexandryasukaitisss-cmd/worklight-macos",
        bundleName: "WorkLight.app",
        executableName: "WorkLight"
    )
    private lazy var item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var settingsWindow: NSWindow?
    private var pollingTask: Task<Void, Never>?
    private var callMonitorTask: Task<Void, Never>?

    public init(
        lamp: LampController = LampController(),
        tokenStore: TokenStore = KeychainTokenStore(),
        callMonitor: CallActivitySource = CoreAudioMicrophoneMonitor()
    ) {
        self.lamp = lamp
        self.tokenStore = tokenStore
        self.callMonitor = callMonitor
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if let button = item.button {
            button.target = self
            button.action = #selector(statusClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("WorkLight")
        }
        lamp.onChange = { [weak self] in self?.updateIcon() }
        updateIcon()

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.lamp.refresh()
                try? await Task.sleep(for: .seconds(8))
            }
        }

        callMonitorTask = Task { [weak self] in
            var pendingState: Bool?
            var stableTicks = 0
            var publishedState = false

            while !Task.isCancelled {
                if let self, self.lamp.settings.autoBusyOnMicrophone {
                    let active = self.callMonitor.isMicrophoneActive()
                    if active != publishedState {
                        if pendingState == active {
                            stableTicks += 1
                        } else {
                            pendingState = active
                            stableTicks = 1
                        }
                        let requiredTicks = active ? 2 : 3
                        if stableTicks >= requiredTicks {
                            publishedState = active
                            pendingState = nil
                            stableTicks = 0
                            await self.lamp.handleCallActivityChanged(active: active)
                        }
                    } else {
                        pendingState = nil
                        stableTicks = 0
                    }
                } else {
                    pendingState = nil
                    stableTicks = 0
                    if publishedState {
                        publishedState = false
                        await self?.lamp.handleCallActivityChanged(active: false)
                    }
                }
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        pollingTask?.cancel()
        callMonitorTask?.cancel()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    @objc private func statusClick(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
            makeMenu().popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: button)
        } else if case .unconfigured = lamp.status {
            showSettings()
        } else if case .problem = lamp.status {
            Task { await lamp.refresh() }
        } else {
            Task { await lamp.toggle() }
        }
    }

    private func updateIcon() {
        let image: NSImage?
        switch lamp.status {
        case .unconfigured:
            image = NSImage(systemSymbolName: "lightbulb.circle", accessibilityDescription: nil)
        case .reading, .applying:
            image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: nil)
        case let .ready(scene, _):
            image = icon(for: scene, tinted: true)
        case .problem:
            image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
        }
        item.button?.image = image
        let callBadge = lamp.settings.autoBusyOnMicrophone && lamp.isCallActive ? L(" · Mic Active", " · Микрофон активен") : ""
        let localizedStatus = localizedStatusTitle(lamp.status)
        item.button?.toolTip = "WorkLight · \(localizedStatus)\(callBadge)"
        item.button?.setAccessibilityValue(localizedStatus)
    }

    private func localizedSceneTitle(_ scene: LampScene) -> String {
        switch scene {
        case .busy: L("Busy", "Занят")
        case .free: L("Available", "Свободен")
        case .normal: L("Normal Light", "Обычный свет")
        case .off: L("Turn Off", "Выключить")
        }
    }

    private func localizedStatusTitle(_ status: LampController.Status) -> String {
        switch status {
        case .unconfigured: L("Not Configured", "Не настроено")
        case .reading: L("Reading…", "Чтение…")
        case .applying: L("Applying…", "Применение…")
        case let .ready(scene, _): scene == .off ? L("Off", "Выключена") : localizedSceneTitle(scene)
        case .problem: L("Connection Problem", "Ошибка связи")
        }
    }

    private func icon(for scene: LampScene, tinted: Bool) -> NSImage? {
        let name: String
        let color: NSColor?
        switch scene {
        case .busy: name = "minus.circle.fill"; color = .systemRed
        case .free: name = "checkmark.circle.fill"; color = .systemGreen
        case .normal: name = "sun.max.fill"; color = .systemYellow
        case .off: name = "lightbulb.slash"; color = nil
        }
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        guard tinted, let color else { return image }
        let colored = image?.withSymbolConfiguration(.init(paletteColors: [color]))
        colored?.isTemplate = false
        return colored ?? image
    }

    public func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let statusItem = NSMenuItem(title: localizedStatusTitle(lamp.status), action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        menu.addItem(statusItem)
        if lamp.settings.autoBusyOnMicrophone {
            let micState = lamp.isCallActive
                ? L("Auto-Busy: Mic Active", "Авто-Занят: микрофон активен")
                : L("Auto-Busy: Watching Mic", "Авто-Занят: слежу за микрофоном")
            let autoItem = NSMenuItem(title: micState, action: nil, keyEquivalent: "")
            autoItem.isEnabled = false
            menu.addItem(autoItem)
        }
        menu.addItem(.separator())
        for (index, scene) in LampScene.allCases.enumerated() {
            let entry = NSMenuItem(
                title: localizedSceneTitle(scene),
                action: #selector(selectScene(_:)),
                keyEquivalent: ""
            )
            entry.target = self
            entry.tag = index
            entry.isEnabled = lamp.status.canSelect
            entry.image = icon(for: scene, tinted: false)
            if case let .ready(active, _) = lamp.status, active == scene { entry.state = .on }
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(menuItem(L("Settings…", "Настройки…"), #selector(showSettings), key: ","))
        if let candidate = updater.availableUpdate {
            menu.addItem(menuItem(L("Update to \(candidate.shortSHA)…", "Обновить до \(candidate.shortSHA)…"), #selector(installUpdate)))
        } else {
            menu.addItem(menuItem(L("Check for Updates…", "Проверить обновления…"), #selector(checkUpdates)))
        }
        menu.addItem(menuItem(L("Refresh Status", "Обновить статус"), #selector(refresh)))
        menu.addItem(.separator())
        menu.addItem(menuItem(L("Quit WorkLight", "Выйти из WorkLight"), #selector(quit), key: "q"))
        return menu
    }

    private func menuItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    @objc private func selectScene(_ entry: NSMenuItem) {
        let scene = LampScene.allCases[entry.tag]
        Task { await lamp.select(scene, initiatedByUser: true) }
    }

    @objc private func refresh() {
        Task { await lamp.refresh() }
    }

    @objc private func checkUpdates() {
        updater.checkForUpdates(manual: true)
        showSettings()
    }

    @objc private func installUpdate() {
        updater.installAvailableUpdate()
    }

    @objc private func showSettings() {
        if let settingsWindow, settingsWindow.isVisible {
            NSApp.activate()
            settingsWindow.makeKeyAndOrderFront(nil)
            return
        }
        let view = SettingsView(
            draft: lamp.settings,
            hasStoredToken: tokenStore.hasToken(),
            updater: updater,
            save: { [weak self] updatedSettings, newToken in
                guard let self else { return nil }
                if let newToken, !newToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    do {
                        try self.tokenStore.saveToken(newToken)
                    } catch {
                        return LampError.credential.errorDescription ?? "Invalid token"
                    }
                }
                self.lamp.save(updatedSettings)
                self.settingsWindow?.close()
                Task { await self.lamp.refresh() }
                return nil
            },
            clearToken: { [weak self] in
                try? self?.tokenStore.deleteToken()
            },
            cancel: { [weak self] in self?.settingsWindow?.close() },
            onLanguageChanged: { [weak self] in
                self?.settingsWindow?.title = L("WorkLight Settings", "Настройки WorkLight")
                self?.updateIcon()
            }
        )
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = L("WorkLight Settings", "Настройки WorkLight")
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        settingsWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
