import AppKit
import Carbon
import SwiftUI

@main
@MainActor
struct VoiceNotesApp {
    static func main() {
        let application = NSApplication.shared
        let delegate = VoiceNotesDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }
}

@MainActor
final class VoiceNotesDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let session = VoiceSession()
    private let hotKey = GlobalShortcut()
    private let shortcut = ShortcutPreferences()
    private lazy var selection = LibrarySelection(library: session.library)
    private let motion = BubbleMotion()
    private var statusItem: NSStatusItem?
    private var recordMenuItem: NSMenuItem?
    private var overlay: NSPanel?
    private var notes: NSWindow?
    private var preferences: NSWindow?
    private var shortcutMonitor: Any?
    private var pendingShortcut: RecordingShortcut?
    private var sleepObserver: Any?
    private var restoreLibrary = false
    private var bubbleScreen: NSScreen?
    private var stage: BubblePose.Stage?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        installStatusItem()
        if let data = UserDefaults.standard.data(forKey: "shortcut"),
           let saved = try? JSONDecoder().decode(RecordingShortcut.self, from: data) {
            shortcut.value = saved
        }
        hotKey.onPress = { [weak self] in
            guard let self, self.selection.flush() else { return }
            self.session.shortcutPressed()
        }
        hotKey.onRelease = { [weak self] in self?.session.shortcutReleased() }
        restoreShortcut()
        session.phaseChanged = { [weak self] in self?.phaseChanged() }
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.session.interruptRecording() }
        }
        if CommandLine.arguments.contains("--settings") {
            openSettings()
        } else {
            showLibrary()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showLibrary()
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if selection.flush() { return .terminateNow }
        activate(libraryWindow())
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        motion.stop()
        session.phaseChanged = nil
        endShortcutCapture(restore: false)
        hotKey.remove()
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        session.tearDown()
        if let sleepObserver { NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver) }
    }

    private func installStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let globe = NSImage(size: CGSize(width: 18, height: 18), flipped: true) { rect in
            PointCloud.project(time: 0.65, compact: true) { dot in
                let center = CGPoint(x: rect.midX + dot.x * 7.5, y: rect.midY + dot.y * 7.5)
                let size = 0.92 + 1.12 * dot.depth * dot.depth
                let opacity = 0.14 + 0.86 * dot.depth
                NSColor(white: 0, alpha: opacity).setFill()
                NSBezierPath(ovalIn: CGRect(x: center.x - size / 2, y: center.y - size / 2,
                                             width: size, height: size)).fill()
            }
            return true
        }
        globe.isTemplate = true
        globe.accessibilityDescription = "VoiceNotes"
        statusItem.button?.image = globe
        statusItem.button?.toolTip = "VoiceNotes"

        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        menu.addItem(item("Open Notes", #selector(showNotes(_:))))
        let record = item("Start Recording", #selector(toggle(_:)))
        menu.addItem(record)
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(showSettings(_:))))
        menu.addItem(item("Quit VoiceNotes", #selector(quit(_:))))
        statusItem.menu = menu
        self.statusItem = statusItem
        recordMenuItem = record
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === statusItem?.menu else { return }
        let recording = session.phase == .recording
        recordMenuItem?.title = recording ? "Stop Recording" : "Start Recording"
        recordMenuItem?.isEnabled = recording || (session.canStart && !shortcut.isChoosing)
    }

    private func installMainMenu() {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }

        let app = submenu("VoiceNotes")
        app.addItem(item("Settings…", #selector(showSettings(_:)), key: ","))
        app.addItem(.separator())
        app.addItem(withTitle: "Hide VoiceNotes", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(item("Quit VoiceNotes", #selector(quit(_:)), key: "q"))
        let file = submenu("File")
        file.addItem(item("Start or Stop Recording", #selector(toggle(_:)), key: "r"))
        file.addItem(.separator())
        file.addItem(item("Open Notes Library", #selector(showNotes(_:)), key: "l"))
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu("Edit")
        for (label, selector, key) in [("Undo", "undo:", "z"), ("Cut", "cut:", "x"), ("Copy", "copy:", "c"),
                                       ("Paste", "paste:", "v"), ("Select All", "selectAll:", "a")] {
            edit.addItem(withTitle: label, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        NSApp.mainMenu = bar
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggle(_ sender: Any?) {
        if selection.flush() { session.toggleRecording() }
    }
    @objc private func showNotes(_ sender: Any?) { showLibrary() }
    @objc private func showSettings(_ sender: Any?) { openSettings() }
    @objc private func quit(_ sender: Any?) { NSApp.terminate(nil) }

    private func phaseChanged() {
        switch session.phase {
        case .recording: present(.recording)
        case .transcribing, .writing, .permission: present(.processing)
        case .ready: expandIntoLibrary()
        case .failed: present(.failure)
        case .idle: dismissBubble()
        }
    }

    private func noteView(isTransition: Bool = false) -> NoteWindow {
        NoteWindow(library: session.library, session: session, selection: selection, shortcut: shortcut,
                   close: { [weak self] in
                       guard let self, self.selection.flush() else { return }
                       self.notes?.close()
                   },
                   openSettings: { [weak self] in self?.openSettings() },
                   isTransition: isTransition)
    }

    private func makeOverlay() -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: BubblePose.Stage.recording.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.title = "VoiceNotes Activity"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: ActivityBubble(
            session: session, motion: motion, library: noteView(isTransition: true),
            openSettings: { [weak self] in self?.openSettings() },
            dragEnded: { [weak self] window in self?.savePosition(of: window) }
        ))
        host.sizingOptions = []
        panel.contentView = host
        return panel
    }

    private func present(_ next: BubblePose.Stage, force: Bool = false) {
        if stage == next, !force { return }
        if overlay == nil { overlay = makeOverlay() }
        guard let overlay else { return }
        if stage == nil || stage == .library {
            restoreLibrary = notes?.isVisible == true
            bubbleScreen = preferredScreen()
        }
        if overlay.isVisible, !motion.moving, overlay.frame != motion.viewport {
            // A hold shortcut can be released before the user releases the mouse.
            savePosition(of: overlay)
        }
        if notes?.attachedSheet == nil { notes?.orderOut(nil) }
        if next == .recording { preferences?.close() }
        stage = next
        let target = BubblePose(next, frame: restingFrame(for: next))
        motion.move(in: overlay, to: target, duration: overlay.isVisible ? 0.49 : 0.38)
    }

    private func expandIntoLibrary() {
        guard let id = session.completedNoteID else { dismissBubble(); return }
        selection.showCompletedNote(id)
        let window = libraryWindow()
        guard let overlay, overlay.isVisible else {
            hideBubble()
            activate(window)
            return
        }
        if !motion.moving, overlay.frame != motion.viewport { savePosition(of: overlay) }
        guard let screen = bubbleScreen ?? overlay.screen else {
            hideBubble()
            activate(window)
            return
        }
        stage = .library
        let destination = OverlayPlacement.libraryFrame(previous: window.frame, in: screen.visibleFrame)
        window.setFrame(destination, display: false)
        window.contentView?.layoutSubtreeIfNeeded()
        motion.move(in: overlay, to: BubblePose(.library, frame: window.frame), duration: 0.67) { [weak self] in
            guard let self, self.stage == .library else { return }
            self.activate(window)
            self.hideBubble()
        }
    }

    private func dismissBubble() {
        guard let overlay, overlay.isVisible else { return }
        stage = nil
        motion.move(in: overlay, to: motion.pose.tucked, duration: 0.22) { [weak self] in
            guard let self else { return }
            if self.restoreLibrary { self.showLibrary() }
            self.hideBubble()
        }
    }

    private func hideBubble() {
        motion.stop()
        overlay?.orderOut(nil)
        overlay = nil
        stage = nil
        bubbleScreen = nil
        restoreLibrary = false
    }

    private var placement: OverlayPlacement? {
        guard let data = UserDefaults.standard.data(forKey: "recordingBarPosition") else { return nil }
        return try? JSONDecoder().decode(OverlayPlacement.self, from: data)
    }

    private func preferredScreen() -> NSScreen? {
        if let placement, let screen = NSScreen.screens.first(where: { displayID($0) == placement.display }) {
            return screen
        }
        let cursor = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(cursor) } ?? NSScreen.main
    }

    private func restingFrame(for next: BubblePose.Stage) -> CGRect {
        let size = next.size
        guard let screen = bubbleScreen ?? preferredScreen() else { return CGRect(origin: .zero, size: size) }
        let point: CGPoint
        if let position = placement, position.display == displayID(screen) {
            point = position.origin(in: screen.visibleFrame, size: size)
        } else {
            point = OverlayPlacement.defaultOrigin(in: screen.visibleFrame, size: size)
        }
        return CGRect(x: point.x.rounded(), y: point.y.rounded(), width: size.width, height: size.height)
    }

    private func savePosition(of window: NSWindow) {
        guard !motion.moving, let screen = window.screen, let display = displayID(screen) else { return }
        bubbleScreen = screen
        let size = window.frame.size
        let position = OverlayPlacement(display: display, origin: window.frame.origin,
                                        frame: screen.visibleFrame, size: size)
        window.setFrameOrigin(position.origin(in: screen.visibleFrame, size: size))
        motion.dragged(to: window.frame)
        if let data = try? JSONEncoder().encode(position) {
            UserDefaults.standard.set(data, forKey: "recordingBarPosition")
        }
    }

    private func displayID(_ screen: NSScreen) -> UInt32? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func resetPosition() {
        UserDefaults.standard.removeObject(forKey: "recordingBarPosition")
        bubbleScreen = preferredScreen()
        if let stage, stage != .library { present(stage, force: true) }
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        guard let stage, stage != .library else { return }
        bubbleScreen = preferredScreen()
        present(stage, force: true)
    }

    private func libraryWindow() -> NSWindow {
        if let notes { return notes }
        let window = makeWindow(title: "VoiceNotes", size: BubblePose.Stage.library.size,
                                resizable: true, content: noteView().ignoresSafeArea())
        window.animationBehavior = .none
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        notes = window
        return window
    }

    private func showLibrary() {
        if let overlay, stage != nil {
            NSApp.unhide(nil)
            overlay.orderFrontRegardless()
            return
        }
        activate(libraryWindow())
    }

    private func openSettings() {
        if preferences == nil {
            let content = SettingsView(session: session, shortcut: shortcut,
                                       beginShortcut: { [weak self] in self?.beginShortcutCapture() },
                                       resetPosition: { [weak self] in self?.resetPosition() },
                                       close: { [weak self] in self?.preferences?.close() },
                                       quit: { NSApp.terminate(nil) })
            preferences = makeWindow(title: "VoiceNotes Settings", size: CGSize(width: 450, height: 500),
                                     content: content.ignoresSafeArea())
        }
        activate(preferences)
    }

    private func activate(_ window: NSWindow?) {
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func makeWindow<Content: View>(title: String, size: CGSize, resizable: Bool = false,
                                           content: Content) -> NSWindow {
        var mask: NSWindow.StyleMask = [.titled, .closable, .fullSizeContentView]
        if resizable { mask.insert(.resizable) }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: mask,
                              backing: .buffered, defer: false)
        window.title = title
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(white: 0.085, alpha: 1)
        if resizable { window.minSize = CGSize(width: 620, height: 400) }
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(button)?.isHidden = true
        }
        window.contentView = NSHostingView(rootView: content)
        window.delegate = self
        window.center()
        return window
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== notes || selection.flush()
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === preferences {
            endShortcutCapture()
            preferences = nil
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if shortcut.isChoosing, let window = notification.object as? NSWindow, window === preferences {
            endShortcutCapture()
            shortcut.message = ""
        }
    }

    private func beginShortcutCapture() {
        guard !shortcut.isChoosing else { return }
        preferences?.makeKeyAndOrderFront(nil)
        hotKey.suspend()
        shortcut.isChoosing = true
        shortcut.message = "Press a key with Control, Option, or Command. Escape cancels."
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, event.window === self.preferences || NSApp.keyWindow === self.preferences else { return event }
            // macOS may send a modifier release without a normal key-up for a Command chord.
            if event.type == .flagsChanged {
                if let candidate = self.pendingShortcut,
                   RecordingShortcut.carbonModifiers(event.modifierFlags) & candidate.modifiers != candidate.modifiers {
                    self.commitShortcut(candidate)
                }
                return event
            }
            if event.type == .keyUp {
                if let candidate = self.pendingShortcut, candidate.keyCode == UInt32(event.keyCode) {
                    self.commitShortcut(candidate)
                }
                return nil
            }
            if Int(event.keyCode) == kVK_Escape {
                self.endShortcutCapture()
                self.shortcut.message = ""
                return nil
            }
            if !event.isARepeat {
                self.pendingShortcut = RecordingShortcut(event: event)
                if let candidate = self.pendingShortcut {
                    self.shortcut.message = candidate.label
                }
            }
            return nil
        }
    }

    private func commitShortcut(_ candidate: RecordingShortcut) {
        if hotKey.set(candidate) {
            shortcut.value = candidate
            shortcut.message = "Shortcut saved."
            if let data = try? JSONEncoder().encode(candidate) {
                UserDefaults.standard.set(data, forKey: "shortcut")
            }
            endShortcutCapture(restore: false)
        } else {
            pendingShortcut = nil
            shortcut.message = "That shortcut is unavailable. Try another, or press Escape to cancel."
        }
    }

    private func endShortcutCapture(restore: Bool = true) {
        let wasChoosing = shortcut.isChoosing
        if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
        shortcutMonitor = nil
        pendingShortcut = nil
        shortcut.isChoosing = false
        if restore, wasChoosing { restoreShortcut() }
    }

    private func restoreShortcut() {
        if !hotKey.set(shortcut.value) {
            shortcut.message = "This shortcut is unavailable. Choose another or use Record in the library."
        }
    }
}
