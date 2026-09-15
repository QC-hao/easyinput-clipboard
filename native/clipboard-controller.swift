import AppKit
import ApplicationServices
import Foundation
import IOKit.hid
import QuartzCore
import Security

private let slotNames = ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8"]
private let hardwareLayout = [
    ["S8", "S7", "S6", "S5"],
    ["S4", "S3", "S2", "S1"],
]

private let sceneAccentPalette: [NSColor] = [
    .systemGreen,
    .systemOrange,
    .systemBlue,
    .systemPurple,
    .systemTeal,
    .systemPink,
    .systemYellow,
    .systemIndigo,
]

private func sceneAccentColor(for index: Int) -> NSColor {
    sceneAccentPalette[max(0, index) % sceneAccentPalette.count]
}
private let syntheticEventTag: Int64 = 0x4549434C
private let transientSceneID = "transient-default"
private let maximumDirectSceneCount = 8
private let maximumFixedSceneCount = maximumDirectSceneCount - 1
private let sceneSelectionAutoConfirmMilliseconds = 5_000
private let sceneRotationQuietMilliseconds = 250
private let hardwareExitConfirmationMilliseconds = 1_500
private let clipboardControlFeatureReportID: CFIndex = 0x10
private let clipboardControlPayloadLength = 63

private func consumeSceneRotationStep(
    delta: Int,
    burstDirection: inout Int
) -> Int? {
    guard delta != 0 else { return nil }
    let direction = delta > 0 ? 1 : -1
    guard burstDirection != direction else { return nil }
    burstDirection = direction
    return direction
}

private func makeClipboardModeExitReport(requestID: UInt32) -> [UInt8] {
    var report = [UInt8](repeating: 0, count: clipboardControlPayloadLength)
    report[0] = 0x45 // E
    report[1] = 0x49 // I
    report[2] = 0x43 // C
    report[3] = 0x01 // Clipboard host-control protocol v1
    report[4] = 0x01 // Exit clipboard mode
    report[5] = UInt8(requestID & 0xFF)
    report[6] = UInt8((requestID >> 8) & 0xFF)
    report[7] = UInt8((requestID >> 16) & 0xFF)
    report[8] = UInt8((requestID >> 24) & 0xFF)
    return report
}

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

    static func text(_ value: String) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [[.string: Data(value.utf8)]])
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

private struct FixedClipboardScene: Codable, Equatable {
    let id: String
    var name: String
    var slots: [String: String]

    init(id: String = UUID().uuidString, name: String, slots: [String: String] = [:]) {
        self.id = id
        self.name = name
        self.slots = slots
    }

    func text(for slot: String) -> String? {
        guard let value = slots[slot], !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    static func normalizedName(_ raw: String) -> String {
        let compact = raw.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(compact.prefix(24))
    }

    static func normalizedContent(_ raw: String) -> String {
        String(raw.prefix(2_000))
    }
}

private struct SystemSceneTemplate {
    let name: String
    let slots: [String: String]
}

private let systemSceneTemplates = [
    SystemSceneTemplate(
        name: "常用短语",
        slots: [
            "S1": "收到，我马上处理。",
            "S2": "谢谢！",
            "S3": "我已阅读，稍后回复你。",
            "S4": "方便补充更多信息吗？",
            "S5": "我们可以约个时间继续聊。",
            "S6": "这个方案我同意。",
            "S7": "我需要再确认一下。",
            "S8": "辛苦了！",
        ]
    ),
    SystemSceneTemplate(
        name: "填写信息",
        slots: [
            "S1": "姓名：",
            "S2": "电话：",
            "S3": "邮箱：",
            "S4": "地址：",
            "S5": "公司：",
            "S6": "职位：",
            "S7": "日期：",
            "S8": "备注：",
        ]
    ),
    SystemSceneTemplate(
        name: "会议协作",
        slots: [
            "S1": "我已记录这个事项。",
            "S2": "这个问题需要进一步确认。",
            "S3": "我建议先做一个小范围验证。",
            "S4": "我会在今天内同步进展。",
            "S5": "请把相关资料发给我。",
            "S6": "这个结论我认可。",
            "S7": "我们先把下一步拆小。",
            "S8": "会议纪要我来整理。",
        ]
    ),
]

private enum FixedSceneVaultError: LocalizedError {
    case keychain(OSStatus)
    case malformedData

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            return "无法保存固定场景到钥匙串（错误码 \(status)）"
        case .malformedData:
            return "固定场景数据无法读取，已保留默认临时剪贴板"
        }
    }
}

private final class FixedSceneVault {
    private let service = "com.easyinput.clipboard"
    private let account = "fixed-scenes-v1"

    func load() throws -> [FixedClipboardScene] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let data = result as? Data else {
            throw FixedSceneVaultError.keychain(status)
        }
        guard let scenes = try? JSONDecoder().decode([FixedClipboardScene].self, from: data) else {
            throw FixedSceneVaultError.malformedData
        }
        return Array(scenes.prefix(maximumFixedSceneCount))
    }

    func save(_ scenes: [FixedClipboardScene]) throws {
        let data = try JSONEncoder().encode(scenes)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw FixedSceneVaultError.keychain(updateStatus)
        }
        var create = query
        create[kSecValueData as String] = data
        create[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let createStatus = SecItemAdd(create as CFDictionary, nil)
        guard createStatus == errSecSuccess else {
            throw FixedSceneVaultError.keychain(createStatus)
        }
    }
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

    static func fixed(slot: String, value: String?) -> ClipboardPreview {
        guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return ClipboardPreview(
                kind: .empty,
                title: "未设置",
                detail: "在场景管理中编辑 \(slot)",
                image: NSImage(systemSymbolName: "square.dashed", accessibilityDescription: nil)
            )
        }
        let preview = from(.text(value))
        return ClipboardPreview(
            kind: preview.kind,
            title: preview.title,
            detail: "固定内容 · 可重复粘贴",
            image: preview.image
        )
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

private final class SceneManagerController: NSWindowController {
    private var scenes: [FixedClipboardScene]
    private let onSave: ([FixedClipboardScene]) throws -> Void
    private let scenePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let templatePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let nameField = NSTextField(string: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private var slotFields: [String: NSTextField] = [:]
    private var editingID: String?

    init(
        scenes: [FixedClipboardScene],
        onSave: @escaping ([FixedClipboardScene]) throws -> Void
    ) {
        self.scenes = scenes
        self.onSave = onSave
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "管理固定场景"
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        buildWindow()
        reloadPicker(selecting: scenes.first?.id)
    }

    required init?(coder: NSCoder) { nil }

    private func buildWindow() {
        guard let content = window?.contentView else { return }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        let introduction = NSTextField(wrappingLabelWithString: "固定场景最多 7 个。每个槽位保存文本或网址，使用时会反复粘贴；默认临时剪贴板不在这里保存。")
        introduction.font = .systemFont(ofSize: 12)
        introduction.textColor = .secondaryLabelColor
        introduction.maximumNumberOfLines = 2
        stack.addArrangedSubview(introduction)
        introduction.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        scenePicker.target = self
        scenePicker.action = #selector(selectScene)
        let newBlank = NSButton(title: "新建空白场景", target: self, action: #selector(addBlankScene))
        let delete = NSButton(title: "删除当前场景", target: self, action: #selector(deleteScene))
        let pickerRow = NSStackView(views: [scenePicker, newBlank, delete])
        pickerRow.orientation = .horizontal
        pickerRow.spacing = 8
        pickerRow.alignment = .centerY
        stack.addArrangedSubview(pickerRow)
        scenePicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true

        let nameLabel = NSTextField(labelWithString: "场景名称")
        nameLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        nameField.placeholderString = "例如：常用回复"
        let nameRow = NSStackView(views: [nameLabel, nameField])
        nameRow.orientation = .horizontal
        nameRow.spacing = 12
        nameRow.alignment = .centerY
        stack.addArrangedSubview(nameRow)
        nameField.widthAnchor.constraint(equalToConstant: 360).isActive = true

        let slotsTitle = NSTextField(labelWithString: "八个固定内容")
        slotsTitle.font = .systemFont(ofSize: 12, weight: .semibold)
        stack.addArrangedSubview(slotsTitle)
        for slot in slotNames {
            let label = NSTextField(labelWithString: slot)
            label.font = .monospacedSystemFont(ofSize: 12, weight: .bold)
            label.alignment = .right
            let field = NSTextField(string: "")
            field.placeholderString = "留空则该槽位不设置"
            slotFields[slot] = field
            let row = NSStackView(views: [label, field])
            row.orientation = .horizontal
            row.spacing = 12
            row.alignment = .centerY
            stack.addArrangedSubview(row)
            label.widthAnchor.constraint(equalToConstant: 28).isActive = true
            field.widthAnchor.constraint(equalToConstant: 450).isActive = true
        }

        templatePicker.addItem(withTitle: "导入系统模板…")
        for template in systemSceneTemplates { templatePicker.addItem(withTitle: template.name) }
        templatePicker.target = self
        templatePicker.action = #selector(importTemplate)
        let save = NSButton(title: "保存固定场景", target: self, action: #selector(saveScenes))
        save.keyEquivalent = "s"
        let bottomRow = NSStackView(views: [templatePicker, save])
        bottomRow.orientation = .horizontal
        bottomRow.spacing = 12
        bottomRow.alignment = .centerY
        stack.addArrangedSubview(bottomRow)

        statusLabel.font = .systemFont(ofSize: 12)
        statusLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(statusLabel)
        statusLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -20),
        ])
    }

    private func currentIndex() -> Int? {
        guard let editingID else { return nil }
        return scenes.firstIndex(where: { $0.id == editingID })
    }

    private func commitForm() {
        guard let index = currentIndex() else { return }
        scenes[index].name = FixedClipboardScene.normalizedName(nameField.stringValue)
        for slot in slotNames {
            scenes[index].slots[slot] = FixedClipboardScene.normalizedContent(slotFields[slot]?.stringValue ?? "")
        }
    }

    private func loadForm(for id: String?) {
        editingID = id
        guard let id, let scene = scenes.first(where: { $0.id == id }) else {
            nameField.stringValue = ""
            for slot in slotNames { slotFields[slot]?.stringValue = "" }
            return
        }
        nameField.stringValue = scene.name
        for slot in slotNames { slotFields[slot]?.stringValue = scene.slots[slot] ?? "" }
    }

    private func reloadPicker(selecting id: String?) {
        scenePicker.removeAllItems()
        for scene in scenes {
            scenePicker.addItem(withTitle: scene.name.isEmpty ? "未命名场景" : scene.name)
            scenePicker.lastItem?.representedObject = scene.id
        }
        let selectedIndex = scenes.firstIndex(where: { $0.id == id }) ?? (scenes.isEmpty ? nil : 0)
        if let selectedIndex {
            scenePicker.selectItem(at: selectedIndex)
            loadForm(for: scenes[selectedIndex].id)
        } else {
            loadForm(for: nil)
        }
    }

    private func validate(_ candidates: [FixedClipboardScene]) throws -> [FixedClipboardScene] {
        guard candidates.count <= maximumFixedSceneCount else {
            throw NSError(domain: "EasyInputClipboard", code: 31, userInfo: [NSLocalizedDescriptionKey: "固定场景最多只能保存 \(maximumFixedSceneCount) 个"])
        }
        var names = Set<String>()
        return try candidates.map { scene in
            let name = FixedClipboardScene.normalizedName(scene.name)
            guard !name.isEmpty else {
                throw NSError(domain: "EasyInputClipboard", code: 32, userInfo: [NSLocalizedDescriptionKey: "每个固定场景都需要一个名称"])
            }
            let nameKey = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard names.insert(nameKey).inserted else {
                throw NSError(domain: "EasyInputClipboard", code: 33, userInfo: [NSLocalizedDescriptionKey: "固定场景名称不能重复"])
            }
            var normalizedSlots: [String: String] = [:]
            for slot in slotNames {
                normalizedSlots[slot] = FixedClipboardScene.normalizedContent(scene.slots[slot] ?? "")
            }
            return FixedClipboardScene(id: scene.id, name: name, slots: normalizedSlots)
        }
    }

    private func showSceneManagerError(_ error: Error) {
        let alert = NSAlert(error: error)
        if let window { alert.beginSheetModal(for: window) }
    }

    @objc private func selectScene() {
        commitForm()
        loadForm(for: scenePicker.selectedItem?.representedObject as? String)
    }

    @objc private func addBlankScene() {
        commitForm()
        guard scenes.count < maximumFixedSceneCount else {
            showSceneManagerError(NSError(domain: "EasyInputClipboard", code: 34, userInfo: [NSLocalizedDescriptionKey: "旋钮最多直接选择 \(maximumFixedSceneCount) 个固定场景"])); return
        }
        let scene = FixedClipboardScene(name: "新场景")
        scenes.append(scene)
        reloadPicker(selecting: scene.id)
        statusLabel.stringValue = "已新建场景，填写内容后点击保存。"
    }

    @objc private func importTemplate() {
        let index = templatePicker.indexOfSelectedItem
        defer { templatePicker.selectItem(at: 0) }
        guard index > 0 else { return }
        commitForm()
        guard scenes.count < maximumFixedSceneCount else {
            showSceneManagerError(NSError(domain: "EasyInputClipboard", code: 35, userInfo: [NSLocalizedDescriptionKey: "请先删除一个固定场景，再导入模板"])); return
        }
        let template = systemSceneTemplates[index - 1]
        let scene = FixedClipboardScene(name: template.name, slots: template.slots)
        scenes.append(scene)
        reloadPicker(selecting: scene.id)
        statusLabel.stringValue = "已导入模板；你可以修改名称和内容后保存。"
    }

    @objc private func deleteScene() {
        commitForm()
        guard let index = currentIndex() else { return }
        scenes.remove(at: index)
        reloadPicker(selecting: scenes.indices.contains(index) ? scenes[index].id : scenes.last?.id)
        statusLabel.stringValue = "当前场景已从编辑列表移除，点击保存后才会写入钥匙串。"
    }

    @objc private func saveScenes() {
        commitForm()
        do {
            scenes = try validate(scenes)
            try onSave(scenes)
            reloadPicker(selecting: editingID)
            statusLabel.stringValue = "已保存到当前 macOS 用户的钥匙串。"
        } catch {
            showSceneManagerError(error)
        }
    }
}

private final class ModeDialView: NSView {
    private let titleLabel = NSTextField(labelWithString: "剪贴板场景")
    private let stateLabel = NSTextField(labelWithString: "默认临时")
    private let hintLabel = NSTextField(labelWithString: "按旋钮切换场景")
    private var accentColor = NSColor.systemGreen

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        titleLabel.alignment = .center
        stateLabel.font = .systemFont(ofSize: 18, weight: .bold)
        stateLabel.textColor = .systemGreen
        stateLabel.alignment = .center
        stateLabel.lineBreakMode = .byTruncatingTail
        hintLabel.font = .systemFont(ofSize: 10)
        hintLabel.textColor = .secondaryLabelColor
        hintLabel.alignment = .center
        hintLabel.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [titleLabel, stateLabel, hintLabel])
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

    func renderScene(name: String, isSelecting: Bool, accentColor: NSColor) {
        self.accentColor = accentColor
        titleLabel.stringValue = isSelecting ? "选择剪贴板场景" : "剪贴板场景"
        stateLabel.stringValue = name
        stateLabel.textColor = accentColor
        hintLabel.stringValue = isSelecting
            ? "转动旋钮预览 · 再按确认"
            : "按旋钮切换 · S7 长按退出"
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let diameter = min(bounds.width, bounds.height) - 8
        let circleRect = NSRect(
            x: bounds.midX - diameter / 2,
            y: bounds.midY - diameter / 2,
            width: diameter,
            height: diameter
        )
        let glow = NSShadow()
        glow.shadowColor = accentColor.withAlphaComponent(0.26)
        glow.shadowBlurRadius = 22
        glow.shadowOffset = .zero
        NSGraphicsContext.saveGraphicsState()
        glow.set()
        accentColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(ovalIn: circleRect).fill()
        NSGraphicsContext.restoreGraphicsState()
        accentColor.withAlphaComponent(0.58).setStroke()
        let outer = NSBezierPath(ovalIn: circleRect)
        outer.lineWidth = 1.5
        outer.stroke()
        let inner = NSBezierPath(ovalIn: circleRect.insetBy(dx: 7, dy: 7))
        inner.lineWidth = 1
        accentColor.withAlphaComponent(0.22).setStroke()
        inner.stroke()
    }
}

private final class SceneAmbientGlowView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 86
        layer?.shadowOffset = .zero
        layer?.shadowRadius = 52
        layer?.shadowOpacity = 0.42
    }

    required init?(coder: NSCoder) { nil }

    func render(color: NSColor, animated: Bool) {
        guard let layer else { return }
        let backgroundColor = color.withAlphaComponent(0.13).cgColor
        let shadowColor = color.withAlphaComponent(0.74).cgColor
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if shouldAnimate {
            let background = CABasicAnimation(keyPath: "backgroundColor")
            background.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor
            background.toValue = backgroundColor
            background.duration = 0.45
            background.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(background, forKey: "scene-light-background")

            let shadow = CABasicAnimation(keyPath: "shadowColor")
            shadow.fromValue = layer.presentation()?.shadowColor ?? layer.shadowColor
            shadow.toValue = shadowColor
            shadow.duration = 0.45
            shadow.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(shadow, forKey: "scene-light-shadow")
        }

        layer.backgroundColor = backgroundColor
        layer.shadowColor = shadowColor
    }
}

private final class KnobBackdropView: NSView {
    private let image: NSImage?

    init(image: NSImage?) {
        self.image = image
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor(calibratedWhite: 0.025, alpha: 0.98).setFill()
        bounds.fill()

        if let image {
            let sourceAspect = image.size.width / image.size.height
            let targetAspect = bounds.width / bounds.height
            let source: NSRect
            if sourceAspect > targetAspect {
                let width = image.size.height * targetAspect
                source = NSRect(
                    x: (image.size.width - width) / 2,
                    y: 0,
                    width: width,
                    height: image.size.height
                )
            } else {
                let height = image.size.width / targetAspect
                source = NSRect(
                    x: 0,
                    y: (image.size.height - height) / 2,
                    width: image.size.width,
                    height: height
                )
            }
            image.draw(
                in: bounds,
                from: source,
                operation: .sourceOver,
                fraction: 0.88,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high]
            )
        }

        let shade = NSGradient(colorsAndLocations:
            (NSColor(calibratedWhite: 0.02, alpha: 0.04), 0.0),
            (NSColor(calibratedWhite: 0.02, alpha: 0.10), 0.36),
            (NSColor(calibratedWhite: 0.02, alpha: 0.30), 1.0)
        )
        shade?.draw(in: bounds, angle: 0)
    }
}

private final class SceneCarouselCardView: NSView {
    private let visualHeight: CGFloat
    private let iconView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private let positionLabel = NSTextField(labelWithString: "")
    private var emphasized = false
    private var accentColor = NSColor.systemOrange

    init(width: CGFloat, height: CGFloat) {
        visualHeight = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.alignment = .center
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        positionLabel.alignment = .center
        positionLabel.translatesAutoresizingMaskIntoConstraints = false

        let labels = NSStackView(views: [iconView, nameLabel, positionLabel])
        labels.orientation = .vertical
        labels.alignment = .centerX
        labels.spacing = 7
        labels.translatesAutoresizingMaskIntoConstraints = false
        addSubview(labels)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: width),
            heightAnchor.constraint(equalToConstant: height),
            labels.centerXAnchor.constraint(equalTo: centerXAnchor),
            labels.centerYAnchor.constraint(equalTo: centerYAnchor),
            labels.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 12),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            iconView.widthAnchor.constraint(equalToConstant: height > 200 ? 52 : (height > 160 ? 40 : 30)),
            iconView.heightAnchor.constraint(equalTo: iconView.widthAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func render(
        name: String?,
        position: String? = nil,
        emphasized: Bool,
        accentColor: NSColor = .systemOrange
    ) {
        self.emphasized = emphasized
        self.accentColor = accentColor
        nameLabel.stringValue = name ?? ""
        positionLabel.stringValue = position ?? ""
        isHidden = name == nil
        alphaValue = emphasized ? 1 : (visualHeight > 160 ? 0.62 : 0.30)
        iconView.image = NSImage(
            systemSymbolName: emphasized ? "doc.on.clipboard.fill" : "doc.text",
            accessibilityDescription: nil
        )
        iconView.contentTintColor = emphasized ? .white : .secondaryLabelColor
        let sideFontSize: CGFloat = visualHeight > 160 ? 17 : 14
        nameLabel.font = .systemFont(ofSize: emphasized ? 23 : sideFontSize, weight: emphasized ? .bold : .semibold)
        nameLabel.textColor = emphasized ? .white : .secondaryLabelColor
        positionLabel.font = .monospacedDigitSystemFont(ofSize: emphasized ? 14 : 11, weight: .medium)
        positionLabel.textColor = .secondaryLabelColor
        setAccessibilityLabel(name ?? "")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let rect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let cornerRadius = min(34, bounds.height * 0.14)
        let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        let fill = emphasized
            ? accentColor.withAlphaComponent(0.22)
            : NSColor(calibratedWhite: 0.16, alpha: 0.68)
        let border = emphasized
            ? accentColor.withAlphaComponent(0.94)
            : NSColor.white.withAlphaComponent(0.13)

        if emphasized {
            let glow = NSShadow()
            glow.shadowColor = accentColor.withAlphaComponent(0.42)
            glow.shadowBlurRadius = 24
            glow.shadowOffset = .zero
            NSGraphicsContext.saveGraphicsState()
            glow.set()
            fill.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
        } else {
            fill.setFill()
            path.fill()
        }

        border.setStroke()
        path.lineWidth = emphasized ? 1.6 : 1
        path.stroke()
    }
}

private final class ScenePageIndicatorView: NSView {
    private var activeIndex = 0
    private var availableCount = 1
    private var accentColor = NSColor.systemOrange

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { nil }

    func render(activeIndex: Int, availableCount: Int, accentColor: NSColor) {
        self.activeIndex = max(0, min(activeIndex, maximumDirectSceneCount - 1))
        self.availableCount = max(1, min(availableCount, maximumDirectSceneCount))
        self.accentColor = accentColor
        setAccessibilityLabel("场景 \(self.activeIndex + 1)，共 \(maximumDirectSceneCount) 个位置")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let dot: CGFloat = 8
        let gap: CGFloat = 10
        let totalWidth = CGFloat(maximumDirectSceneCount) * dot + CGFloat(maximumDirectSceneCount - 1) * gap
        let startX = bounds.midX - totalWidth / 2
        for index in 0..<maximumDirectSceneCount {
            let rect = NSRect(
                x: startX + CGFloat(index) * (dot + gap),
                y: bounds.midY - dot / 2,
                width: dot,
                height: dot
            )
            let color: NSColor
            if index == activeIndex {
                color = accentColor
            } else if index < availableCount {
                color = NSColor.white.withAlphaComponent(0.46)
            } else {
                color = NSColor.white.withAlphaComponent(0.14)
            }
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
        }
    }
}

private final class SceneCarouselLaneView: NSView {
    private let farLeftCard = SceneCarouselCardView(width: 94, height: 112)
    private let leftCard = SceneCarouselCardView(width: 130, height: 124)
    private let selectedCard = SceneCarouselCardView(width: 164, height: 152)
    private let rightCard = SceneCarouselCardView(width: 130, height: 124)
    private let farRightCard = SceneCarouselCardView(width: 94, height: 112)
    private let carousel = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true

        for card in [farLeftCard, leftCard, selectedCard, rightCard, farRightCard] {
            carousel.addArrangedSubview(card)
        }
        carousel.orientation = .horizontal
        carousel.alignment = .centerY
        carousel.spacing = 10
        carousel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(carousel)

        NSLayoutConstraint.activate([
            carousel.leadingAnchor.constraint(equalTo: leadingAnchor),
            carousel.trailingAnchor.constraint(equalTo: trailingAnchor),
            carousel.topAnchor.constraint(equalTo: topAnchor),
            carousel.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func render(names: [String], selectedIndex: Int, accentColor: NSColor) {
        guard !names.isEmpty else { return }
        let index = max(0, min(selectedIndex, names.count - 1))
        let previousIndex = (index - 1 + names.count) % names.count
        let nextIndex = (index + 1) % names.count
        let sceneName: (Int) -> String? = { offset in
            guard names.count > abs(offset) else { return nil }
            return names[(index + offset + names.count * 2) % names.count]
        }

        farLeftCard.render(name: sceneName(-2), emphasized: false)
        leftCard.render(name: names.count > 1 ? names[previousIndex] : nil, emphasized: false)
        selectedCard.render(
            name: names[index],
            position: "\(index + 1) / \(maximumDirectSceneCount)",
            emphasized: true,
            accentColor: accentColor
        )
        rightCard.render(name: names.count > 1 ? names[nextIndex] : nil, emphasized: false)
        farRightCard.render(name: sceneName(2), emphasized: false)
    }
}

private final class SceneSelectionView: NSView {
    let settingsButton = NSButton()
    let closeButton = NSButton()
    private let carouselViewport = NSView()
    private let primaryCarouselLane = SceneCarouselLaneView()
    private let secondaryCarouselLane = SceneCarouselLaneView()
    private let pageIndicator = ScenePageIndicatorView()
    private let ambientGlow = SceneAmbientGlowView()
    private var showingPrimaryCarouselLane = true
    private var lastRenderedIndex: Int?
    private var transitionInProgress = false
    private var pendingRender: (names: [String], selectedIndex: Int)?
    private var transitionGeneration = 0

    private var activeCarouselLane: SceneCarouselLaneView {
        showingPrimaryCarouselLane ? primaryCarouselLane : secondaryCarouselLane
    }

    private var inactiveCarouselLane: SceneCarouselLaneView {
        showingPrimaryCarouselLane ? secondaryCarouselLane : primaryCarouselLane
    }

    init(knobImage: NSImage?) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        let backdrop = KnobBackdropView(image: knobImage)
        addSubview(backdrop)

        let glassPanel = NSVisualEffectView()
        glassPanel.material = .hudWindow
        glassPanel.blendingMode = .withinWindow
        glassPanel.state = .active
        glassPanel.wantsLayer = true
        glassPanel.layer?.cornerRadius = 22
        glassPanel.layer?.masksToBounds = true
        glassPanel.layer?.borderWidth = 1.2
        glassPanel.layer?.borderColor = NSColor.white.withAlphaComponent(0.20).cgColor
        glassPanel.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassPanel)

        glassPanel.addSubview(ambientGlow)

        let title = NSTextField(labelWithString: "选择剪贴板场景")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        title.textColor = .white
        title.alignment = .center
        title.translatesAutoresizingMaskIntoConstraints = false
        glassPanel.addSubview(title)

        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: "打开设置")
        settingsButton.contentTintColor = NSColor.white.withAlphaComponent(0.76)
        settingsButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .regular)
        settingsButton.toolTip = "设置"
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        glassPanel.addSubview(settingsButton)

        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭剪贴板窗口")
        closeButton.contentTintColor = NSColor.white.withAlphaComponent(0.82)
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
        closeButton.toolTip = "隐藏窗口；可从菜单栏重新打开"
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        glassPanel.addSubview(closeButton)

        carouselViewport.translatesAutoresizingMaskIntoConstraints = false
        carouselViewport.wantsLayer = true
        glassPanel.addSubview(carouselViewport)
        carouselViewport.addSubview(primaryCarouselLane)
        carouselViewport.addSubview(secondaryCarouselLane)
        secondaryCarouselLane.isHidden = true

        pageIndicator.translatesAutoresizingMaskIntoConstraints = false
        glassPanel.addSubview(pageIndicator)

        let primaryHint = NSTextField(labelWithString: "转动旋钮切换 · 按下确认")
        primaryHint.font = .systemFont(ofSize: 14, weight: .semibold)
        primaryHint.textColor = NSColor.white.withAlphaComponent(0.90)
        primaryHint.alignment = .center

        let secondaryHint = NSTextField(labelWithString: "停转 5 秒后自动选择")
        secondaryHint.font = .systemFont(ofSize: 11, weight: .regular)
        secondaryHint.textColor = NSColor.white.withAlphaComponent(0.52)
        secondaryHint.alignment = .center

        let hints = NSStackView(views: [primaryHint, secondaryHint])
        hints.orientation = .vertical
        hints.alignment = .centerX
        hints.spacing = 3
        hints.translatesAutoresizingMaskIntoConstraints = false
        glassPanel.addSubview(hints)

        NSLayoutConstraint.activate([
            backdrop.leadingAnchor.constraint(equalTo: leadingAnchor),
            backdrop.trailingAnchor.constraint(equalTo: trailingAnchor),
            backdrop.topAnchor.constraint(equalTo: topAnchor),
            backdrop.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassPanel.leadingAnchor.constraint(equalTo: centerXAnchor, constant: -164),
            glassPanel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
            glassPanel.topAnchor.constraint(equalTo: topAnchor, constant: 20),
            glassPanel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
            title.topAnchor.constraint(equalTo: glassPanel.topAnchor, constant: 16),
            title.centerXAnchor.constraint(equalTo: glassPanel.centerXAnchor),
            settingsButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
            settingsButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            settingsButton.widthAnchor.constraint(equalToConstant: 30),
            settingsButton.heightAnchor.constraint(equalToConstant: 30),
            closeButton.topAnchor.constraint(equalTo: glassPanel.topAnchor, constant: 14),
            closeButton.trailingAnchor.constraint(equalTo: glassPanel.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 30),
            closeButton.heightAnchor.constraint(equalToConstant: 30),
            carouselViewport.leadingAnchor.constraint(equalTo: glassPanel.leadingAnchor),
            carouselViewport.trailingAnchor.constraint(equalTo: glassPanel.trailingAnchor),
            carouselViewport.centerYAnchor.constraint(equalTo: glassPanel.centerYAnchor, constant: -6),
            carouselViewport.heightAnchor.constraint(equalToConstant: 152),
            primaryCarouselLane.centerXAnchor.constraint(equalTo: carouselViewport.centerXAnchor),
            primaryCarouselLane.centerYAnchor.constraint(equalTo: carouselViewport.centerYAnchor),
            secondaryCarouselLane.centerXAnchor.constraint(equalTo: carouselViewport.centerXAnchor),
            secondaryCarouselLane.centerYAnchor.constraint(equalTo: carouselViewport.centerYAnchor),
            ambientGlow.centerXAnchor.constraint(equalTo: carouselViewport.centerXAnchor),
            ambientGlow.centerYAnchor.constraint(equalTo: carouselViewport.centerYAnchor),
            ambientGlow.widthAnchor.constraint(equalToConstant: 236),
            ambientGlow.heightAnchor.constraint(equalToConstant: 172),
            pageIndicator.topAnchor.constraint(equalTo: carouselViewport.bottomAnchor, constant: 8),
            pageIndicator.centerXAnchor.constraint(equalTo: carouselViewport.centerXAnchor),
            pageIndicator.widthAnchor.constraint(equalToConstant: 140),
            pageIndicator.heightAnchor.constraint(equalToConstant: 10),
            hints.topAnchor.constraint(equalTo: pageIndicator.bottomAnchor, constant: 7),
            hints.centerXAnchor.constraint(equalTo: carouselViewport.centerXAnchor),
            hints.bottomAnchor.constraint(lessThanOrEqualTo: glassPanel.bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func render(names: [String], selectedIndex: Int) {
        guard !names.isEmpty else { return }
        let index = max(0, min(selectedIndex, names.count - 1))
        if transitionInProgress {
            pendingRender = (names, index)
            return
        }

        guard let previousIndex = lastRenderedIndex, previousIndex != index else {
            activeCarouselLane.render(
                names: names,
                selectedIndex: index,
                accentColor: sceneAccentColor(for: index)
            )
            renderSelectionChrome(names: names, index: index, animated: false)
            lastRenderedIndex = index
            return
        }

        beginCarouselTransition(
            names: names,
            from: previousIndex,
            to: index
        )
    }

    private func renderSelectionChrome(names: [String], index: Int, animated: Bool) {
        let accentColor = sceneAccentColor(for: index)
        pageIndicator.render(
            activeIndex: index,
            availableCount: names.count,
            accentColor: accentColor
        )
        ambientGlow.render(color: accentColor, animated: animated)
    }

    private func beginCarouselTransition(names: [String], from previousIndex: Int, to index: Int) {
        guard names.count > 1 else {
            activeCarouselLane.render(
                names: names,
                selectedIndex: index,
                accentColor: sceneAccentColor(for: index)
            )
            renderSelectionChrome(names: names, index: index, animated: false)
            lastRenderedIndex = index
            return
        }

        let outgoing = activeCarouselLane
        let incoming = inactiveCarouselLane
        incoming.render(
            names: names,
            selectedIndex: index,
            accentColor: sceneAccentColor(for: index)
        )
        carouselViewport.addSubview(incoming, positioned: .above, relativeTo: outgoing)
        incoming.isHidden = false
        renderSelectionChrome(names: names, index: index, animated: true)

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            outgoing.isHidden = true
            incoming.isHidden = false
            showingPrimaryCarouselLane = incoming === primaryCarouselLane
            lastRenderedIndex = index
            return
        }

        transitionInProgress = true
        transitionGeneration &+= 1
        let generation = transitionGeneration
        let count = names.count
        let forwardDistance = (index - previousIndex + count) % count
        let backwardDistance = (previousIndex - index + count) % count
        let direction: CGFloat = forwardDistance <= backwardDistance ? 1 : -1
        let travel: CGFloat = 174
        let duration: CFTimeInterval = 0.58
        let timing = CAMediaTimingFunction(controlPoints: 0.22, 0.61, 0.36, 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        incoming.layer?.opacity = 1
        outgoing.layer?.opacity = 0
        CATransaction.commit()

        let incomingTranslation = CABasicAnimation(keyPath: "transform.translation.x")
        incomingTranslation.fromValue = direction * travel
        incomingTranslation.toValue = 0
        incomingTranslation.duration = duration
        incomingTranslation.timingFunction = timing

        let outgoingTranslation = CABasicAnimation(keyPath: "transform.translation.x")
        outgoingTranslation.fromValue = 0
        outgoingTranslation.toValue = -direction * travel
        outgoingTranslation.duration = duration
        outgoingTranslation.timingFunction = timing

        let incomingFade = CABasicAnimation(keyPath: "opacity")
        incomingFade.fromValue = 0.26
        incomingFade.toValue = 1
        incomingFade.duration = duration
        incomingFade.timingFunction = timing

        let outgoingFade = CABasicAnimation(keyPath: "opacity")
        outgoingFade.fromValue = 1
        outgoingFade.toValue = 0
        outgoingFade.duration = duration
        outgoingFade.timingFunction = timing

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak incoming, weak outgoing] in
            DispatchQueue.main.async {
                guard let self, let incoming, let outgoing,
                      self.transitionGeneration == generation else { return }
                incoming.layer?.removeAllAnimations()
                outgoing.layer?.removeAllAnimations()
                incoming.layer?.opacity = 1
                outgoing.layer?.opacity = 1
                outgoing.isHidden = true
                self.showingPrimaryCarouselLane = incoming === self.primaryCarouselLane
                self.lastRenderedIndex = index
                self.transitionInProgress = false

                guard let pending = self.pendingRender else { return }
                self.pendingRender = nil
                self.render(names: pending.names, selectedIndex: pending.selectedIndex)
            }
        }
        incoming.layer?.add(incomingTranslation, forKey: "scene-incoming-slide")
        incoming.layer?.add(incomingFade, forKey: "scene-incoming-fade")
        outgoing.layer?.add(outgoingTranslation, forKey: "scene-outgoing-slide")
        outgoing.layer?.add(outgoingFade, forKey: "scene-outgoing-fade")
        CATransaction.commit()
    }
}

private final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class ClipboardOverlayController: NSObject, NSWindowDelegate {
    private static let preferredPanelSize = NSSize(width: 860, height: 360)
    private static let previousPreferredPanelSize = NSSize(width: 980, height: 420)
    private static let minimumPanelSize = NSSize(width: 780, height: 330)
    private static let panelSizeProfileVersion = 2
    private let panel: PassivePanel
    private let statusItem: NSStatusItem
    private let exitNotice = NSVisualEffectView()
    private let exitNoticeTitle = NSTextField(labelWithString: "已退出剪贴板模式")
    private let exitNoticeDetail = NSTextField(labelWithString: "槽位已清空")
    private let dial = ModeDialView()
    private let mainStack = NSStackView()
    private let closeButton = NSButton()
    private let modeTitleLabel = NSTextField(labelWithString: "剪贴板模式未开启")
    private let modeHintLabel = NSTextField(labelWithString: "长按 S7 三秒进入 · 点击设置管理固定场景")
    private let sceneSelectionView = SceneSelectionView(knobImage: ClipboardOverlayController.loadKnobImage())
    private let frameAutosaveName = "EasyInputClipboardOverlay"
    private let panelSizeProfileVersionKey = "EasyInputClipboardPanelSizeProfileVersion"
    private var sceneSelectionPresented = false
    private var sceneSelectionTransitionGeneration = 0
    private var rows: [String: SlotRowView] = [:]
    private var exitHideWorkItem: DispatchWorkItem?
    var onManageScenes: (() -> Void)?
    var onShowStatus: (() -> Void)?
    var onOpenLoginItems: (() -> Void)?
    var onQuit: (() -> Void)?
    var onCloseRequested: (() -> Void)?

    override init() {
        panel = PassivePanel(
            contentRect: NSRect(
                origin: .zero,
                size: ClipboardOverlayController.preferredPanelSize
            ),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: false
        )
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hasShadow = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = false
        panel.isMovableByWindowBackground = true
        panel.minSize = ClipboardOverlayController.minimumPanelSize
        panel.contentMinSize = ClipboardOverlayController.minimumPanelSize
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let savedFrameKey = "NSWindow Frame \(frameAutosaveName)"
        let hasSavedFrame = UserDefaults.standard.string(forKey: savedFrameKey) != nil
        panel.setFrameAutosaveName(frameAutosaveName)
        panel.setContentSize(ClipboardOverlayController.preferredPanelSize)
        if hasSavedFrame { _ = panel.setFrameUsingName(frameAutosaveName) }
        let upgradedLegacyFrame = normalizeSavedPanelSizeIfNeeded()
        keepPanelFullyVisible()
        if upgradedLegacyFrame { panel.saveFrame(usingName: frameAutosaveName) }
        panel.delegate = self

        statusItem.button?.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "EasyInput 剪贴板")
        statusItem.button?.toolTip = "EasyInput 剪贴板菜单"
        let statusMenu = NSMenu()
        let menuTitle = NSMenuItem(title: "EasyInput 剪贴板", action: nil, keyEquivalent: "")
        menuTitle.isEnabled = false
        let showItem = NSMenuItem(title: "显示剪贴板窗口", action: #selector(reopenFromStatusItem), keyEquivalent: "")
        showItem.target = self
        let manageItem = NSMenuItem(title: "管理固定场景…", action: #selector(manageScenesFromStatusItem), keyEquivalent: "")
        manageItem.target = self
        let statusDetailsItem = NSMenuItem(title: "权限与连接状态…", action: #selector(showStatusFromStatusItem), keyEquivalent: "")
        statusDetailsItem.target = self
        let loginItem = NSMenuItem(title: "登录时自动启动…", action: #selector(openLoginItemsFromStatusItem), keyEquivalent: "")
        loginItem.target = self
        let quitItem = NSMenuItem(title: "退出 EasyInput 剪贴板…", action: #selector(quitFromStatusItem), keyEquivalent: "q")
        quitItem.target = self
        statusMenu.addItem(menuTitle)
        statusMenu.addItem(.separator())
        statusMenu.addItem(showItem)
        statusMenu.addItem(manageItem)
        statusMenu.addItem(statusDetailsItem)
        statusMenu.addItem(loginItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(quitItem)
        statusItem.menu = statusMenu
        statusItem.isVisible = true

        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        panel.contentView = effect

        modeTitleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        modeTitleLabel.textColor = .labelColor

        modeHintLabel.font = .systemFont(ofSize: 11)
        modeHintLabel.textColor = .secondaryLabelColor

        let titleStack = NSStackView(views: [modeTitleLabel, modeHintLabel])
        titleStack.orientation = .vertical
        titleStack.alignment = .leading
        titleStack.spacing = 2

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let settingsButton = NSButton()
        settingsButton.isBordered = false
        settingsButton.image = NSImage(systemSymbolName: "gearshape.fill", accessibilityDescription: "打开设置")
        settingsButton.contentTintColor = .secondaryLabelColor
        settingsButton.toolTip = "设置"
        settingsButton.target = self
        settingsButton.action = #selector(openSettingsFromButton)
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        settingsButton.heightAnchor.constraint(equalToConstant: 24).isActive = true
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: "关闭剪贴板窗口")
        closeButton.contentTintColor = .secondaryLabelColor
        closeButton.toolTip = "隐藏窗口；可从菜单栏重新打开"
        closeButton.target = self
        closeButton.action = #selector(hideFromCloseButton)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.widthAnchor.constraint(equalToConstant: 24).isActive = true
        closeButton.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let header = NSStackView(views: [titleStack, spacer, settingsButton, closeButton])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 8
        header.translatesAutoresizingMaskIntoConstraints = false

        mainStack.orientation = .vertical
        mainStack.spacing = 14
        mainStack.alignment = .leading
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.wantsLayer = true
        mainStack.addArrangedSubview(header)
        header.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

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

        let board = NSStackView(views: [dial, keyGrid])
        board.orientation = .horizontal
        board.spacing = 16
        board.alignment = .centerY
        board.distribution = .fill
        board.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(board)
        board.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        dial.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        dial.setContentCompressionResistancePriority(.required, for: .horizontal)
        keyGrid.setContentHuggingPriority(.defaultLow, for: .horizontal)
        keyGrid.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        keyGrid.setContentHuggingPriority(.defaultLow, for: .vertical)
        board.setContentHuggingPriority(.defaultLow, for: .vertical)
        board.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        dial.heightAnchor.constraint(equalTo: board.heightAnchor).isActive = true
        keyGrid.heightAnchor.constraint(equalTo: board.heightAnchor).isActive = true

        effect.addSubview(mainStack)
        NSLayoutConstraint.activate([
            mainStack.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 16),
            mainStack.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -16),
            mainStack.topAnchor.constraint(equalTo: effect.topAnchor, constant: 16),
            mainStack.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: -16),
        ])

        sceneSelectionView.isHidden = true
        sceneSelectionView.alphaValue = 0
        sceneSelectionView.wantsLayer = true
        sceneSelectionView.settingsButton.target = self
        sceneSelectionView.settingsButton.action = #selector(openSettingsFromButton)
        sceneSelectionView.closeButton.target = self
        sceneSelectionView.closeButton.action = #selector(hideFromCloseButton)
        effect.addSubview(sceneSelectionView)
        NSLayoutConstraint.activate([
            sceneSelectionView.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            sceneSelectionView.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            sceneSelectionView.topAnchor.constraint(equalTo: effect.topAnchor),
            sceneSelectionView.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])

        exitNotice.material = .popover
        exitNotice.blendingMode = .withinWindow
        exitNotice.state = .active
        exitNotice.wantsLayer = true
        exitNotice.layer?.cornerRadius = 14
        exitNotice.layer?.masksToBounds = true
        exitNotice.translatesAutoresizingMaskIntoConstraints = false
        exitNotice.isHidden = true

        exitNoticeTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        exitNoticeTitle.textColor = .labelColor
        exitNoticeTitle.alignment = .center
        exitNoticeDetail.font = .systemFont(ofSize: 12, weight: .regular)
        exitNoticeDetail.textColor = .secondaryLabelColor
        exitNoticeDetail.alignment = .center
        let exitStack = NSStackView(views: [exitNoticeTitle, exitNoticeDetail])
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
        panel.orderFrontRegardless()
    }

    func hide() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        exitNotice.isHidden = true
        panel.orderOut(nil)
    }

    func showExitReminderThenHide() {
        exitHideWorkItem?.cancel()
        setSceneSelectionPresented(false)
        exitNoticeTitle.stringValue = "已退出剪贴板模式"
        exitNoticeDetail.stringValue = "键盘已恢复原有功能 · 槽位已清空"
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

    func showHardwareExitPending() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        setSceneSelectionPresented(false)
        exitNoticeTitle.stringValue = "正在退出剪贴板模式"
        exitNoticeDetail.stringValue = "正在等待键盘确认…"
        exitNotice.isHidden = false
        panel.orderFrontRegardless()
    }

    func showHardwareExitFailure() {
        exitHideWorkItem?.cancel()
        exitHideWorkItem = nil
        setSceneSelectionPresented(false)
        exitNoticeTitle.stringValue = "键盘未确认退出"
        exitNoticeDetail.stringValue = "请长按 S7 三秒退出后重试"
        exitNotice.isHidden = false
        panel.orderFrontRegardless()
    }

    func render(slot: String, snapshot: PasteboardSnapshot?) {
        rows[slot]?.render(snapshot.map(ClipboardPreview.from) ?? .empty(slot: slot))
    }

    func render(slot: String, status: String) {
        rows[slot]?.render(.loading(title: status))
    }

    func renderFixedScene(slot: String, text: String?) {
        rows[slot]?.render(.fixed(slot: slot, value: text))
    }

    func renderScene(names: [String], selectedIndex: Int, isSelecting: Bool) {
        let safeIndex = names.indices.contains(selectedIndex) ? selectedIndex : 0
        let name = names.indices.contains(safeIndex) ? names[safeIndex] : "默认临时"
        dial.renderScene(
            name: name,
            isSelecting: isSelecting,
            accentColor: sceneAccentColor(for: safeIndex)
        )
        if isSelecting {
            sceneSelectionView.render(names: names, selectedIndex: safeIndex)
        }
        setSceneSelectionPresented(isSelecting)
    }

    func clear() {
        for slot in slotNames { render(slot: slot, snapshot: nil) }
    }

    func renderModeState(enabled: Bool) {
        modeTitleLabel.stringValue = enabled ? "剪贴板模式" : "剪贴板模式未开启"
        modeHintLabel.stringValue = enabled
            ? "拖动边缘调整大小 · 长按 S7 三秒退出"
            : "长按 S7 三秒进入 · 点击设置管理固定场景"
        let closeTip = enabled ? "退出剪贴板模式" : "隐藏窗口；可从菜单栏重新打开"
        closeButton.toolTip = closeTip
        sceneSelectionView.closeButton.toolTip = closeTip
    }

    @objc private func hideFromCloseButton() {
        guard let onCloseRequested else {
            hide()
            emit(["state": "overlay_hidden", "reason": "close_button"])
            return
        }
        onCloseRequested()
    }

    @objc private func reopenFromStatusItem() {
        panel.orderFrontRegardless()
        emit(["state": "overlay_shown", "reason": "status_item"])
    }

    @objc private func manageScenesFromStatusItem() {
        onManageScenes?()
    }

    @objc private func openSettingsFromButton() {
        onManageScenes?()
    }

    @objc private func showStatusFromStatusItem() {
        onShowStatus?()
    }

    @objc private func openLoginItemsFromStatusItem() {
        onOpenLoginItems?()
    }

    @objc private func quitFromStatusItem() {
        onQuit?()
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

    private func keepPanelFullyVisible() {
        guard let screen = panel.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame.insetBy(dx: 12, dy: 12)
        var frame = panel.frame
        frame.size.width = min(frame.width, visible.width)
        frame.size.height = min(frame.height, visible.height)
        frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.height)
        panel.setFrame(frame, display: false)
    }

    @discardableResult
    private func normalizeSavedPanelSizeIfNeeded() -> Bool {
        var frame = panel.frame
        let minimum = ClipboardOverlayController.minimumPanelSize
        let defaults = UserDefaults.standard
        let needsProfileMigration = defaults.integer(forKey: panelSizeProfileVersionKey)
            < ClipboardOverlayController.panelSizeProfileVersion
        let previous = ClipboardOverlayController.previousPreferredPanelSize
        let isPreviousDefault = abs(frame.width - previous.width) < 1
            && abs(frame.height - previous.height) < 1
        let isBelowMinimum = frame.width < minimum.width || frame.height < minimum.height

        defer {
            if needsProfileMigration {
                defaults.set(
                    ClipboardOverlayController.panelSizeProfileVersion,
                    forKey: panelSizeProfileVersionKey
                )
            }
        }

        if needsProfileMigration && isPreviousDefault {
            frame.size = ClipboardOverlayController.preferredPanelSize
            panel.setFrame(frame, display: false)
            return true
        }

        guard isBelowMinimum else { return false }

        let oldMaxX = frame.maxX
        let oldMaxY = frame.maxY
        let preferred = ClipboardOverlayController.preferredPanelSize
        frame.size.width = max(frame.width, preferred.width)
        frame.size.height = max(frame.height, preferred.height)
        frame.origin.x = oldMaxX - frame.width
        frame.origin.y = oldMaxY - frame.height
        panel.setFrame(frame, display: false)
        return true
    }

    private static func loadKnobImage() -> NSImage? {
        if let bundled = Bundle.main.url(forResource: "knob-background-v2", withExtension: "png"),
           let image = NSImage(contentsOf: bundled) {
            return image
        }
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let developmentAsset = executable
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("resources/knob-background-v2.png")
        return NSImage(contentsOf: developmentAsset)
    }

    private func setSceneSelectionPresented(_ presented: Bool) {
        guard presented != sceneSelectionPresented else { return }
        sceneSelectionPresented = presented
        sceneSelectionTransitionGeneration &+= 1
        let transitionGeneration = sceneSelectionTransitionGeneration
        let incoming: NSView = presented ? sceneSelectionView : mainStack
        let outgoing: NSView = presented ? mainStack : sceneSelectionView

        incoming.layer?.removeAllAnimations()
        outgoing.layer?.removeAllAnimations()
        incoming.isHidden = false

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            incoming.alphaValue = 1
            outgoing.alphaValue = 1
            outgoing.isHidden = true
            return
        }

        incoming.alphaValue = 0
        outgoing.alphaValue = 1
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = presented ? 0.975 : 1.015
        scale.toValue = 1
        scale.duration = 0.25
        scale.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        incoming.layer?.add(scale, forKey: "content-scale")

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            incoming.animator().alphaValue = 1
            outgoing.animator().alphaValue = 0
        } completionHandler: { [weak self, weak incoming, weak outgoing] in
            guard let self, let incoming, let outgoing,
                  self.sceneSelectionPresented == presented,
                  self.sceneSelectionTransitionGeneration == transitionGeneration else { return }
            incoming.alphaValue = 1
            outgoing.alphaValue = 1
            outgoing.isHidden = true
        }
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
    private var lastEventDevice: IOHIDDevice?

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
            { context, result, sender, _, reportID, report, reportLength in
                guard let context, let sender else { return }
                let receiver = Unmanaged<EasyInputHIDReceiver>
                    .fromOpaque(context).takeUnretainedValue()
                receiver.receive(
                    result: result,
                    device: unsafeBitCast(sender, to: IOHIDDevice.self),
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
                receiver.lastEventDevice = nil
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
        device: IOHIDDevice,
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
        lastEventDevice = device
        onEvent(event)
    }

    func requestClipboardModeExit(requestID: UInt32) -> IOReturn? {
        guard let device = lastEventDevice else { return nil }
        let report = makeClipboardModeExitReport(requestID: requestID)
        return report.withUnsafeBufferPointer { buffer in
            guard let baseAddress = buffer.baseAddress else { return kIOReturnBadArgument }
            return IOHIDDeviceSetReport(
                device,
                kIOHIDReportTypeFeature,
                clipboardControlFeatureReportID,
                baseAddress,
                buffer.count
            )
        }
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

private struct SceneChoice {
    let id: String
    let name: String
    let fixedScene: FixedClipboardScene?

    static let transientDefault = SceneChoice(
        id: transientSceneID,
        name: "默认临时",
        fixedScene: nil
    )
}

private final class ClipboardController {
    private let keyMap: KeyMap
    private let holdMilliseconds: Int
    private let store = ClipboardSlotStore()
    private let overlay = ClipboardOverlayController()
    private let fixedSceneVault = FixedSceneVault()
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?
    private var hidReceiver: EasyInputHIDReceiver?
    private var sceneManager: SceneManagerController?
    private var fixedScenes: [FixedClipboardScene] = []
    private var activeSceneID = transientSceneID
    private var sceneSelectionActive = false
    private var sceneSelectionIndex = 0
    private var sceneSelectionWorkItem: DispatchWorkItem?
    private var sceneRotationUnlockWorkItem: DispatchWorkItem?
    private var sceneRotationBurstDirection = 0
    private var pendingHardwareExitRequestID: UInt32?
    private var hardwareExitConfirmationWorkItem: DispatchWorkItem?
    private var nextHardwareExitRequestID: UInt32 = 0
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
        do {
            fixedScenes = try fixedSceneVault.load()
        } catch {
            emit(["state": "fixed_scene_load_failed", "message": error.localizedDescription])
        }
        overlay.onManageScenes = { [weak self] in self?.openSceneManager() }
        overlay.onShowStatus = { [weak self] in self?.showPermissionAndConnectionStatus() }
        overlay.onOpenLoginItems = { [weak self] in self?.openLoginItemsSettings() }
        overlay.onQuit = { [weak self] in self?.confirmQuitApplication() }
        overlay.onCloseRequested = { [weak self] in self?.handleOverlayCloseRequest() }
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

    private var sceneChoices: [SceneChoice] {
        [SceneChoice.transientDefault] + fixedScenes.map {
            SceneChoice(id: $0.id, name: $0.name, fixedScene: $0)
        }
    }

    private var activeScene: SceneChoice {
        sceneChoices.first(where: { $0.id == activeSceneID }) ?? .transientDefault
    }

    private func renderSceneChoice(_ choice: SceneChoice, isSelecting: Bool) {
        let choices = sceneChoices
        let selectedIndex = choices.firstIndex(where: { $0.id == choice.id }) ?? 0
        overlay.renderScene(
            names: choices.map(\.name),
            selectedIndex: selectedIndex,
            isSelecting: isSelecting
        )
        if let fixedScene = choice.fixedScene {
            for slot in slotNames {
                overlay.renderFixedScene(slot: slot, text: fixedScene.text(for: slot))
            }
        } else {
            for slot in slotNames {
                overlay.render(slot: slot, snapshot: store.snapshot(for: slot))
            }
        }
    }

    private func resetSceneSelection() {
        sceneSelectionWorkItem?.cancel()
        sceneSelectionWorkItem = nil
        sceneRotationUnlockWorkItem?.cancel()
        sceneRotationUnlockWorkItem = nil
        sceneRotationBurstDirection = 0
        sceneSelectionActive = false
        sceneSelectionIndex = 0
    }

    private func beginSceneSelection() {
        guard modeEnabled else { return }
        guard !clipboardOperationInProgress else {
            emit(["state": "scene_selection_ignored", "reason": "clipboard_busy"])
            return
        }
        let choices = sceneChoices
        sceneSelectionActive = true
        sceneSelectionIndex = choices.firstIndex(where: { $0.id == activeSceneID }) ?? 0
        renderSceneChoice(choices[sceneSelectionIndex], isSelecting: true)
        emit([
            "state": "scene_selection_started",
            "sceneId": choices[sceneSelectionIndex].id,
            "sceneName": choices[sceneSelectionIndex].name,
        ])
    }

    private func scheduleSceneAutoConfirm() {
        sceneSelectionWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.commitSceneSelection(reason: "idle_timeout")
        }
        sceneSelectionWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(sceneSelectionAutoConfirmMilliseconds),
            execute: workItem
        )
    }

    private func rotateSceneSelection(delta: Int) {
        guard modeEnabled, sceneSelectionActive else {
            emit(["state": "scene_rotation_ignored", "reason": "selector_inactive"])
            return
        }
        let choices = sceneChoices
        guard choices.count > 1, delta != 0 else { return }
        scheduleSceneAutoConfirm()
        guard let direction = consumeSceneRotationStep(
            delta: delta,
            burstDirection: &sceneRotationBurstDirection
        ) else {
            scheduleSceneRotationUnlock()
            emit([
                "state": "scene_rotation_coalesced",
                "direction": delta > 0 ? 1 : -1,
                "quietMilliseconds": sceneRotationQuietMilliseconds,
            ])
            return
        }
        scheduleSceneRotationUnlock()
        let count = choices.count
        sceneSelectionIndex = (sceneSelectionIndex + direction + count) % count
        let choice = choices[sceneSelectionIndex]
        renderSceneChoice(choice, isSelecting: true)
        emit([
            "state": "scene_selection_previewed",
            "sceneId": choice.id,
            "sceneName": choice.name,
            "step": direction,
            "rawDelta": delta,
        ])
    }

    private func scheduleSceneRotationUnlock() {
        sceneRotationUnlockWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.sceneRotationBurstDirection = 0
            self?.sceneRotationUnlockWorkItem = nil
        }
        sceneRotationUnlockWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(sceneRotationQuietMilliseconds),
            execute: workItem
        )
    }

    private func commitSceneSelection(reason: String) {
        guard sceneSelectionActive else { return }
        let choices = sceneChoices
        guard choices.indices.contains(sceneSelectionIndex) else {
            resetSceneSelection()
            renderSceneChoice(activeScene, isSelecting: false)
            return
        }
        let selected = choices[sceneSelectionIndex]
        let changed = activeSceneID != selected.id
        activeSceneID = selected.id
        resetSceneSelection()
        renderSceneChoice(selected, isSelecting: false)
        emit([
            "state": "scene_selected",
            "sceneId": selected.id,
            "sceneName": selected.name,
            "reason": reason,
            "transientSlotsRetained": changed,
        ])
    }

    private func handleDialPress() {
        if sceneSelectionActive {
            commitSceneSelection(reason: "dial_press")
        } else {
            beginSceneSelection()
        }
    }

    private func openSceneManager() {
        let manager = SceneManagerController(scenes: fixedScenes) { [weak self] scenes in
            guard let self else { return }
            try self.fixedSceneVault.save(scenes)
            self.fixedScenes = scenes
            if self.activeSceneID != transientSceneID,
               !scenes.contains(where: { $0.id == self.activeSceneID }) {
                self.activeSceneID = transientSceneID
            }
            if self.sceneSelectionActive {
                self.sceneSelectionIndex = self.sceneChoices.firstIndex(where: { $0.id == self.activeSceneID }) ?? 0
            }
            self.renderSceneChoice(self.activeScene, isSelecting: self.sceneSelectionActive)
            emit(["state": "fixed_scenes_saved", "count": scenes.count])
        }
        sceneManager = manager
        NSApp.activate(ignoringOtherApps: true)
        manager.showWindow(nil)
        manager.window?.makeKeyAndOrderFront(nil)
    }

    private func showPermissionAndConnectionStatus() {
        let accessibilityReady = AXIsProcessTrusted()
        let inputMonitoringReady = CGPreflightListenEventAccess()
        let hidListenerReady = hidReceiver != nil
        let mark: (Bool) -> String = { $0 ? "已开启" : "需要设置" }

        let alert = NSAlert()
        alert.messageText = "权限与连接状态"
        alert.informativeText = [
            "辅助功能：\(mark(accessibilityReady))",
            "输入监控：\(mark(inputMonitoringReady))",
            "EasyInput HID 监听：\(hidListenerReady ? "已启动" : "等待权限")",
            "HID 监听已启动不代表硬件当前已连接。",
        ].joined(separator: "\n")
        alert.alertStyle = accessibilityReady && inputMonitoringReady && hidListenerReady ? .informational : .warning
        alert.addButton(withTitle: "完成")
        alert.addButton(withTitle: "辅助功能设置")
        alert.addButton(withTitle: "输入监控设置")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            openPrivacySettings(anchor: "Privacy_Accessibility")
        } else if response == .alertThirdButtonReturn {
            openPrivacySettings(anchor: "Privacy_ListenEvent")
        }
        emit([
            "state": "settings_status_viewed",
            "accessibilityReady": accessibilityReady,
            "inputMonitoringReady": inputMonitoringReady,
            "hidListenerReady": hidListenerReady,
        ])
    }

    private func openPrivacySettings(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }

    private func openLoginItemsSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
        emit(["state": "login_items_settings_opened"])
    }

    private func confirmQuitApplication() {
        let alert = NSAlert()
        alert.messageText = "退出 EasyInput 剪贴板？"
        alert.informativeText = "后台剪贴板服务将停止，当前槽位会清空；下次登录电脑时会自动重新启动。"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "退出")
        alert.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        store.clear()
        emit(["state": "application_quit_requested"])
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = ["bootout", "gui/\(getuid())/com.easyinput.clipboard"]
        do {
            try process.run()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApp.terminate(nil)
            }
        } catch {
            emit(["state": "application_quit_bootout_failed", "message": error.localizedDescription])
            NSApp.terminate(nil)
        }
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
            if event.value == 0, let requestID = pendingHardwareExitRequestID {
                hardwareExitConfirmationWorkItem?.cancel()
                hardwareExitConfirmationWorkItem = nil
                pendingHardwareExitRequestID = nil
                emit([
                    "state": "hardware_mode_exit_confirmed",
                    "requestId": requestID,
                    "sequence": event.sequence,
                ])
            }
            setMode(enabled: event.value == 1, sequence: event.sequence)
        case 0x02:
            let slot = "S\(event.value)"
            guard slotNames.contains(slot), modeEnabled else {
                emit(["state": "firmware_event_ignored", "reason": "inactive_or_invalid_slot"])
                return
            }
            activate(slot: slot)
        case 0x03:
            guard modeEnabled else {
                emit(["state": "firmware_event_ignored", "reason": "inactive_dial_press"])
                return
            }
            handleDialPress()
        case 0x04:
            guard modeEnabled else {
                emit(["state": "firmware_event_ignored", "reason": "inactive_dial_rotation"])
                return
            }
            rotateSceneSelection(delta: Int(Int8(bitPattern: event.value)))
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
        if !enabled {
            hardwareExitConfirmationWorkItem?.cancel()
            hardwareExitConfirmationWorkItem = nil
            pendingHardwareExitRequestID = nil
        }
        overlay.renderModeState(enabled: enabled)
        if enabled {
            resetSceneSelection()
            activeSceneID = transientSceneID
            overlay.show()
            renderSceneChoice(.transientDefault, isSelecting: false)
        } else {
            resetSceneSelection()
            activeSceneID = transientSceneID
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

    private func handleOverlayCloseRequest() {
        guard modeEnabled else {
            overlay.hide()
            emit(["state": "overlay_hidden", "reason": "close_button"])
            return
        }
        guard pendingHardwareExitRequestID == nil else {
            emit(["state": "hardware_mode_exit_ignored", "reason": "request_pending"])
            return
        }

        guard let hidReceiver else {
            setMode(enabled: false)
            emit(["state": "hardware_mode_exit_skipped", "reason": "host_only_mode"])
            return
        }

        nextHardwareExitRequestID &+= 1
        if nextHardwareExitRequestID == 0 { nextHardwareExitRequestID = 1 }
        let requestID = nextHardwareExitRequestID
        // Arm acknowledgement matching before the report is sent. Although HID
        // callbacks are normally asynchronous, this avoids losing a very fast
        // mode-off acknowledgement on a responsive device.
        pendingHardwareExitRequestID = requestID
        overlay.showHardwareExitPending()

        guard let result = hidReceiver.requestClipboardModeExit(requestID: requestID) else {
            pendingHardwareExitRequestID = nil
            overlay.showHardwareExitFailure()
            emit(["state": "hardware_mode_exit_failed", "reason": "no_active_device"])
            return
        }
        guard result == kIOReturnSuccess else {
            pendingHardwareExitRequestID = nil
            overlay.showHardwareExitFailure()
            emit([
                "state": "hardware_mode_exit_failed",
                "reason": "set_report_failed",
                "code": result,
            ])
            return
        }

        // A device may acknowledge during SetReport itself. In that case the
        // callback has already completed the exit, so no timeout is needed.
        guard pendingHardwareExitRequestID == requestID else { return }
        emit(["state": "hardware_mode_exit_requested", "requestId": requestID])
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, self.pendingHardwareExitRequestID == requestID else { return }
            self.pendingHardwareExitRequestID = nil
            self.hardwareExitConfirmationWorkItem = nil
            self.overlay.showHardwareExitFailure()
            emit([
                "state": "hardware_mode_exit_failed",
                "reason": "confirmation_timeout",
                "requestId": requestID,
            ])
        }
        hardwareExitConfirmationWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + .milliseconds(hardwareExitConfirmationMilliseconds),
            execute: workItem
        )
    }

    private func handleDeviceDisconnect() {
        lastFirmwareSequence = nil
        guard modeEnabled else { return }
        setMode(enabled: false, showExitReminder: false)
        emit(["state": "mode_cancelled", "reason": "device_disconnected"])
    }

    private func activate(slot: String) {
        guard !sceneSelectionActive else {
            emit(["state": "slot_ignored", "slot": slot, "reason": "scene_selection_active"])
            return
        }
        guard AXIsProcessTrusted() else {
            overlay.render(slot: slot, status: "需要开启辅助功能权限")
            emit(["state": "slot_ignored", "slot": slot, "reason": "permission_required"])
            return
        }
        guard !clipboardOperationInProgress, !busySlots.contains(slot) else {
            emit(["state": "slot_ignored", "slot": slot, "reason": "clipboard_busy"])
            return
        }
        if let fixedScene = activeScene.fixedScene {
            guard let text = fixedScene.text(for: slot) else {
                overlay.render(slot: slot, status: "固定场景未设置")
                emit(["state": "fixed_slot_ignored", "slot": slot, "reason": "empty_content"])
                return
            }
            pasteFixed(slot: slot, text: text)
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
        paste(payload: payload, slot: slot, clearsSlotAfterPaste: true)
    }

    private func pasteFixed(slot: String, text: String) {
        paste(payload: .text(text), slot: slot, clearsSlotAfterPaste: false)
    }

    private func paste(
        payload: PasteboardSnapshot,
        slot: String,
        clearsSlotAfterPaste: Bool
    ) {
        clipboardOperationInProgress = true
        busySlots.insert(slot)
        let pasteboard = NSPasteboard.general
        let original = PasteboardSnapshot.capture(pasteboard)
        guard payload.write(to: pasteboard) else {
            if clearsSlotAfterPaste { store.put(payload, in: slot) }
            clipboardOperationInProgress = false
            busySlots.remove(slot)
            if clearsSlotAfterPaste {
                overlay.render(slot: slot, snapshot: payload)
            } else {
                overlay.renderFixedScene(slot: slot, text: activeScene.fixedScene?.text(for: slot))
            }
            emit(["state": "paste_failed", "slot": slot, "reason": "pasteboard_write_failed"])
            return
        }

        overlay.render(slot: slot, status: "正在粘贴…")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(35)) {
            postCommandKey("v")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self else { return }
            if clearsSlotAfterPaste {
                self.overlay.render(slot: slot, snapshot: nil)
                emit(["state": "slot_pasted_and_cleared", "slot": slot])
            } else {
                self.overlay.renderFixedScene(slot: slot, text: self.activeScene.fixedScene?.text(for: slot))
                emit(["state": "fixed_slot_pasted", "slot": slot])
            }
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

    let fixedScene = FixedClipboardScene(name: "自检场景", slots: ["S1": "可重复粘贴"])
    precondition(fixedScene.text(for: "S1") == "可重复粘贴")
    precondition(fixedScene.text(for: "S2") == nil)
    precondition(Int8(bitPattern: 0xFF) == -1)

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

    let exitReport = makeClipboardModeExitReport(requestID: 0x78563412)
    precondition(exitReport.count == 63)
    precondition(Array(exitReport.prefix(5)) == [0x45, 0x49, 0x43, 0x01, 0x01])
    precondition(Array(exitReport[5...8]) == [0x12, 0x34, 0x56, 0x78])

    var rotationBurstDirection = 0
    precondition(consumeSceneRotationStep(
        delta: 1,
        burstDirection: &rotationBurstDirection
    ) == 1)
    precondition(consumeSceneRotationStep(
        delta: 1,
        burstDirection: &rotationBurstDirection
    ) == nil)
    precondition(consumeSceneRotationStep(
        delta: -1,
        burstDirection: &rotationBurstDirection
    ) == -1)
    rotationBurstDirection = 0
    precondition(consumeSceneRotationStep(
        delta: -4,
        burstDirection: &rotationBurstDirection
    ) == -1)

    emit([
        "state": "self_test_passed",
        "slotCount": slotNames.count,
        "directSceneCount": maximumDirectSceneCount,
        "fixedSceneLimit": maximumFixedSceneCount,
        "holdMilliseconds": 3_000,
        "protocolReportId": 0x11,
        "protocolCommandKind": 0x06,
        "hostControlReportId": clipboardControlFeatureReportID,
        "hostControlCommandKind": 0x01,
        "rotationGateMilliseconds": sceneRotationQuietMilliseconds,
    ])
}

private func runDemo(selectingScene: Bool = false) {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let overlay = ClipboardOverlayController()
    let text = PasteboardSnapshot(items: [[.string: Data("这是第一条待批量粘贴的内容摘要".utf8)]])
    overlay.render(slot: "S8", snapshot: text)
    overlay.render(slot: "S7", status: "图片 · 再次按键粘贴")
    overlay.render(slot: "S6", status: "产品需求说明.pdf")
    if selectingScene {
        overlay.renderScene(
            names: ["默认临时", "常用短语", "填写信息", "会议记录"],
            selectedIndex: 1,
            isSelecting: true
        )
    }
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

if operation == "--demo" || operation == "--demo-selector" {
    runDemo(selectingScene: operation == "--demo-selector")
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
