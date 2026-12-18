import AppKit
import SwiftUI

@MainActor
final class ScreenPositionPicker: NSObject, NSWindowDelegate {
    private let panel: PositionPanel
    private let surface: PositionSurface
    private var completion: (@MainActor (UnitPoint?, Bool) -> Void)?

    init(
        desktop: CGRect,
        insetArea: CGRect,
        preview: NSView,
        anchor: UnitPoint,
        completion: @escaping @MainActor (UnitPoint?, Bool) -> Void
    ) {
        self.completion = completion
        self.panel = PositionPanel(contentRect: desktop)
        self.surface = PositionSurface(
            frame: CGRect(origin: .zero, size: desktop.size),
            insetArea: insetArea,
            preview: preview,
            anchor: anchor
        )
        super.init()
        surface.onConfirm = { [weak self] in self?.confirm() }
        surface.onCancel = { [weak self] in self?.cancel() }
        panel.onCancel = { [weak self] in self?.cancel() }
        panel.contentView = surface
        panel.delegate = self
    }

    func present() {
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(surface)
    }

    func cancel() {
        finish(with: nil, returnToEditor: true)
    }

    func windowDidResignKey(_ notification: Notification) {
        finish(with: nil, returnToEditor: false)
    }

    private func confirm() {
        finish(with: surface.anchor, returnToEditor: true)
    }

    private func finish(with anchor: UnitPoint?, returnToEditor: Bool) {
        guard let completion else { return }
        self.completion = nil
        panel.orderOut(nil)
        completion(anchor, returnToEditor)
    }
}

@MainActor
private final class PositionPanel: NSPanel {
    var onCancel: (() -> Void)?

    init(contentRect: CGRect) {
        super.init(contentRect: contentRect, styleMask: .borderless, backing: .buffered, defer: false)
        title = "화면에서 배치"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary, .canJoinAllApplications]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

@MainActor
private final class PositionSurface: NSView {
    private let area: CGRect
    private let contentSize: CGSize
    private let marker = PositionMarker()
    private let controls = NSVisualEffectView()
    private var controlsTop: NSLayoutConstraint?
    private var controlsBottom: NSLayoutConstraint?
    private var dragOffset = CGPoint.zero

    private(set) var anchor: UnitPoint
    var onConfirm: (() -> Void)?
    var onCancel: (() -> Void)?

    init(frame: CGRect, insetArea: CGRect, preview: NSView, anchor: UnitPoint) {
        self.area = insetArea
        self.anchor = anchor
        self.contentSize = preview.frame.size
        super.init(frame: frame)
        marker.wantsLayer = true
        marker.layer?.cornerRadius = 8
        marker.layer?.borderWidth = 2
        marker.layer?.borderColor = NSColor.controlAccentColor.cgColor
        marker.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        preview.setFrameOrigin(CGPoint(x: 6, y: 6))
        marker.addSubview(preview)
        addSubview(marker)
        installControls()
        updateMarker()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.28).setFill()
        dirtyRect.fill(using: .copy)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if marker.frame.contains(point) {
            dragOffset = CGPoint(x: point.x - marker.frame.midX, y: point.y - marker.frame.midY)
        } else {
            dragOffset = .zero
            moveMarker(to: point)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        moveMarker(to: CGPoint(x: point.x - dragOffset.x, y: point.y - dragOffset.y))
    }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
            let center = CGPoint(x: marker.frame.midX, y: marker.frame.midY)
            switch event.keyCode {
            case 36, 76:
                onConfirm?()
            case 53:
                onCancel?()
            case 123:
                moveMarker(to: CGPoint(x: center.x - step, y: center.y))
            case 124:
                moveMarker(to: CGPoint(x: center.x + step, y: center.y))
            case 125:
                moveMarker(to: CGPoint(x: center.x, y: center.y - step))
            case 126:
                moveMarker(to: CGPoint(x: center.x, y: center.y + step))
            default:
                super.keyDown(with: event)
            }
        } else {
            super.keyDown(with: event)
        }
    }

    private func moveMarker(to center: CGPoint) {
        anchor = TattooPlacement.freeAnchor(at: center, contentSize: contentSize, in: area)
        updateMarker()
    }

    private func updateMarker() {
        marker.frame = TattooPlacement.free(anchor).frame(for: contentSize, in: area).insetBy(dx: -6, dy: -6)
        if let controlsTop, let controlsBottom {
            let controlsShouldBeAbove = marker.frame.midY < bounds.midY
            if controlsTop.isActive != controlsShouldBeAbove {
                controlsTop.isActive = false
                controlsBottom.isActive = false
                (controlsShouldBeAbove ? controlsTop : controlsBottom).isActive = true
            }
        }
    }

    private func installControls() {
        let hint = NSTextField(labelWithString: "화면을 클릭하거나 드래그해 위치를 고르세요.")
        hint.lineBreakMode = .byTruncatingTail
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let cancel = NSButton(title: "취소", target: self, action: #selector(cancelPosition))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        let confirm = NSButton(title: "위치 선택", target: self, action: #selector(confirmPosition))
        confirm.bezelStyle = .rounded
        confirm.keyEquivalent = "\r"

        let stack = NSStackView(views: [hint, cancel, confirm])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        controls.material = .popover
        controls.blendingMode = .withinWindow
        controls.state = .active
        controls.wantsLayer = true
        controls.layer?.cornerRadius = 12
        controls.layer?.masksToBounds = true
        controls.translatesAutoresizingMaskIntoConstraints = false
        controls.addSubview(stack)
        addSubview(controls)

        let top = controls.topAnchor.constraint(equalTo: topAnchor, constant: 18)
        let bottom = controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18)
        controlsTop = top
        controlsBottom = bottom
        NSLayoutConstraint.activate([
            controls.centerXAnchor.constraint(equalTo: centerXAnchor),
            controls.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            top,
            stack.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: controls.topAnchor, constant: 11),
            stack.bottomAnchor.constraint(equalTo: controls.bottomAnchor, constant: -11)
        ])
    }

    @objc private func confirmPosition() {
        onConfirm?()
    }

    @objc private func cancelPosition() {
        onCancel?()
    }
}

@MainActor
private final class PositionMarker: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
