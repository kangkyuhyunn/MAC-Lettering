import AppKit
import SwiftUI

enum TattooPosition: String, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case centerLeft, center, centerRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: "왼쪽 위"
        case .topCenter: "가운데 위"
        case .topRight: "오른쪽 위"
        case .centerLeft: "왼쪽 중앙"
        case .center: "정중앙"
        case .centerRight: "오른쪽 중앙"
        case .bottomLeft: "왼쪽 아래"
        case .bottomCenter: "가운데 아래"
        case .bottomRight: "오른쪽 아래"
        }
    }

    var anchor: UnitPoint {
        switch self {
        case .topLeft: .topLeading
        case .topCenter: .top
        case .topRight: .topTrailing
        case .centerLeft: .leading
        case .center: .center
        case .centerRight: .trailing
        case .bottomLeft: .bottomLeading
        case .bottomCenter: .bottom
        case .bottomRight: .bottomTrailing
        }
    }
}

enum TattooPlacement: Equatable {
    case preset(TattooPosition)
    case free(UnitPoint)

    var anchor: UnitPoint {
        switch self {
        case let .preset(position):
            position.anchor
        case let .free(point):
            UnitPoint(x: Self.clamp(point.x), y: Self.clamp(point.y))
        }
    }

    // UnitPoint starts at the top left. AppKit window coordinates start at the bottom left.
    func frame(for contentSize: CGSize, in area: CGRect) -> CGRect {
        let size = CGSize(width: min(contentSize.width, area.width), height: min(contentSize.height, area.height))
        return CGRect(
            x: area.minX + (area.width - size.width) * anchor.x,
            y: area.minY + (area.height - size.height) * (1 - anchor.y),
            width: size.width,
            height: size.height
        )
    }

    static func freeAnchor(at center: CGPoint, contentSize: CGSize, in area: CGRect) -> UnitPoint {
        let horizontalTravel = area.width - contentSize.width
        let verticalTravel = area.height - contentSize.height
        return UnitPoint(
            x: horizontalTravel > 0 ? clamp((center.x - area.minX - contentSize.width / 2) / horizontalTravel) : 0.5,
            y: verticalTravel > 0 ? clamp((area.maxY - center.y - contentSize.height / 2) / verticalTravel) : 0.5
        )
    }

    private static func clamp(_ coordinate: CGFloat) -> CGFloat {
        coordinate.isFinite ? min(max(coordinate, 0), 1) : 0.5
    }
}

struct TattooContent {
    let text: String
    let color: NSColor
    let fontSize: CGFloat

    @MainActor
    func renderedSize(in available: CGSize, at placement: TattooPlacement = .free(.center)) -> CGSize {
        presentation(in: available, at: placement)?.size ?? .zero
    }

    @MainActor
    fileprivate func presentation(in available: CGSize, at placement: TattooPlacement) -> TattooPresentation? {
        guard available.width > 0, available.height > 0 else { return nil }
        let alignment = if case .preset = placement { placement.anchor.x } else { 0.5 }
        let attributedText = TattooTextView.attributedText(text, color: color, fontSize: fontSize, alignment: alignment)
        let size = TattooTextView.measure(attributedText, available: available)
        return TattooPresentation(text: attributedText, size: size)
    }
}

private struct TattooPresentation {
    let text: NSAttributedString
    let size: CGSize

    @MainActor
    func makeView() -> NSView {
        TattooTextView(frame: CGRect(origin: .zero, size: size), text: text)
    }
}

@MainActor
final class OverlayController: NSObject {
    private lazy var panel = TattooPanel()
    private var pin: (content: TattooContent, placement: TattooPlacement, screenID: CGDirectDisplayID?)?
    private var picker: ScreenPositionPicker?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    func show(_ content: TattooContent, at position: TattooPosition, on screen: NSScreen) {
        show(content, at: .preset(position), on: screen)
    }

    func show(_ content: TattooContent, at placement: TattooPlacement, on screen: NSScreen) {
        picker?.cancel()
        pin = (content, placement, screen.tattooDisplayID)
        place(content, at: placement, on: screen)
    }

    func hide() {
        pin = nil
        picker?.cancel()
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func pickPosition(
        for content: TattooContent,
        from placement: TattooPlacement,
        on screen: NSScreen,
        completion: @escaping @MainActor (UnitPoint?) -> Void
    ) {
        guard picker == nil else { return }
        let desktop = screen.visibleFrame
        let available = screen.tattooPlacementFrame
        guard let preview = content.presentation(in: available.size, at: .free(placement.anchor)) else {
            completion(nil)
            return
        }

        if pin != nil { panel.orderOut(nil) }
        let editor = NSApp.keyWindow
        let newPicker = ScreenPositionPicker(
            desktop: desktop,
            insetArea: available.offsetBy(dx: -desktop.minX, dy: -desktop.minY),
            preview: preview.makeView(),
            anchor: placement.anchor
        ) { [weak self, weak editor] anchor, returnToEditor in
            self?.picker = nil
            self?.restorePin()
            if returnToEditor, NSApp.isActive, let editor, editor.isVisible, NSApp.keyWindow == nil {
                editor.makeKeyAndOrderFront(nil)
            }
            completion(anchor)
        }
        picker = newPicker
        newPicker.present()
    }

    @objc private func screenParametersDidChange(_ notification: Notification) {
        if let picker {
            picker.cancel()
            return
        }
        restorePin()
    }

    private func restorePin() {
        guard let pin else { return }
        let screens = NSScreen.screens
        let screen = screens.first { $0.tattooDisplayID == pin.screenID } ?? screens.first
        guard let screen else {
            panel.orderOut(nil)
            return
        }
        place(pin.content, at: pin.placement, on: screen)
    }

    private func place(_ content: TattooContent, at placement: TattooPlacement, on screen: NSScreen) {
        let available = screen.tattooPlacementFrame
        guard let presentation = content.presentation(in: available.size, at: placement) else {
            panel.orderOut(nil)
            return
        }

        panel.contentView = presentation.makeView()
        panel.setFrame(placement.frame(for: presentation.size, in: available), display: true)
        panel.orderFrontRegardless()
    }
}

@MainActor
private final class TattooPanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 1, height: 1),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class TattooTextView: NSView {
    private static let drawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    private let text: NSAttributedString

    init(frame: CGRect, text: NSAttributedString) {
        self.text = text
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func attributedText(_ text: String, color: NSColor, fontSize: CGFloat, alignment: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        switch alignment {
        case 0: paragraph.alignment = .left
        case 1: paragraph.alignment = .right
        default: paragraph.alignment = .center
        }
        paragraph.lineBreakMode = .byWordWrapping

        return NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
    }

    static func measure(_ text: NSAttributedString, available: CGSize) -> CGSize {
        let maximumWidth = min(available.width, 720)
        let measured = text.boundingRect(
            with: NSSize(width: maximumWidth, height: .greatestFiniteMagnitude),
            options: Self.drawingOptions
        )
        return CGSize(
            width: max(1, min(maximumWidth, ceil(measured.width) + 2)),
            height: max(1, min(available.height, ceil(measured.height) + 2))
        )
    }

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        text.draw(with: bounds, options: Self.drawingOptions.union(.truncatesLastVisibleLine))
    }
}

extension NSScreen {
    var tattooDisplayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    var tattooPlacementFrame: CGRect {
        visibleFrame.insetBy(dx: 18, dy: 18)
    }
}
