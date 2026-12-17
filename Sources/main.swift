// AutoClicker – jednoduchý autoclicker pro macOS (ve stylu TinyTask)
// Plovoucí okno, globální klávesová zkratka, nastavitelná rychlost a náhodný odstup.

import AppKit
import SwiftUI
import Carbon.HIToolbox
import ApplicationServices
import Combine

// MARK: - Datové typy

enum MouseButton: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var title: String { self == .left ? "Levé" : "Pravé" }
}

struct Hotkey: Equatable {
    var keyCode: UInt32
    var modifiers: UInt          // NSEvent.ModifierFlags.rawValue
    var keyName: String

    static let fallback = Hotkey(keyCode: UInt32(kVK_F6), modifiers: 0, keyName: "F6")

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var display: String {
        var s = ""
        if flags.contains(.control) { s += "⌃" }
        if flags.contains(.option)  { s += "⌥" }
        if flags.contains(.shift)   { s += "⇧" }
        if flags.contains(.command) { s += "⌘" }
        return s + keyName
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.option)  { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        if flags.contains(.shift)   { m |= UInt32(shiftKey) }
        return m
    }

    static func name(for event: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5",
            kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10",
            kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15",
            kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫",
            kVK_ForwardDelete: "⌦", kVK_Home: "Home", kVK_End: "End",
            kVK_PageUp: "PgUp", kVK_PageDown: "PgDn",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        ]
        if let n = special[Int(event.keyCode)] { return n }
        let chars = event.charactersIgnoringModifiers ?? ""
        return chars.isEmpty ? "Key \(event.keyCode)" : chars.uppercased()
    }
}

struct ClickConfig {
    var intervalMs: Double = 100
    var randomEnabled: Bool = false
    var jitterMs: Double = 30
    var button: MouseButton = .left
    var avoidRect: CGRect = .zero      // rámeček našeho okna (Cocoa souřadnice)
    var primaryHeight: CGFloat = 0     // výška hlavní obrazovky pro převod souřadnic
}

// MARK: - Klikací engine (běží na vlastním vlákně)

final class ClickEngine {
    private let lock = NSLock()
    private var running = false
    private var config = ClickConfig()
    var onClick: (() -> Void)?

    func update(_ c: ClickConfig) {
        lock.lock(); config = c; lock.unlock()
    }

    private var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }; return running
    }

    private var currentConfig: ClickConfig {
        lock.lock(); defer { lock.unlock() }; return config
    }

    func start() {
        lock.lock()
        if running { lock.unlock(); return }
        running = true
        lock.unlock()

        let t = Thread { [weak self] in self?.loop() }
        t.qualityOfService = .userInteractive
        t.name = "AutoClicker.engine"
        t.start()
    }

    func stop() {
        lock.lock(); running = false; lock.unlock()
    }

    private func loop() {
        while isRunning {
            let cfg = currentConfig
            if Self.click(cfg) { onClick?() }

            var interval = cfg.intervalMs
            if cfg.randomEnabled && cfg.jitterMs > 0 {
                interval += Double.random(in: -cfg.jitterMs...cfg.jitterMs)
            }
            interval = max(1, interval)

            // Spí po malých kouscích, aby Stop reagoval okamžitě i při dlouhém intervalu.
            let deadline = Date().addingTimeInterval(interval / 1000)
            while isRunning {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 { break }
                Thread.sleep(forTimeInterval: min(remaining, 0.02))
            }
        }
    }

    /// Klikne na aktuální pozici kurzoru. Vrací false, pokud je kurzor nad oknem appky.
    @discardableResult
    static func click(_ cfg: ClickConfig) -> Bool {
        guard let pos = CGEvent(source: nil)?.location else { return false }

        // Neklikat do vlastního okna (jinak by si to samo zmáčklo Stop).
        let cocoaPoint = CGPoint(x: pos.x, y: cfg.primaryHeight - pos.y)
        if cfg.avoidRect.contains(cocoaPoint) { return false }

        let downType: CGEventType, upType: CGEventType, btn: CGMouseButton
        switch cfg.button {
        case .left:  (downType, upType, btn) = (.leftMouseDown, .leftMouseUp, .left)
        case .right: (downType, upType, btn) = (.rightMouseDown, .rightMouseUp, .right)
        }

        let src = CGEventSource(stateID: .hidSystemState)
        guard
            let down = CGEvent(mouseEventSource: src, mouseType: downType, mouseCursorPosition: pos, mouseButton: btn),
            let up = CGEvent(mouseEventSource: src, mouseType: upType, mouseCursorPosition: pos, mouseButton: btn)
        else { return false }

        // Bez modifikátorů – jinak by držený ⌃ ze zkratky udělal z levého kliku pravý.
        down.flags = []
        up.flags = []
        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)

        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

// MARK: - Globální klávesová zkratka (Carbon – funguje i když appka není v popředí)

final class HotkeyManager {
    static let shared = HotkeyManager()
    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    var onPress: (() -> Void)?

    @discardableResult
    func register(_ hk: Hotkey) -> Bool {
        installHandler()
        unregister()
        let id = EventHotKeyID(signature: OSType(0x41434C4B), id: 1) // 'ACLK'
        let status = RegisterEventHotKey(hk.keyCode, hk.carbonModifiers, id,
                                         GetApplicationEventTarget(), 0, &ref)
        return status == noErr
    }

    func unregister() {
        if let r = ref { UnregisterEventHotKey(r); ref = nil }
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotkeyManager.shared.onPress?() }
            return noErr
        }, 1, &spec, nil, nil)
        handlerInstalled = true
    }
}

// MARK: - Model (stav + uložená nastavení)

final class ClickerModel: ObservableObject {
    static let minInterval: Double = 5
    static let maxInterval: Double = 5000

    private let defaults = UserDefaults.standard
    private let engine = ClickEngine()
    private var keyMonitor: Any?
    private var avoidRect: CGRect = .zero

    @Published var isRunning = false
    @Published var clickCount = 0
    @Published var isRecordingHotkey = false
    @Published var hotkeyFailed = false
    @Published var hasAccessibility = AXIsProcessTrusted()

    @Published var intervalMs: Double {
        didSet {
            let clamped = min(max(intervalMs.rounded(), Self.minInterval), Self.maxInterval)
            if clamped != intervalMs { intervalMs = clamped }
            defaults.set(intervalMs, forKey: "intervalMs"); pushConfig()
        }
    }
    @Published var randomEnabled: Bool {
        didSet { defaults.set(randomEnabled, forKey: "randomEnabled"); pushConfig() }
    }
    @Published var jitterMs: Double {
        didSet {
            let clamped = min(max(jitterMs.rounded(), 0), 2000)
            if clamped != jitterMs { jitterMs = clamped }
            defaults.set(jitterMs, forKey: "jitterMs"); pushConfig()
        }
    }
    @Published var button: MouseButton {
        didSet { defaults.set(button.rawValue, forKey: "button"); pushConfig() }
    }
    @Published var hotkey: Hotkey {
        didSet {
            defaults.set(Int(hotkey.keyCode), forKey: "hkCode")
            defaults.set(Int(hotkey.modifiers), forKey: "hkMods")
            defaults.set(hotkey.keyName, forKey: "hkName")
        }
    }

    init() {
        let d = UserDefaults.standard
        intervalMs = d.object(forKey: "intervalMs") as? Double ?? 100
        randomEnabled = d.object(forKey: "randomEnabled") as? Bool ?? false
        jitterMs = d.object(forKey: "jitterMs") as? Double ?? 30
        button = MouseButton(rawValue: d.string(forKey: "button") ?? "") ?? .left
        if let name = d.string(forKey: "hkName") {
            hotkey = Hotkey(keyCode: UInt32(d.integer(forKey: "hkCode")),
                            modifiers: UInt(d.integer(forKey: "hkMods")),
                            keyName: name)
        } else {
            hotkey = .fallback
        }

        engine.onClick = { [weak self] in
            DispatchQueue.main.async { self?.clickCount += 1 }
        }
        HotkeyManager.shared.onPress = { [weak self] in
            guard let self = self, !self.isRecordingHotkey else { return }
            self.toggle()
        }
        hotkeyFailed = !HotkeyManager.shared.register(hotkey)
        pushConfig()

        // Průběžně kontroluj, jestli uživatel povolil Zpřístupnění.
        Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            let trusted = AXIsProcessTrusted()
            if self?.hasAccessibility != trusted { self?.hasAccessibility = trusted }
        }
    }

    var cps: Double { 1000 / intervalMs }

    func updateAvoidRect(_ rect: CGRect) {
        avoidRect = rect
        pushConfig()
    }

    private func pushConfig() {
        engine.update(ClickConfig(
            intervalMs: intervalMs,
            randomEnabled: randomEnabled,
            jitterMs: jitterMs,
            button: button,
            avoidRect: avoidRect,
            primaryHeight: NSScreen.screens.first?.frame.height ?? 0
        ))
    }

    // MARK: Start / Stop

    func toggle() { isRunning ? stop() : start() }

    func start() {
        hasAccessibility = AXIsProcessTrusted()
        guard hasAccessibility else { requestAccessibility(); return }
        pushConfig()
        engine.start()
        isRunning = true
    }

    func stop() {
        engine.stop()
        isRunning = false
    }

    // MARK: Zpřístupnění (Accessibility)

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Nahrávání zkratky

    func startRecordingHotkey() {
        if isRunning { stop() }
        isRecordingHotkey = true
        HotkeyManager.shared.unregister()
        NSApp.activate(ignoringOtherApps: true)

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self = self else { return event }
            if event.keyCode == UInt16(kVK_Escape) {
                self.finishRecordingHotkey()
                return nil
            }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            self.hotkey = Hotkey(keyCode: UInt32(event.keyCode),
                                 modifiers: mods.rawValue,
                                 keyName: Hotkey.name(for: event))
            self.finishRecordingHotkey()
            return nil
        }
    }

    func finishRecordingHotkey() {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        isRecordingHotkey = false
        hotkeyFailed = !HotkeyManager.shared.register(hotkey)
    }
}

// MARK: - UI

struct ContentView: View {
    @ObservedObject var model: ClickerModel

    private let minI = ClickerModel.minInterval
    private let maxI = ClickerModel.maxInterval

    // Logaritmický slider: jemné ovládání u rychlých kliků, ale dosah až na 5 s.
    private var speedBinding: Binding<Double> {
        Binding(
            get: { log(model.intervalMs / minI) / log(maxI / minI) },
            set: { t in model.intervalMs = (minI * pow(maxI / minI, t)).rounded() }
        )
    }

    private var rangeText: String {
        guard model.randomEnabled, model.jitterMs > 0 else {
            return "Pevný interval \(Int(model.intervalMs)) ms"
        }
        let lo = max(1, model.intervalMs - model.jitterMs)
        let hi = model.intervalMs + model.jitterMs
        return "Každý odstup náhodně \(Int(lo))–\(Int(hi)) ms"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.hasAccessibility { accessibilityBanner }

            // Start / Stop
            Button(action: model.toggle) {
                HStack {
                    Image(systemName: model.isRunning ? "stop.fill" : "play.fill")
                    Text(model.isRunning ? "Stop" : "Start").fontWeight(.semibold)
                    Spacer()
                    Text(model.hotkey.display)
                        .font(.system(.body, design: .monospaced))
                        .opacity(0.85)
                }
                .padding(.vertical, 9)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .background(model.isRunning ? Color.red : Color.accentColor)
                .foregroundColor(.white)
                .cornerRadius(8)
            }
            .buttonStyle(.plain)

            // Rychlost
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Rychlost").font(.headline)
                    Spacer()
                    Text(String(format: "%.1f kliků/s", model.cps))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                Slider(value: speedBinding, in: 0...1)
                HStack(spacing: 6) {
                    Text("Interval")
                    TextField("ms", value: $model.intervalMs, format: .number.grouping(.never))
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                    Text("ms").foregroundColor(.secondary)
                    Spacer()
                }
                .font(.callout)
            }

            Divider()

            // Náhodný odstup
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Náhodný odstup mezi kliky", isOn: $model.randomEnabled)
                    .font(.headline)
                HStack {
                    Slider(value: $model.jitterMs, in: 0...500, step: 1)
                    TextField("ms", value: $model.jitterMs, format: .number.grouping(.never))
                        .frame(width: 52)
                        .multilineTextAlignment(.trailing)
                    Text("± ms").foregroundColor(.secondary)
                }
                .disabled(!model.randomEnabled)
                .opacity(model.randomEnabled ? 1 : 0.45)
                Text(rangeText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Divider()

            // Tlačítko myši
            HStack {
                Text("Tlačítko").font(.headline)
                Spacer()
                Picker("", selection: $model.button) {
                    ForEach(MouseButton.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 140)
            }

            // Zkratka
            HStack {
                Text("Zkratka").font(.headline)
                Spacer()
                if model.isRecordingHotkey {
                    Text("Stiskni klávesu… (Esc zruší)")
                        .font(.callout)
                        .foregroundColor(.orange)
                } else {
                    Text(model.hotkey.display)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.secondary.opacity(0.15))
                        .cornerRadius(5)
                    Button("Změnit") { model.startRecordingHotkey() }
                }
            }
            if model.hotkeyFailed {
                Text("Tuhle zkratku si už zabrala jiná appka nebo systém – zkus jinou.")
                    .font(.caption)
                    .foregroundColor(.red)
            }

            Divider()

            HStack {
                Circle()
                    .fill(model.isRunning ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                Text(model.isRunning ? "Kliká" : "Zastaveno")
                    .font(.caption)
                Spacer()
                Text("Kliků: \(model.clickCount)")
                    .font(.caption)
                    .monospacedDigit()
                Button {
                    model.clickCount = 0
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Vynulovat počítadlo")
            }
            .foregroundColor(.secondary)
        }
        .padding(16)
        .frame(width: 310)
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Chybí oprávnění Zpřístupnění", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundColor(.orange)
            Text("Bez něj macOS nedovolí appce klikat. Zapni AutoClicker v Nastavení → Soukromí a zabezpečení → Zpřístupnění.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button("Otevřít nastavení") {
                model.requestAccessibility()
                model.openAccessibilitySettings()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .cornerRadius(8)
    }
}

// MARK: - Okno + appka

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    // NSPanel jinak na Esc zavře okno (a tím celou appku).
    override func cancelOperation(_ sender: Any?) {}
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let model = ClickerModel()
    var panel: FloatingPanel!
    var statusItem: NSStatusItem!
    private var runningObserver: AnyCancellable?
    private let toggleItem = NSMenuItem(title: "Start", action: #selector(toggleClicking), keyEquivalent: "")
    private let windowItem = NSMenuItem(title: "Zobrazit okno", action: #selector(toggleWindow), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        setupStatusItem()

        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 310, height: 400),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        panel.title = "AutoClicker"
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false   // po zavření jde okno znovu otevřít z lišty
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isMovableByWindowBackground = true
        panel.contentViewController = NSHostingController(rootView: ContentView(model: model))
        panel.setFrameAutosaveName("AutoClickerPanel")
        if !panel.setFrameUsingName("AutoClickerPanel") { panel.center() }
        panel.makeKeyAndOrderFront(nil)

        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            center.addObserver(forName: name, object: panel, queue: .main) { [weak self] _ in
                guard let self = self else { return }
                self.model.updateAvoidRect(self.panel.frame)
            }
        }
        model.updateAvoidRect(panel.frame)

        if !AXIsProcessTrusted() { model.requestAccessibility() }
        NSApp.activate(ignoringOtherApps: true)
    }

    // Zavřením okna appka nekončí – žije dál v horní liště.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    // MARK: Ikona v horní liště

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        let menu = NSMenu()
        menu.delegate = self
        toggleItem.target = self
        windowItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(windowItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Ukončit AutoClicker",
                     action: #selector(NSApplication.terminate(_:)),
                     keyEquivalent: "q")
        statusItem.menu = menu

        updateStatusIcon(running: model.isRunning)
        runningObserver = model.$isRunning
            .receive(on: RunLoop.main)
            .sink { [weak self] running in self?.updateStatusIcon(running: running) }
    }

    private func updateStatusIcon(running: Bool) {
        guard let button = statusItem?.button else { return }
        let symbol = running ? "cursorarrow.click.2" : "cursorarrow.click"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "AutoClicker")
        image?.isTemplate = true
        button.image = image
        // Když kliká, ikona svítí červeně, ať je to vidět i bez okna.
        button.contentTintColor = running ? .systemRed : nil
        button.toolTip = running ? "AutoClicker – kliká" : "AutoClicker"
    }

    func menuWillOpen(_ menu: NSMenu) {
        toggleItem.title = model.isRunning
            ? "Stop (\(model.hotkey.display))"
            : "Start (\(model.hotkey.display))"
        windowItem.title = panel.isVisible ? "Skrýt okno" : "Zobrazit okno"
    }

    @objc private func toggleClicking() { model.toggle() }

    @objc private func toggleWindow() {
        panel.isVisible ? panel.orderOut(nil) : showWindow()
    }

    private func showWindow() {
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationWillTerminate(_ notification: Notification) { model.stop() }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Ukončit AutoClicker",
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Úpravy")
        editMenu.addItem(withTitle: "Vyjmout", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Kopírovat", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Vložit", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Vybrat vše", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu

        NSApp.mainMenu = main
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
