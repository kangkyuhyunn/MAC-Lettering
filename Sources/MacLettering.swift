import AppKit
import SwiftUI

@main
struct MacLettering {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = MacLetteringDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}

@MainActor
private final class MacLetteringDelegate: NSObject, NSApplicationDelegate {
    private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MAC lettering"
    private let model = TattooEditorModel()
    private var editor: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(activeSpaceDidChange),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        model.refreshDisplays()
        installMenu()
        showEditor()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshWallpaper()
    }

    @objc nonisolated private func activeSpaceDidChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.model.refreshWallpaper()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showEditor()
        return true
    }

    @objc private func showEditor() {
        model.refreshWallpaper()
        if editor == nil {
            let hostingView = NSHostingView(rootView: TattooEditor(model: model))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1000, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = appName
            window.contentView = hostingView
            window.contentMinSize = NSSize(width: 820, height: 560)
            window.isReleasedWhenClosed = false
            window.center()
            window.setFrameAutosaveName("MacTattoEditor")
            editor = window
        }
        editor?.makeKeyAndOrderFront(nil)
    }

    @objc private func pinTattoo() {
        model.pin()
    }

    @objc private func removeTattoo() {
        model.unpin()
    }

    private func installMenu() {
        let menu = NSMenu()
        let application = NSMenu(title: appName)
        let appItem = NSMenuItem()
        appItem.submenu = application
        application.addItem(withTitle: "\(appName) 숨기기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        application.addItem(.separator())
        application.addItem(withTitle: "\(appName) 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(appItem)

        let edit = NSMenu(title: "편집")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        edit.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "잘라내기", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "복사", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "붙여넣기", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "전체 선택", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        menu.addItem(editItem)

        let tattoo = NSMenu(title: "고정")
        let tattooItem = NSMenuItem()
        tattooItem.submenu = tattoo
        let showItem = tattoo.addItem(withTitle: "설정 열기", action: #selector(showEditor), keyEquivalent: ",")
        showItem.target = self
        tattoo.addItem(.separator())
        let pinItem = tattoo.addItem(withTitle: "고정하기 / 변경 적용", action: #selector(pinTattoo), keyEquivalent: "\r")
        pinItem.target = self
        let removeItem = tattoo.addItem(withTitle: "고정 해제", action: #selector(removeTattoo), keyEquivalent: "U")
        removeItem.target = self
        menu.addItem(tattooItem)
        NSApp.mainMenu = menu
    }
}

@MainActor
final class TattooEditorModel: ObservableObject {
    @Published var text = ""
    @Published var textSize = 44.0
    @Published var textColor = Color.white
    @Published private(set) var placement: TattooPlacement = .preset(.topRight)
    @Published var displays = NSScreen.screens
    @Published var displayID = (NSScreen.main ?? NSScreen.screens.first)?.tattooDisplayID {
        didSet {
            if displayID != oldValue { refreshWallpaper() }
        }
    }
    @Published private(set) var previewWallpaper: CGImage?
    @Published private(set) var isPinned = false
    @Published private(set) var isChoosingPosition = false

    private let overlay = OverlayController()
    private var lastPreset: TattooPosition = .topRight
    private var lastFreePosition: UnitPoint?
    private var wallpaperRequest: DesktopWallpaperRequest?
    private var wallpaperTask: Task<Void, Never>?

    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isFreePlacement: Bool {
        if case .free = placement { return true }
        return false
    }

    var selectedDisplay: NSScreen? {
        displays.first { $0.tattooDisplayID == displayID } ?? NSScreen.main ?? displays.first
    }

    var tattooContent: TattooContent? {
        guard hasContent else { return nil }
        return TattooContent(text: text, color: NSColor(textColor), fontSize: textSize)
    }

    func refreshDisplays() {
        displays = NSScreen.screens
        if !displays.contains(where: { $0.tattooDisplayID == displayID }) {
            displayID = (NSScreen.main ?? displays.first)?.tattooDisplayID
        }
        refreshWallpaper()
    }

    func refreshWallpaper() {
        let request = selectedDisplay.flatMap { DesktopWallpaperRequest.current(for: $0) }
        if request == wallpaperRequest, previewWallpaper != nil || wallpaperTask != nil { return }

        wallpaperTask?.cancel()
        wallpaperTask = nil
        wallpaperRequest = request
        if previewWallpaper != nil { previewWallpaper = nil }
        guard let request else { return }

        wallpaperTask = Task { [weak self] in
            let image = await request.makePreview()
            guard let self, !Task.isCancelled else { return }
            self.previewWallpaper = image
            self.wallpaperTask = nil
        }
    }

    func pin() {
        guard !isChoosingPosition, let content = tattooContent, let screen = selectedDisplay else { return }
        overlay.show(content, at: placement, on: screen)
        isPinned = true
    }

    func unpin() {
        guard !isChoosingPosition else { return }
        overlay.hide()
        isPinned = false
    }

    func selectPreset(_ position: TattooPosition) {
        lastPreset = position
        placement = .preset(position)
    }

    func selectFreePlacement(_ free: Bool) {
        guard free != isFreePlacement else { return }
        if free {
            setFreePosition(lastFreePosition ?? placement.anchor)
        } else {
            selectPreset(lastPreset)
        }
    }

    func setFreePosition(_ point: UnitPoint) {
        let bounded = TattooPlacement.free(point).anchor
        lastFreePosition = bounded
        placement = .free(bounded)
    }

    func choosePositionOnScreen() {
        guard !isChoosingPosition, let content = tattooContent, let screen = selectedDisplay else { return }
        isChoosingPosition = true
        overlay.pickPosition(for: content, from: placement, on: screen) { [weak self] anchor in
            guard let self else { return }
            if let anchor { self.setFreePosition(anchor) }
            self.isChoosingPosition = false
        }
    }
}
