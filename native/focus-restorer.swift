import AppKit
import ApplicationServices
import Foundation

private let codexBundleIdentifier = "com.openai.codex"
private let positiveHints = ["message", "prompt", "ask", "send", "reply", "输入", "消息", "提问", "回复"]
private let negativeHints = ["search", "filter", "搜索", "筛选"]

private struct Candidate {
    let element: AXUIElement
    let role: String
    let score: Int
}

private func emit(state: String, trusted: Bool, appRunning: Bool, targetKind: String? = nil) {
    var value: [String: Any] = [
        "state": state,
        "trusted": trusted,
        "appRunning": appRunning,
    ]
    if let targetKind { value["targetKind"] = targetKind }
    let data = try! JSONSerialization.data(withJSONObject: value, options: [])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

private func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
        return nil
    }
    return value as? String
}

private func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
        return nil
    }
    return value as? Bool
}

private func pointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
          let value,
          CFGetTypeID(value) == AXValueGetTypeID() else {
        return nil
    }
    let axValue = value as! AXValue
    guard
          AXValueGetType(axValue) == .cgPoint else {
        return nil
    }
    var point = CGPoint.zero
    guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
    return point
}

private func sizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
          let value,
          CFGetTypeID(value) == AXValueGetTypeID() else {
        return nil
    }
    let axValue = value as! AXValue
    guard
          AXValueGetType(axValue) == .cgSize else {
        return nil
    }
    var size = CGSize.zero
    guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
    return size
}

private func children(_ element: AXUIElement) -> [AXUIElement] {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success else {
        return []
    }
    return value as? [AXUIElement] ?? []
}

private func hintText(_ element: AXUIElement) -> String {
    let attributes = [
        kAXIdentifierAttribute,
        kAXDescriptionAttribute,
        kAXHelpAttribute,
        kAXRoleDescriptionAttribute,
        "AXPlaceholderValue",
        kAXTitleAttribute,
    ]
    return attributes.compactMap { stringAttribute(element, $0 as String) }
        .joined(separator: " ")
        .lowercased()
}

private func candidateScore(_ element: AXUIElement, role: String) -> Int? {
    let isTextInput = role == kAXTextAreaRole as String || role == kAXTextFieldRole as String
    let isWebArea = role == "AXWebArea"
    guard isTextInput || isWebArea else {
        return nil
    }
    guard boolAttribute(element, kAXEnabledAttribute as String) != false else { return nil }

    var settable = DarwinBoolean(false)
    guard AXUIElementIsAttributeSettable(
        element,
        kAXFocusedAttribute as CFString,
        &settable
    ) == .success, settable.boolValue else {
        return nil
    }

    var score = role == kAXTextAreaRole as String ? 60 : isTextInput ? 20 : 5
    let hints = hintText(element)
    if positiveHints.contains(where: { hints.contains($0) }) { score += 120 }
    if negativeHints.contains(where: { hints.contains($0) }) { score -= 180 }

    if let size = sizeAttribute(element, kAXSizeAttribute as String) {
        if size.width >= 300 { score += 25 }
        if size.height >= 48 { score += 10 }
    }
    if let position = pointAttribute(element, kAXPositionAttribute as String), position.y >= 300 {
        score += 15
    }
    return score
}

private func bestComposer(in root: AXUIElement) -> Candidate? {
    var queue: [(AXUIElement, Int)] = [(root, 0)]
    var queueIndex = 0
    var candidates: [Candidate] = []
    var visited = 0

    while queueIndex < queue.count && visited < 1_800 {
        let (element, depth) = queue[queueIndex]
        queueIndex += 1
        visited += 1
        if let role = stringAttribute(element, kAXRoleAttribute as String),
           let score = candidateScore(element, role: role) {
            let candidate = Candidate(element: element, role: role, score: score)
            if score >= 180 { return candidate }
            candidates.append(candidate)
        }
        if depth < 18 {
            for child in children(element) {
                queue.append((child, depth + 1))
            }
        }
    }

    return candidates.max { left, right in left.score < right.score }
}

private func runningCodex() -> NSRunningApplication? {
    NSRunningApplication.runningApplications(withBundleIdentifier: codexBundleIdentifier).first
}

private func requestAccessibilityPermission() -> Bool {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    return AXIsProcessTrustedWithOptions(options)
}

let operation = CommandLine.arguments.dropFirst().first ?? "--check"
let trusted = operation == "--request-permission" ? requestAccessibilityPermission() : AXIsProcessTrusted()
let application = runningCodex()

guard let application else {
    emit(state: "app_not_running", trusted: trusted, appRunning: false)
    exit(0)
}

if operation == "--check" || operation == "--request-permission" {
    emit(
        state: "ready",
        trusted: trusted,
        appRunning: true,
        targetKind: trusted ? nil : "app_only"
    )
    exit(0)
}

guard operation == "--focus" else {
    emit(state: "failed", trusted: true, appRunning: true)
    exit(0)
}

application.activate(options: [])
usleep(180_000)

if !trusted {
    emit(state: "activated", trusted: false, appRunning: true, targetKind: "app_only")
    exit(0)
}

let appElement = AXUIElementCreateApplication(application.processIdentifier)
// Electron may keep its web accessibility tree dormant until an assistive client requests it.
AXUIElementSetAttributeValue(
    appElement,
    "AXManualAccessibility" as CFString,
    kCFBooleanTrue
)
usleep(120_000)
var focusedWindowValue: CFTypeRef?
let windowResult = AXUIElementCopyAttributeValue(
    appElement,
    kAXFocusedWindowAttribute as CFString,
    &focusedWindowValue
)
let searchRoot: AXUIElement
if windowResult == .success,
   let focusedWindowValue,
   CFGetTypeID(focusedWindowValue) == AXUIElementGetTypeID() {
    searchRoot = focusedWindowValue as! AXUIElement
} else {
    searchRoot = appElement
}

guard let candidate = bestComposer(in: searchRoot) else {
    emit(state: "input_not_found", trusted: true, appRunning: true)
    exit(0)
}

let focusResult = AXUIElementSetAttributeValue(
    candidate.element,
    kAXFocusedAttribute as CFString,
    kCFBooleanTrue
)
emit(
    state: focusResult == .success ? "focused" : "focus_failed",
    trusted: true,
    appRunning: true,
    targetKind: candidate.role == "AXWebArea" ? "web_area" : "text_input"
)
