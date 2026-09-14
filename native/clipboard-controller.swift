import AppKit
import ApplicationServices
import Foundation
import IOKit.hid

private let slotNames = ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8"]
private let hardwareLayout = [
    ["S8", "S7", "S6", "S5"],
    ["S4", "S3", "S2", "S1"],
]
private let syntheticEventTag: Int64 = 0x4549434C

private struct KeyMap: Codable {
    let S1: Int
    let S2: Int
    let S3: Int
    let S4: Int
    let S5: Int
    let S6: Int
    let S7: Int
    let S8: Int

    var slotsByKeyCode: [Int64: String] {
        [
            Int64(S1): "S1", Int64(S2): "S2", Int64(S3): "S3", Int64(S4): "S4",
            Int64(S5): "S5", Int64(S6): "S6", Int64(S7): "S7", Int64(S8): "S8",
        ]
    }

    var allKeyCodes: [Int] { [S1, S2, S3, S4, S5, S6, S7, S8] }

    static let discoveryPlaceholder = KeyMap(
        S1: -1, S2: -1, S3: -1, S4: -1, S5: -1, S6: -1, S7: -1, S8: -1
    )
}

private struct PasteboardSnapshot {
    let items: [[NSPasteboard.PasteboardType: Data]]

    var isEmpty: Bool { items.isEmpty || items.allSatisfy(\.isEmpty) }

    static func capture(_ pasteboard: NSPasteboard = .general) -> PasteboardSnapshot {
        let items = (pasteboard.pasteboardItems ?? []).compactMap { item -> [NSPasteboard.PasteboardType: Data]? in
            var captured: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) { captured[type] = data }
            }
            return captured.isEmpty ? nil : captured
        }
        return PasteboardSnapshot(items: items)
    }

    @discardableResult
    func write(to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        guard !isEmpty else { return true }
        let pasteboardItems = items.map { captured -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in captured { item.setData(data, forType: type) }
            return item
        }
        return pasteboard.writeObjects(pasteboardItems)
    }
}

private final class ClipboardSlotStore {
    private var storage: [String: PasteboardSnapshot] = [:]

    func contains(_ slot: String) -> Bool { storage[slot] != nil }

    func put(_ snapshot: PasteboardSnapshot, in slot: String) {
        precondition(slotNames.contains(slot))
        precondition(!snapshot.isEmpty)
        storage[slot] = snapshot
    }

    func take(_ slot: String) -> PasteboardSnapshot? {
        storage.removeValue(forKey: slot)
    }

    func snapshot(for slot: String) -> PasteboardSnapshot? { storage[slot] }

    func clear() { storage.removeAll() }
}

private enum PreviewKind: String {
    case empty
    case text
    case image
    case file
    case rich
}

private struct ClipboardPreview {
    let kind: PreviewKind
    let title: String
    let detail: String
    let image: NSImage?

    static func empty(slot: String) -> ClipboardPreview {
        ClipboardPreview(
            kind: .empty,
            title: "空槽位",
            detail: "选择内容后按 \(slot) 复制",
            image: nil
        )
    }

    static func loading(title: String) -> ClipboardPreview {
        ClipboardPreview(kind: .rich, title: title, detail: "请稍候", image: nil)
    }

    static func from(_ snapshot: PasteboardSnapshot) -> ClipboardPreview {
        let flattened = snapshot.items.flatMap { $0.map { ($0.key, $0.value) } }

        let fileURLs = flattened.compactMap { type, data -> URL? in
            guard type == .fileURL,
                  let value = String(data: data, encoding: .utf8) else { return nil }
            return URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if let first = fileURLs.first {
            let icon = first.isFileURL ? NSWorkspace.shared.icon(forFile: first.path) : nil
            return ClipboardPreview(
                kind: .file,
                title: first.lastPathComponent.isEmpty ? "文件" : first.lastPathComponent,
                detail: fileURLs.count > 1 ? "共 \(fileURLs.count) 个文件" : "文件",
                image: icon
            )
        }

        for type in [NSPasteboard.PasteboardType.png, .tiff] {
            if let data = flattened.first(where: { $0.0 == type })?.1,
               let image = NSImage(data: data) {
                return ClipboardPreview(kind: .image, title: "图片", detail: "再次按键粘贴", image: image)
            }
        }

        let textTypes: [NSPasteboard.PasteboardType] = [.string, .init("public.utf8-plain-text"), .init("public.text")]
        for type in textTypes {
            if let data = flattened.first(where: { $0.0 == type })?.1,
               let value = String(data: data, encoding: .utf8) {
                let compact = value.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let summary = compact.count > 64 ? String(compact.prefix(64)) + "…" : compact
                return ClipboardPreview(
                    kind: .text,
                    title: summary.isEmpty ? "空文本" : summary,
                    detail: "文字 · 再次按键粘贴",
                    image: NSImage(systemSymbolName: "text.alignleft", accessibilityDescription: nil)
                )
            }
        }

        return ClipboardPreview(
            kind: .rich,
            title: "富内容",
            detail: "\(flattened.count) 种格式 · 再次按键粘贴",
            image: NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        )
    }
}

private final class SlotRowView: NSView {
    private let slot: String
    private let keyLabel = NSTextField(labelWithString: "")
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let detailLabel = NSTextField(labelWithString: "")
    private var isOccupied = false

    init(slot: String) {
        self.slot = slot
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        keyLabel.stringValue = slot
        keyLabel.font = .monospacedSystemFont(ofSize: 13, weight: .bold)
        keyLabel.alignment = .center
        keyLabel.textColor = .labelColor

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.contentTintColor = .secondaryLabelColor

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        titleLabel.alignment = .center
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        detailLabel.font = .systemFont(ofSize: 10, weight: .regular)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.lineBreakMode = .byTruncatingTail
        detailLabel.alignment = .center
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let labels = NSStackView(views: [titleLabel, detailLabel])
        labels.orientation = .vertical
        labels.spacing = 2
        labels.alignment = .centerX
        labels.translatesAutoresizingMaskIntoConstraints = false
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        for view in [keyLabel, iconView, labels] { addSubview(view) }
        keyLabel.translatesAutoresizingMaskIntoConstraints = false
        iconView.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 104),
            keyLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            keyLabel.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            iconView.topAnchor.constraint(equalTo: keyLabel.bottomAnchor, constant: 4),
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30),
            labels.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            labels.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            labels.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 5),
            labels.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8),
        ])

        render(.empty(slot: slot))
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let outerRect = bounds.insetBy(dx: 1, dy: 1)
        let outerPath = chamferedPath(in: outerRect, cut: 13)
        let borderColor: NSColor
        let fillColor: NSColor
        if isOccupied {
            borderColor = .systemOrange
            fillColor = NSColor.systemOrange.withAlphaComponent(0.10)
        } else {
            borderColor = NSColor.separatorColor
            fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.42)
        }
        fillColor.setFill()
        outerPath.fill()
        borderColor.withAlphaComponent(isOccupied ? 0.9 : 0.58).setStroke()
        outerPath.lineWidth = isOccupied ? 1.6 : 1
        outerPath.stroke()

        let innerPath = chamferedPath(in: bounds.insetBy(dx: 5, dy: 5), cut: 10)
        borderColor.withAlphaComponent(isOccupied ? 0.34 : 0.18).setStroke()
        innerPath.lineWidth = 1
        innerPath.stroke()
    }

    func render(_ preview: ClipboardPreview) {
        titleLabel.stringValue = preview.title
        detailLabel.stringValue = preview.detail
        iconView.image = preview.image ?? NSImage(
            systemSymbolName: preview.kind == .empty ? "square.dashed" : "doc.on.clipboard",
            accessibilityDescription: nil
        )
        iconView.contentTintColor = preview.kind == .empty ? .tertiaryLabelColor : .controlAccentColor
        alphaValue = preview.kind == .empty ? 0.72 : 1
        isOccupied = preview.kind != .empty
        needsDisplay = true
    }

}

private func chamferedPath(in rect: NSRect, cut: CGFloat) -> NSBezierPath {
    let path = NSBezierPath()
    path.move(to: NSPoint(x: rect.minX + cut, y: rect.minY))
    path.line(to: NSPoint(x: rect.maxX - cut, y: rect.minY))
    path.line(to: NSPoint(x: rect.maxX, y: rect.minY + cut))
    path.line(to: NSPoint(x: rect.maxX, y: rect.maxY - cut))
    path.line(to: NSPoint(x: rect.maxX - cut, y: rect.maxY))
    path.line(to: NSPoint(x: rect.minX + cut, y: rect.maxY))
    path.line(to: NSPoint(x: rect.minX, y: rect.maxY - cut))
    path.line(to: NSPoint(x: rect.minX, y: rect.minY + cut))
    path.close()
    return path
}

private final class ModeDialView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        let title = NSTextField(labelWithString: "剪贴板模式")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.alignment = .center

        let state = NSTextField(labelWithString: "已开启")
        state.font = .systemFont(ofSize: 20, weight: .bold)
        state.textColor = .systemGreen
        state.alignment = .center

        let hint = NSTextField(labelWithString: "S7 长按 3 秒退出")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.alignment = .center

        let labels = NSStackView(views: [title, state, hint])
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 4
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labels)

        let preferredWidth = widthAnchor.constraint(equalToConstant: 160)
        preferredWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            preferredWidth,
            heightAnchor.constraint(greaterThanOrEqualToConstant: 218),
            labels.centerXAnchor.constraint(equalTo: centerXAnchor),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 14),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let diameter = min(bounds.width, bounds.height) - 8
        let circleRect = NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
        NSColor.controlBackgroundColor.withAlphaComponent(0.42).setFill()
        NSBezierPath(ovalIn: circleRect).fill()
        NSColor.separatorColor.withAlphaComponent(0.72).setStroke()
        let outer = NSBezierPath(ovalIn: circleRect)
        outer.lineWidth = 1.5
        outer.stroke()
        let inner = NSBezierPath(ovalIn: circleRect.insetBy(dx: 7, dy: 7))
        inner.lineWidth = 1
        NSColor.separatorColor.withAlphaComponent(0.30).setStroke()
        inner.stroke()
    }
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ClipboardOverlayController: NSObject, NSWindowDelegate {
    private let panel: PassivePanel
    private let statusItem: NSStatusItem
    private let exitNotice = NSVisualEffectView()
    private let frameAutosaveName = "EasyInputClipboardOverlay"
    private var rows: [String: SlotRowView] = [:]
    private var exitHideWorkItem: DispatchWorkItem?

    override init() {
        panel = PassivePanel(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 340),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = true
        panel.minSize = NSSize(width: 640, height: 300)
        panel.contentMinSize = NSSize(width: 640, height: 300)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let savedFrameKey = "NSWindow Frame \(frameAutosaveName)"
        let hasSavedFrame = UserDefaults.standard.string(forKey: savedFrameKey) != nil
        panel.setFrameAutosaveName(frameAutosaveName)
        panel.setContentSize(NSSize(width: 780, height: 340))
        if hasSavedFrame { _ = panel.setFrameUsingName(frameAutosaveName) }
        panel.delegate = self

        statusItem.isVisible = false
        statusItem.button?.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "EasyInput 剪贴板")
        statusItem.button?.toolTip = "显示 EasyInput 剪贴板窗口"
        statusItem.button?.target = self
        statusItem.button?.action = #selector(reopenFromStatusItem)

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        panel.contentView = effect

        let title = NSTextField(labelWithString: "剪贴板模式")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .labelColor

        let hint = NSTextField(labelWithString: "拖动边缘调整大小 · 长按 S7 三秒退出")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [title, hint])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let closeButton = NSButton()
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭剪贴板窗口")
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "隐藏窗口；可从菜单栏重新打开"
        closeButton.target = self
        closeButton.action = #selector(hideFromCloseButton)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let header = NSStackView(views: [titleStack, spacer, closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 14
        stack.alignment = .leading
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        let keyGrid = NSStackView()
        keyGrid.orientation = .vertical
        keyGrid.spacing = 10
        keyGrid.alignment = .leading
        keyGrid.distribution = .fillEqually

        for hardwareRow in hardwareLayout {
            let keyRow = NSStackView()
            keyRow.orientation = .horizontal
            keyRow.spacing = 8
            keyRow.alignment = .centerY
            keyRow.distribution = .fillEqually
            for slot in hardwareRow {
                let card = SlotRowView(slot: slot)
                card.setContentHuggingPriority(.defaultLow, for: .horizontal)
                card.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
                rows[slot] = card
                keyRow.addArrangedSubview(card)
            }
            keyRow.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            keyGrid.addArrangedSubview(keyRow)
            keyRow.widthAnchor.constraint(equalTo: keyGrid.widthAnchor).isActive = true
        }

        let dial = ModeDialView()
        let board = NSStackView(views: [dial, keyGrid])
        board.orientation = .horizontal
        board.spacing = 16
        board.alignment = .centerY
        board.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(board)
        board.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        keyGrid.setContentHuggingPriority(.defaultLow, for: .horizontal)
        keyGrid.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        keyGrid.setContentHuggingPriority(.defaultLow, for: .vertical)
        board.setContentHuggingPriority(.defaultLow, for: .vertical)
        board.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        dial.heightAnchor.constraint(equalTo: board.heightAnchor).isActive = true
        keyGrid.heightAnchor.constraint(equalTo: board.heightAnchor).isActive = true

        effect.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -16),
        ])

        exitNotice.material = .popover
        exitNotice.blendingMode = .withinWindow
        exitNotice.state = .active
        exitNotice.wantsLayer = true
        exitNotice.layer?.cornerRadius = 14
        exitNotice.layer?.masksToBounds = true
        exitNotice.translatesAutoresizingMaskIntoConstraints = false
        exitNotice.isHidden = true

        let exitTitle = NSTextField(labelWithString: "已退出剪贴板模式")
        exitTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        exitTitle.textColor = .labelColor
        exitTitle.alignment = .center
        let exitDetail = NSTextField(labelWithString: "槽位已清空")
        exitDetail.font = .systemFont(ofSize: 12, weight: .regular)
        exitDetail.textColor = .secondaryLabelColor
        exitDetail.alignment = .center
        let exitStack = NSStackView(views: [exitTitle, exitDetail])
        exitStack.orientation = .vertical
        exitStack.alignment = .centerX
        exitStack.spacing = 6
        exitStack.translatesAutoresizingMaskIntoConstraints = false
        exitNotice.addSubview(exitStack)
        effect.addSubview(exitNotice)
        NSLayoutConstraint.activate([
            exitNotice.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            exitNotice.centerYAnchor.constraint(equalTo: effect.centerYAnchor),
            exitNotice.widthAnchor.constraint(equalToConstant: 320),
            exitNotice.heightAnchor.constraint(equalToConstant: 96),
            exitStack.centerXAnchor.constraint(equalTo: exitNotice.centerXAnchor),
            exitStack.centerYAnchor.constraint(equalTo: exitNotice.centerYAnchor),
            exitStack.leadingAnchor.constraint(greaterThanOrEqualTo: exitNotice.leadingAnchor, constant: 20),
            exitStack.trailingAnchor.constraint(lessThanOrEqualTo: exitNotice.trailingAnchor, constant: -20),
        ])
        if !hasSavedFrame { positionPanel() }
    }

    func windowDidMove(_ notification: Notification) {
        panel.saveFrame(usingName: frameAutosaveName)
    }

    func windowDidEndLiveResize(_ notification: Notification) {
        panel.saveFrame(usingName: frameAutosaveName)
    }

    func show() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        exitNotice.isHidden = true
        statusItem.isVisible = true
        panel.orderFrontRegardless()
    }

    func hide() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        exitNotice.isHidden = true
        panel.orderOut(nil)
        statusItem.isVisible = false
    }

    func showExitReminderThenHide() {
        exitHideWorkItem?.cancel()
        statusItem.isVisible = false
        exitNotice.isHidden = false
        panel.orderFrontRegardless()
        emit(["state": "overlay_exit_reminder_shown", "durationMilliseconds": 1_200])

        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.exitNotice.isHidden = true
            self.panel.orderOut(nil)
            self.exitHideWorkItem = nil
            emit(["state": "overlay_hidden", "reason": "mode_exit_reminder_complete"])
        }
        exitHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1_200), execute: workItem)
    }

    func render(slot: String, snapshot: PasteboardSnapshot?) {
        rows[slot]?.render(snapshot.map(ClipboardPreview.from) ?? .empty(slot: slot))
    }

    func render(slot: String, status: String) {
        rows[slot]?.render(.loading(title: status))
    }

    func clear() {
        for slot in slotNames { render(slot: slot, snapshot: nil) }
    }

    @objc private func hideFromCloseButton() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        exitNotice.isHidden = true
        panel.orderOut(nil)
        emit(["state": "overlay_hidden", "reason": "close_button"])
    }

    @objc private func reopenFromStatusItem() {
        panel.orderFrontRegardless()
        emit(["state": "overlay_shown", "reason": "status_item"])
    }

    private func positionPanel() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let frame = panel.frame
        panel.setFrameOrigin(NSPoint(
            x: visible.maxX - frame.width - 20,
            y: visible.maxY - frame.height - 20
        ))
    }
}

private struct FirmwareClipboardEvent {
    let type: UInt8
    let value: UInt8
    let sequence: UInt32
}

private func parseFirmwareClipboardReport(
    reportID: UInt32,
    bytes: [UInt8]
) -> FirmwareClipboardEvent? {
    // IOHID may expose the report ID both as the callback argument and as the
    // first byte of the report buffer. Accept that real macOS shape as well as
    // backends that strip the leading ID or report it only in the buffer.
    let bufferCarriesID = bytes.first == 0x11
    guard reportID == 0x11 || (reportID == 0 && bufferCarriesID) else { return nil }
    let payload = bufferCarriesID ? Array(bytes.dropFirst()) : bytes
    guard payload.count >= 10,
          payload[0] == 0x06,
          payload[1] == 0,
          payload[2] == 1,
          payload[3] == 6 else { return nil }

    let sequence = UInt32(payload[6]) |
        (UInt32(payload[7]) << 8) |
        (UInt32(payload[8]) << 16) |
        (UInt32(payload[9]) << 24)
    return FirmwareClipboardEvent(
        type: payload[4],
        value: payload[5],
        sequence: sequence
    )
}

private final class EasyInputHIDReceiver {
    private let manager: IOHIDManager
    private let rawDiagnostics: Bool
    private let onEvent: (FirmwareClipboardEvent) -> Void
    private let onDisconnect: () -> Void

    init(
        rawDiagnostics: Bool = false,
        onEvent: @escaping (FirmwareClipboardEvent) -> Void,
        onDisconnect: @escaping () -> Void
    ) {
        manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        self.rawDiagnostics = rawDiagnostics
        self.onEvent = onEvent
        self.onDisconnect = onDisconnect
    }

    func start() -> Bool {
        let matching = [
            kIOHIDVendorIDKey as String: NSNumber(value: 0x303A),
            kIOHIDProductIDKey as String: NSNumber(value: 0x1006),
        ] as CFDictionary
        IOHIDManagerSetDeviceMatching(manager, matching)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterInputReportCallback(
            manager,
            { context, result, _, _, reportID, report, reportLength in
                guard let context else { return }
                let receiver = Unmanaged<EasyInputHIDReceiver>
                    .fromOpaque(context).takeUnretainedValue()
                receiver.receive(
                    result: result,
                    reportID: reportID,
                    report: report,
                    reportLength: reportLength
                )
            },
            context
        )
        IOHIDManagerRegisterDeviceRemovalCallback(
            manager,
            { context, _, _, _ in
                guard let context else { return }
                let receiver = Unmanaged<EasyInputHIDReceiver>
                    .fromOpaque(context).takeUnretainedValue()
                receiver.onDisconnect()
            },
            context
        )
        IOHIDManagerScheduleWithRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.commonModes.rawValue
        )
        let result = IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        if result != kIOReturnSuccess {
            emit(["state": "hid_manager_open_failed", "code": result])
            return false
        }
        return true
    }

    private func receive(
        result: IOReturn,
        reportID: UInt32,
        report: UnsafeMutablePointer<UInt8>,
        reportLength: CFIndex
    ) {
        guard result == kIOReturnSuccess, reportLength > 0 else { return }
        let bytes = Array(UnsafeBufferPointer(start: report, count: reportLength))
        if rawDiagnostics {
            emit([
                "state": "hid_raw_report",
                "reportId": reportID,
                "length": reportLength,
                "prefix": bytes.prefix(12).map { String(format: "%02X", $0) }.joined(separator: " "),
            ])
        }
        guard let event = parseFirmwareClipboardReport(
            reportID: reportID,
            bytes: bytes
        ) else { return }
        onEvent(event)
    }

    deinit {
        IOHIDManagerUnscheduleFromRunLoop(
            manager,
            CFRunLoopGetMain(),
            CFRunLoopMode.commonModes.rawValue
        )
        IOHIDManagerClose(manager, IOOptionBits(kIOHIDOptionsTypeNone))
    }
}

private final class ClipboardController {
    private let keyMap: KeyMap
    private let holdMilliseconds: Int
    private let store = ClipboardSlotStore()
    private let overlay = ClipboardOverlayController()
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var hidReceiver: EasyInputHIDReceiver?
    private var modeEnabled = false
    private var lastFirmwareSequence: UInt32?
    private var s7IsDown = false
    private var s7LongPressTriggered = false
    private var s7Flags: CGEventFlags = []
    private var holdWorkItem: DispatchWorkItem?
    private var busySlots = Set<String>()
    private var clipboardOperationInProgress = false
    private var discoverOnly = false

    init(keyMap: KeyMap, holdMilliseconds: Int) {
        self.keyMap = keyMap
        self.holdMilliseconds = holdMilliseconds
    }

    func start(discoverOnly: Bool = false) -> Bool {
        self.discoverOnly = discoverOnly
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) |
            (CGEventMask(1) << CGEventType.keyUp.rawValue)
        let options: CGEventTapOptions = discoverOnly ? .listenOnly : .defaultTap
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: options,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<ClipboardController>.fromOpaque(info).takeUnretainedValue()
                return controller.handle(type: type, event: event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        eventTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func startHID(rawDiagnostics: Bool = false) -> Bool {
        let receiver = EasyInputHIDReceiver(
            rawDiagnostics: rawDiagnostics,
            onEvent: { [weak self] event in
                self?.acceptFirmwareEvent(event)
            },
            onDisconnect: { [weak self] in
                self?.handleDeviceDisconnect()
            }
        )
        guard receiver.start() else { return false }
        hidReceiver = receiver
        return true
    }

    private func handle(
        type: CGEventType,
        event: CGEvent
    ) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard type == .keyDown || type == .keyUp else { return Unmanaged.passUnretained(event) }
        if event.getIntegerValueField(.eventSourceUserData) == syntheticEventTag {
            return Unmanaged.passUnretained(event)
        }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        if discoverOnly {
            if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                emit(["state": "key_observed", "keyCode": keyCode, "flags": event.flags.rawValue])
            }
            return Unmanaged.passUnretained(event)
        }

        if keyCode == Int64(keyMap.S7) {
            return handleS7(type: type, event: event)
        }

        guard modeEnabled, let slot = keyMap.slotsByKeyCode[keyCode] else {
            return Unmanaged.passUnretained(event)
        }
        if type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            activate(slot: slot)
        }
        return nil
    }

    private func handleS7(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .keyDown {
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return nil }
            guard !s7IsDown else { return nil }
            s7IsDown = true
            s7LongPressTriggered = false
            s7Flags = event.flags
            let workItem = DispatchWorkItem { [weak self] in self?.toggleModeFromLongPress() }
            holdWorkItem = workItem
            DispatchQueue.main.asyncAfter(
                deadline: .now() + .milliseconds(holdMilliseconds),
                execute: workItem
            )
            return nil
        }

        guard s7IsDown else { return nil }
        s7IsDown = false
        holdWorkItem?.cancel()
        holdWorkItem = nil
        if !s7LongPressTriggered {
            if modeEnabled {
                activate(slot: "S7")
            } else {
                postKeyPress(keyCode: CGKeyCode(keyMap.S7), flags: s7Flags)
            }
        }
        s7LongPressTriggered = false
        return nil
    }

    private func toggleModeFromLongPress() {
        guard s7IsDown else { return }
        s7LongPressTriggered = true
        setMode(enabled: !modeEnabled)
    }

    private func acceptFirmwareEvent(_ event: FirmwareClipboardEvent) {
        if lastFirmwareSequence == event.sequence {
            emit(["state": "firmware_event_ignored", "reason": "duplicate_sequence"])
            return
        }
        lastFirmwareSequence = event.sequence
        switch event.type {
        case 0x01:
            guard event.value <= 1 else {
                emit(["state": "firmware_event_ignored", "reason": "invalid_mode_value"])
                return
            }
            setMode(enabled: event.value == 1, sequence: event.sequence)
        case 0x02:
            let slot = "S\(event.value)"
            guard slotNames.contains(slot), modeEnabled else {
                emit(["state": "firmware_event_ignored", "reason": "inactive_or_invalid_slot"])
                return
            }
            activate(slot: slot)
        default:
            emit(["state": "firmware_event_ignored", "reason": "unknown_event_type"])
        }
    }

    private func setMode(
        enabled: Bool,
        sequence: UInt32? = nil,
        showExitReminder: Bool = true
    ) {
        let wasEnabled = modeEnabled
        modeEnabled = enabled
        if enabled {
            overlay.show()
        } else {
            store.clear()
            busySlots.removeAll()
            overlay.clear()
            if wasEnabled && showExitReminder {
                overlay.showExitReminderThenHide()
            } else {
                overlay.hide()
            }
        }
        var status: [String: Any] = ["state": "mode_changed", "enabled": enabled]
        if let sequence { status["sequence"] = sequence }
        emit(status)
    }

    private func handleDeviceDisconnect() {
        lastFirmwareSequence = nil
        guard modeEnabled else { return }
        setMode(enabled: false, showExitReminder: false)
        emit(["state": "mode_cancelled", "reason": "device_disconnected"])
    }

    private func activate(slot: String) {
        guard AXIsProcessTrusted() else {
            overlay.render(slot: slot, status: "需要开启辅助功能权限")
            emit(["state": "slot_ignored", "slot": slot, "reason": "permission_required"])
            return
        }
        guard !clipboardOperationInProgress, !busySlots.contains(slot) else {
            emit(["state": "slot_ignored", "slot": slot, "reason": "clipboard_busy"])
            return
        }
        if store.contains(slot) {
            paste(slot: slot)
        } else {
            copy(slot: slot)
        }
    }

    private func copy(slot: String) {
        clipboardOperationInProgress = true
        busySlots.insert(slot)
        overlay.render(slot: slot, status: "正在复制…")
        let pasteboard = NSPasteboard.general
        let original = PasteboardSnapshot.capture(pasteboard)
        let initialChangeCount = pasteboard.changeCount
        postCommandKey("c")
        pollForCopy(
            slot: slot,
            original: original,
            initialChangeCount: initialChangeCount,
            deadline: Date().addingTimeInterval(1.2)
        )
    }

    private func pollForCopy(
        slot: String,
        original: PasteboardSnapshot,
        initialChangeCount: Int,
        deadline: Date
    ) {
        let pasteboard = NSPasteboard.general
        if pasteboard.changeCount != initialChangeCount {
            let captured = PasteboardSnapshot.capture(pasteboard)
            original.write(to: pasteboard)
            clipboardOperationInProgress = false
            busySlots.remove(slot)
            if captured.isEmpty {
                overlay.render(slot: slot, snapshot: nil)
                emit(["state": "copy_failed", "slot": slot, "reason": "empty_payload"])
            } else {
                store.put(captured, in: slot)
                overlay.render(slot: slot, snapshot: captured)
                emit(["state": "slot_stored", "slot": slot, "kind": ClipboardPreview.from(captured).kind.rawValue])
            }
            return
        }
        if Date() >= deadline {
            original.write(to: pasteboard)
            clipboardOperationInProgress = false
            busySlots.remove(slot)
            overlay.render(slot: slot, snapshot: nil)
            emit(["state": "copy_failed", "slot": slot, "reason": "pasteboard_unchanged"])
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) { [weak self] in
            self?.pollForCopy(
                slot: slot,
                original: original,
                initialChangeCount: initialChangeCount,
                deadline: deadline
            )
        }
    }

    private func paste(slot: String) {
        guard let payload = store.take(slot) else { return }
        clipboardOperationInProgress = true
        busySlots.insert(slot)
        let pasteboard = NSPasteboard.general
        let original = PasteboardSnapshot.capture(pasteboard)
        guard payload.write(to: pasteboard) else {
            store.put(payload, in: slot)
            clipboardOperationInProgress = false
            busySlots.remove(slot)
            overlay.render(slot: slot, snapshot: payload)
            emit(["state": "paste_failed", "slot": slot, "reason": "pasteboard_write_failed"])
            return
        }

        overlay.render(slot: slot, status: "正在粘贴…")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35)) {
            postCommandKey("v")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            self?.overlay.render(slot: slot, snapshot: nil)
            emit(["state": "slot_pasted_and_cleared", "slot": slot])
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(550)) { [weak self] in
            original.write(to: pasteboard)
            self?.clipboardOperationInProgress = false
            self?.busySlots.remove(slot)
        }
    }
}

private func postCommandKey(_ character: Character) {
    let keyCodes: [Character: CGKeyCode] = ["c": 8, "v": 9]
    guard let keyCode = keyCodes[character] else { return }
    postKeyPress(keyCode: keyCode, flags: .maskCommand)
}

private func postKeyPress(keyCode: CGKeyCode, flags: CGEventFlags) {
    let source = CGEventSource(stateID: .hidSystemState)
    for isDown in [true, false] {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: isDown) else { continue }
        event.flags = flags
        event.setIntegerValueField(.eventSourceUserData, value: syntheticEventTag)
        event.post(tap: .cghidEventTap)
    }
}

private func emit(_ value: [String: Any]) {
    guard JSONSerialization.isValidJSONObject(value),
          let data = try? JSONSerialization.data(withJSONObject: value, options: []) else { return }
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

private func option(_ name: String) -> String? {
    let args = CommandLine.arguments
    guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
    return args[index + 1]
}

private func loadKeyMap(path: String?) throws -> KeyMap {
    guard let path else {
        throw NSError(
            domain: "EasyInputClipboard",
            code: 2,
            userInfo: [NSLocalizedDescriptionKey: "--key-map <path> is required; discover hardware key codes first"]
        )
    }
    let keyMap = try JSONDecoder().decode(KeyMap.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    guard keyMap.allKeyCodes.allSatisfy({ (0...127).contains($0) }) else {
        throw NSError(
            domain: "EasyInputClipboard",
            code: 6,
            userInfo: [NSLocalizedDescriptionKey: "every key code must be between 0 and 127"]
        )
    }
    guard Set(keyMap.allKeyCodes).count == keyMap.allKeyCodes.count else {
        throw NSError(
            domain: "EasyInputClipboard",
            code: 7,
            userInfo: [NSLocalizedDescriptionKey: "S1 through S8 must use distinct key codes"]
        )
    }
    return keyMap
}

private func requestAccessibilityPermission() -> Bool {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
}

private func runSelfTest() {
    let store = ClipboardSlotStore()
    let payload = PasteboardSnapshot(items: [[.string: Data("hello".utf8)]])
    precondition(!store.contains("S1"))
    store.put(payload, in: "S1")
    precondition(store.contains("S1"))
    precondition(store.take("S1")?.isEmpty == false)
    precondition(!store.contains("S1"))

    var report = [UInt8](repeating: 0, count: 63)
    report[0] = 0x06
    report[1] = 0
    report[2] = 1
    report[3] = 6
    report[4] = 0x02
    report[5] = 8
    report[6] = 0x12
    report[7] = 0x34
    report[8] = 0x56
    report[9] = 0x78
    let firmwareEvent = parseFirmwareClipboardReport(
        reportID: 0x11,
        bytes: report
    )
    precondition(firmwareEvent?.type == 0x02)
    precondition(firmwareEvent?.value == 8)
    precondition(firmwareEvent?.sequence == 0x78563412)
    precondition(parseFirmwareClipboardReport(reportID: 0x10, bytes: report) == nil)

    let macOSReport = [UInt8(0x11)] + report
    let macOSEvent = parseFirmwareClipboardReport(
        reportID: 0x11,
        bytes: macOSReport
    )
    precondition(macOSEvent?.type == 0x02)
    precondition(macOSEvent?.value == 8)
    precondition(macOSEvent?.sequence == 0x78563412)

    emit([
        "state": "self_test_passed",
        "slotCount": slotNames.count,
        "holdMilliseconds": 3_000,
        "protocolReportId": 0x11,
        "protocolCommandKind": 0x06,
    ])
}

private func runDemo() {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let overlay = ClipboardOverlayController()
    let text = PasteboardSnapshot(items: [[.string: Data("这是第一条待批量粘贴的内容摘要".utf8)]])
    overlay.render(slot: "S8", snapshot: text)
    overlay.render(slot: "S7", status: "图片 · 再次按键粘贴")
    overlay.render(slot: "S6", status: "产品需求说明.pdf")
    overlay.show()
    emit(["state": "demo_ready"])
    app.run()
}

let operation = CommandLine.arguments.dropFirst().first ?? "--run-hid"
let hidMode = operation == "--run-hid" || operation == "--diagnose-hid"
let rawHIDDiagnostics = operation == "--diagnose-hid"

if operation == "--self-test" {
    runSelfTest()
    exit(0)
}

if operation == "--demo" {
    runDemo()
    exit(0)
}

let trusted = operation == "--request-permission" ? requestAccessibilityPermission() : AXIsProcessTrusted()
if operation == "--check" || operation == "--request-permission" {
    emit(["state": trusted ? "ready" : "permission_required", "trusted": trusted])
    exit(0)
}

if hidMode && !trusted {
    _ = requestAccessibilityPermission()
    emit(["state": "permission_required", "trusted": false, "controllerContinues": true])
}

if hidMode && !CGPreflightListenEventAccess() {
    let granted = CGRequestListenEventAccess()
    emit([
        "state": "input_monitoring_permission_required",
        "granted": granted,
        "controllerContinues": true,
    ])
}

guard trusted || hidMode else {
    emit(["state": "permission_required", "trusted": false])
    exit(3)
}

do {
    let holdMilliseconds = Int(option("--hold-ms") ?? "3000") ?? 3_000
    guard holdMilliseconds >= 500 && holdMilliseconds <= 10_000 else {
        throw NSError(
            domain: "EasyInputClipboard",
            code: 4,
            userInfo: [NSLocalizedDescriptionKey: "--hold-ms must be between 500 and 10000"]
        )
    }
    let discoverOnly = operation == "--discover-keys"
    let keyMap = discoverOnly
        ? KeyMap.discoveryPlaceholder
        : hidMode
            ? KeyMap.discoveryPlaceholder
            : try loadKeyMap(path: option("--key-map"))
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controller = ClipboardController(keyMap: keyMap, holdMilliseconds: holdMilliseconds)
    guard operation == "--run" || discoverOnly || hidMode else {
        throw NSError(
            domain: "EasyInputClipboard",
            code: 5,
            userInfo: [NSLocalizedDescriptionKey: "unknown operation: \(operation)"]
        )
    }
    if hidMode {
        if controller.startHID(rawDiagnostics: rawHIDDiagnostics) {
            emit([
                "state": "hid_controller_ready",
                "holdMilliseconds": holdMilliseconds,
                "slotCount": slotNames.count,
                "rawDiagnostics": rawHIDDiagnostics,
            ])
        } else {
            emit(["state": "hid_controller_waiting_for_permission"])
            Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { timer in
                guard CGPreflightListenEventAccess() else { return }
                if controller.startHID(rawDiagnostics: rawHIDDiagnostics) {
                    emit([
                        "state": "hid_controller_ready",
                        "holdMilliseconds": holdMilliseconds,
                        "slotCount": slotNames.count,
                        "rawDiagnostics": rawHIDDiagnostics,
                    ])
                    timer.invalidate()
                }
            }
        }
        app.run()
    }

    guard controller.start(discoverOnly: discoverOnly) else {
        emit(["state": "event_tap_failed"])
        exit(4)
    }
    emit([
        "state": discoverOnly
            ? "discovering_keys"
            : "controller_ready",
        "holdMilliseconds": holdMilliseconds,
        "slotCount": slotNames.count,
    ])
    app.run()
} catch {
    emit(["state": "failed", "message": error.localizedDescription])
    exit(2)
}
