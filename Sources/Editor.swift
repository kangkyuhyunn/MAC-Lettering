import AppKit
import SwiftUI

@MainActor
struct TattooEditor: View {
    @ObservedObject var model: TattooEditorModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                previewPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .textBackgroundColor))
                Divider()
                inspector
                    .frame(width: 304)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
            Divider()
            footer
        }
        .disabled(model.isChoosingPosition)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            model.refreshDisplays()
        }
    }

    private var previewPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                sectionTitle("화면 미리보기")
                Spacer(minLength: 12)
                displayPicker
            }
            TattooScreenPreview(model: model)
        }
        .padding(24)
    }

    private var displayPicker: some View {
        Group {
            if model.displays.count > 1 {
                Picker("디스플레이", selection: $model.displayID) {
                    ForEach(model.displays, id: \.tattooDisplayID) { screen in
                        Text(screen.localizedName).tag(screen.tattooDisplayID)
                    }
                }
                .labelsHidden()
                .fixedSize(horizontal: true, vertical: false)
            } else if let screen = model.selectedDisplay {
                Label(screen.localizedName, systemImage: "display")
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }

    private var inspector: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 17) {
                VStack(alignment: .leading, spacing: 8) {
                    sectionTitle("문구")
                    textEntry
                }
                textFormatting
                Divider()
                placementControls
            }
            .padding(20)
        }
    }

    private var textEntry: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $model.text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(7)
                .accessibilityLabel("고정할 문구")
            if model.text.isEmpty {
                Text("고정할 문구를 입력하세요")
                    .font(.body)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
                    .padding(.leading, 12)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 82)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.72))
                .allowsHitTesting(false)
        }
    }

    private var textFormatting: some View {
        let wholePoints = Binding(
            get: { model.textSize },
            set: { model.textSize = $0.rounded() }
        )

        return GroupBox {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 5) {
                    LabeledContent("글자 크기") {
                        Text("\(Int(model.textSize)) pt")
                            .monospacedDigit()
                    }
                    Slider(value: wholePoints, in: 16...160) { Text("글자 크기") }
                        .labelsHidden()
                }

                Divider()
                LabeledContent("글자색") {
                    ColorPicker("글자색", selection: $model.textColor, supportsOpacity: false)
                        .labelsHidden()
                }
            }
            .font(.callout)
            .padding(3)
        }
    }

    private var placementControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            sectionTitle("화면 위치")
            Picker("배치 방식", selection: Binding(
                get: { model.isFreePlacement },
                set: { model.selectFreePlacement($0) }
            )) {
                Text("프리셋").tag(false)
                Text("자유 배치").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch model.placement {
            case .preset(let position):
                presetGrid
                Text(position.title)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("선택한 위치, \(position.title)")
            case .free:
                Text("미리보기에서 클릭하거나 드래그하세요.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                nudgeControls
            }

            Button(action: model.choosePositionOnScreen) {
                Label("화면에서 배치…", systemImage: "cursorarrow.rays")
            }
            .disabled(!model.hasContent || model.selectedDisplay == nil)
            .help("실제 화면에서 고정할 위치 선택")
        }
    }

    private var presetGrid: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { column in
                        presetButton(TattooPosition.allCases[row * 3 + column])
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("위치 프리셋")
    }

    private func presetButton(_ position: TattooPosition) -> some View {
        let selected = model.placement == .preset(position)
        let shape = RoundedRectangle(cornerRadius: 6)
        return Button {
            model.selectPreset(position)
        } label: {
            Image(systemName: position.previewSymbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(selected ? Color.accentColor.opacity(0.12) : Color(nsColor: .controlBackgroundColor), in: shape)
                .overlay {
                    shape.strokeBorder(selected ? Color.accentColor.opacity(0.42) : Color(nsColor: .separatorColor).opacity(0.72))
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(Color.accentColor)
                            .padding(4)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(position.title)
        .accessibilityLabel(position.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var nudgeControls: some View {
        ControlGroup {
            nudgeButton("왼쪽으로 이동", symbol: "chevron.left", dx: -1, dy: 0)
            nudgeButton("위로 이동", symbol: "chevron.up", dx: 0, dy: -1)
            nudgeButton("아래로 이동", symbol: "chevron.down", dx: 0, dy: 1)
            nudgeButton("오른쪽으로 이동", symbol: "chevron.right", dx: 1, dy: 0)
        }
        .controlSize(.small)
        .accessibilityLabel("위치 미세 조정")
    }

    private func nudgeButton(_ title: String, symbol: String, dx: CGFloat, dy: CGFloat) -> some View {
        Button {
            model.nudgeFreePosition(dx: dx, dy: dy)
        } label: {
            Image(systemName: symbol)
        }
        .accessibilityLabel(title)
        .help(title)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("고정 해제", action: model.unpin)
                .disabled(!model.isPinned)
            Button(model.isPinned ? "변경 적용" : "고정하기", action: model.pin)
                .buttonStyle(.borderedProminent)
                .disabled(!model.hasContent || model.selectedDisplay == nil)
        }
        .controlSize(.large)
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(.bar)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }
}

@MainActor
private struct TattooScreenPreview: View {
    @ObservedObject var model: TattooEditorModel
    @FocusState private var isPlacementFocused: Bool
    @GestureState private var isDragging = false

    private let screenShape = RoundedRectangle(cornerRadius: 13)

    var body: some View {
        GeometryReader { proxy in
            let screen = model.selectedDisplay
            let desktop = screen?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
            let available = (screen?.tattooPlacementFrame ?? desktop.insetBy(dx: 18, dy: 18))
                .offsetBy(dx: -desktop.minX, dy: -desktop.minY)
            let scale = min(proxy.size.width / max(1, desktop.width), proxy.size.height / max(1, desktop.height))
            let screenSize = CGSize(width: desktop.width * scale, height: desktop.height * scale)
            let size = model.tattooContent?.renderedSize(in: available.size, at: model.placement) ?? .zero
            let frame = model.placement.frame(for: size, in: available)
            let mark = CGPoint(x: frame.midX * scale, y: (desktop.height - frame.midY) * scale)
            let markSize = CGSize(width: frame.width * scale, height: frame.height * scale)

            ZStack {
                screenSurface
                    .frame(width: screenSize.width, height: screenSize.height)
                    .accessibilityHidden(true)

                if model.isFreePlacement {
                    if isDragging || isPlacementFocused || !model.hasContent {
                        placementGuides(at: mark)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    freeTarget { point in
                        guard scale > 0 else { return }
                        let center = CGPoint(x: point.x / scale, y: desktop.height - point.y / scale)
                        let anchor = TattooPlacement.freeAnchor(at: center, contentSize: size, in: available)
                        model.setFreePosition(anchor)
                    }
                }

                if model.hasContent {
                    previewText(size: markSize, scale: scale)
                        .position(mark)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: screenSize.width, height: screenSize.height)
            .clipShape(screenShape)
            .overlay {
                screenShape.strokeBorder(.white.opacity(0.18))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .shadow(color: .black.opacity(0.13), radius: 10, x: 0, y: 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("디스플레이 미리보기")
    }

    @ViewBuilder
    private var screenSurface: some View {
        if let wallpaper = model.previewWallpaper {
            Image(decorative: wallpaper, scale: 1)
                .resizable()
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.23, green: 0.32, blue: 0.50),
                    Color(red: 0.13, green: 0.22, blue: 0.36),
                    Color(red: 0.09, green: 0.14, blue: 0.23)
                ],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
        }
    }

    private func placementGuides(at marker: CGPoint) -> some View {
        Canvas { context, dimensions in
            let guides = Path { path in
                path.move(to: CGPoint(x: marker.x, y: 0))
                path.addLine(to: CGPoint(x: marker.x, y: dimensions.height))
                path.move(to: CGPoint(x: 0, y: marker.y))
                path.addLine(to: CGPoint(x: dimensions.width, y: marker.y))
            }
            context.stroke(guides, with: .color(.black.opacity(0.33)), style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            context.stroke(guides, with: .color(.white.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
    }

    private func freeTarget(onDrag: @escaping (CGPoint) -> Void) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDragging) { _, dragging, _ in dragging = true }
                    .onChanged { drag in onDrag(drag.location) }
            )
            .focusable()
            .focused($isPlacementFocused)
            .onMoveCommand { direction in
                switch direction {
                case .left: model.nudgeFreePosition(dx: -1)
                case .right: model.nudgeFreePosition(dx: 1)
                case .up: model.nudgeFreePosition(dy: -1)
                case .down: model.nudgeFreePosition(dy: 1)
                @unknown default: break
                }
            }
            .accessibilityLabel("자유 배치 영역")
            .accessibilityValue(placementValue)
            .accessibilityHint("방향키나 미세 조정 버튼으로 위치를 바꿀 수 있습니다.")
    }

    private var placementValue: String {
        let focus = model.placement.anchor
        return "가로 \(Int((focus.x * 100).rounded()))%, 세로 \(Int((focus.y * 100).rounded()))%"
    }

    private func previewText(size: CGSize, scale: CGFloat) -> some View {
        Text(model.text)
            .font(.system(size: max(1, model.textSize * scale), weight: .semibold))
            .foregroundStyle(model.textColor)
            .multilineTextAlignment(textAlignment)
            .minimumScaleFactor(0.8)
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private var textAlignment: TextAlignment {
        guard case .preset(let position) = model.placement else { return .center }
        switch position.anchor.x {
        case 0: return .leading
        case 1: return .trailing
        default: return .center
        }
    }
}

private extension TattooEditorModel {
    func nudgeFreePosition(dx: CGFloat = 0, dy: CGFloat = 0) {
        let focus = placement.anchor
        setFreePosition(UnitPoint(x: focus.x + dx * 0.01, y: focus.y + dy * 0.01))
    }
}

private extension TattooPosition {
    var previewSymbol: String {
        switch self {
        case .topLeft: "arrow.up.left"
        case .topCenter: "arrow.up"
        case .topRight: "arrow.up.right"
        case .centerLeft: "arrow.left"
        case .center: "circle"
        case .centerRight: "arrow.right"
        case .bottomLeft: "arrow.down.left"
        case .bottomCenter: "arrow.down"
        case .bottomRight: "arrow.down.right"
        }
    }
}
