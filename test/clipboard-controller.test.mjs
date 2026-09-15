import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import test from "node:test";
import {
  buildClipboardControllerArgs,
  defaultClipboardControllerPath,
  runClipboardController,
} from "../src/clipboard-controller.mjs";

test("clipboard controller requires an explicit hardware key map", () => {
  assert.throws(
    () => buildClipboardControllerArgs({ operation: "run" }),
    /requires --key-map/u,
  );
  assert.deepEqual(
    buildClipboardControllerArgs({
      operation: "run",
      keyMapPath: "config/clipboard-keymap.example.json",
    }),
    [
      "--run",
      "--key-map",
      fileURLToPath(new URL("../config/clipboard-keymap.example.json", import.meta.url)),
      "--hold-ms",
      "3000",
    ],
  );
});

test("key discovery is passive and does not require a guessed mapping", () => {
  assert.deepEqual(buildClipboardControllerArgs({ operation: "discover" }), [
    "--discover-keys",
    "--hold-ms",
    "3000",
  ]);
});

test("production HID mode needs no guessed key map or host-side hold timer", () => {
  assert.deepEqual(buildClipboardControllerArgs({ operation: "hid" }), [
    "--run-hid",
  ]);
});

test("clipboard helper stays inert outside macOS", async () => {
  assert.deepEqual(
    await runClipboardController({ operation: "status", platform: "linux" }),
    { state: "unsupported", exitCode: null },
  );
});

test("native source encodes the approved slot cycle and passive overlay", async () => {
  const source = await readFile(new URL("../native/clipboard-controller.swift", import.meta.url), "utf8");
  assert.match(source, /\["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8"\]/u);
  assert.match(source, /holdMilliseconds.*3000|"3000"/u);
  assert.match(source, /\.nonactivatingPanel/u);
  assert.match(source, /\.resizable/u);
  assert.match(source, /ignoresMouseEvents = false/u);
  assert.match(source, /isMovableByWindowBackground = true/u);
  assert.match(source, /preferredPanelSize = NSSize\(width: 860, height: 360\)/u);
  assert.match(source, /previousPreferredPanelSize = NSSize\(width: 980, height: 420\)/u);
  assert.match(source, /minimumPanelSize = NSSize\(width: 780, height: 330\)/u);
  assert.match(source, /panelSizeProfileVersion = 2/u);
  assert.match(source, /panel\.minSize = ClipboardOverlayController\.minimumPanelSize/u);
  assert.match(source, /panel\.contentMinSize = ClipboardOverlayController\.minimumPanelSize/u);
  assert.match(source, /normalizeSavedPanelSizeIfNeeded/u);
  assert.match(source, /setFrameAutosaveName/u);
  assert.match(source, /setFrameUsingName/u);
  assert.match(source, /windowDidEndLiveResize/u);
  assert.match(source, /saveFrame\(usingName:/u);
  assert.doesNotMatch(source, /if !sceneSelectionPresented \{ panel\.saveFrame/u);
  assert.match(source, /\["S8", "S7", "S6", "S5"\]/u);
  assert.match(source, /\["S4", "S3", "S2", "S1"\]/u);
  assert.match(source, /NSStackView\(views: \[dial, keyGrid\]\)/u);
  assert.match(source, /board\.distribution = \.fill/u);
  assert.match(source, /dial\.setContentHuggingPriority\(\.defaultHigh, for: \.horizontal\)/u);
  assert.match(source, /keyGrid\.setContentHuggingPriority\(\.defaultLow, for: \.horizontal\)/u);
  assert.match(source, /let card = SlotRowView\(slot: slot\)/u);
  assert.doesNotMatch(source, /isModeKey: slot == "S7"/u);
  assert.match(source, /chamferedPath/u);
  assert.match(source, /ModeDialView/u);
  assert.match(source, /SceneSelectionView/u);
  assert.match(source, /KnobBackdropView/u);
  assert.match(source, /SceneCarouselCardView/u);
  assert.match(source, /ScenePageIndicatorView/u);
  assert.match(source, /SceneAmbientGlowView/u);
  assert.match(source, /SceneCarouselLaneView/u);
  assert.match(source, /primaryCarouselLane/u);
  assert.match(source, /secondaryCarouselLane/u);
  assert.match(source, /pendingRender/u);
  assert.match(source, /sceneAccentPalette/u);
  assert.match(source, /\.systemGreen,[\s\S]*\.systemOrange,[\s\S]*\.systemBlue,[\s\S]*\.systemPurple/u);
  assert.match(source, /SceneCarouselCardView\(width: 94, height: 112\)/u);
  assert.match(source, /SceneCarouselCardView\(width: 164, height: 152\)/u);
  assert.match(source, /glassPanel\.leadingAnchor\.constraint\(equalTo: centerXAnchor, constant: -164\)/u);
  assert.match(source, /glassPanel\.trailingAnchor\.constraint\(equalTo: trailingAnchor, constant: -28\)/u);
  assert.match(source, /title\.font = \.systemFont\(ofSize: 24, weight: \.semibold\)/u);
  assert.match(source, /转动旋钮切换 · 按下确认/u);
  assert.match(source, /停转 5 秒后自动选择/u);
  assert.match(source, /maximumDirectSceneCount/u);
  assert.match(source, /let incoming: NSView = presented \? sceneSelectionView : mainStack/u);
  assert.doesNotMatch(source, /frameBeforeSceneSelection/u);
  assert.doesNotMatch(source, /max\(current\.width, 980\)/u);
  assert.doesNotMatch(source, /max\(current\.height, 420\)/u);
  assert.match(source, /accessibilityDisplayShouldReduceMotion/u);
  assert.match(source, /NSAnimationContext\.runAnimationGroup/u);
  assert.match(source, /sceneSelectionTransitionGeneration/u);
  assert.match(source, /CABasicAnimation\(keyPath: "transform\.scale"\)/u);
  assert.match(source, /CABasicAnimation\(keyPath: "transform\.translation\.x"\)/u);
  assert.match(source, /let duration: CFTimeInterval = 0\.58/u);
  assert.match(source, /scene-incoming-slide/u);
  assert.match(source, /scene-outgoing-slide/u);
  assert.match(source, /incomingTranslation\.fromValue = direction \* travel/u);
  assert.match(source, /outgoingTranslation\.toValue = -direction \* travel/u);
  assert.match(source, /background\.duration = 0\.45/u);
  assert.match(source, /glow\.shadowColor = accentColor/u);
  assert.match(source, /knob-background-v2\.png/u);
  assert.match(source, /hideFromCloseButton/u);
  assert.match(source, /onCloseRequested/u);
  assert.match(source, /showHardwareExitPending/u);
  assert.match(source, /键盘未确认退出/u);
  assert.match(source, /reopenFromStatusItem/u);
  assert.match(source, /EasyInput 剪贴板/u);
  assert.match(source, /权限与连接状态…/u);
  assert.match(source, /登录时自动启动…/u);
  assert.match(source, /退出 EasyInput 剪贴板…/u);
  assert.match(source, /gearshape\.fill/u);
  assert.match(source, /renderModeState\(enabled:/u);
  assert.match(source, /剪贴板模式未开启/u);
  assert.match(source, /settings_status_viewed/u);
  assert.match(source, /HID 监听已启动不代表硬件当前已连接/u);
  assert.match(source, /keepPanelFullyVisible/u);
  assert.doesNotMatch(source, /statusItem\.isVisible = false/u);
  assert.match(source, /showExitReminderThenHide/u);
  assert.match(source, /已退出剪贴板模式/u);
  assert.match(source, /槽位已清空/u);
  assert.match(source, /milliseconds\(1_200\)/u);
  assert.match(source, /statusItem\.isVisible = true/u);
  assert.match(source, /NSPasteboard\.general/u);
  assert.match(source, /storage\.removeValue\(forKey: slot\)/u);
  assert.match(source, /store\.clear\(\)/u);
  assert.match(source, /eventSourceUserData/u);
  assert.match(source, /clipboardOperationInProgress/u);
  assert.match(source, /Set\(keyMap\.allKeyCodes\)\.count/u);
  assert.match(source, /maximumDirectSceneCount = 8/u);
  assert.match(source, /maximumFixedSceneCount = maximumDirectSceneCount - 1/u);
  assert.match(source, /sceneSelectionAutoConfirmMilliseconds = 5_000/u);
  assert.match(source, /sceneRotationQuietMilliseconds = 250/u);
  assert.match(source, /consumeSceneRotationStep/u);
  assert.match(source, /burstDirection: &sceneRotationBurstDirection/u);
  assert.match(source, /scene_rotation_coalesced/u);
  assert.match(source, /FixedSceneVault/u);
  assert.match(source, /kSecAttrAccessibleWhenUnlockedThisDeviceOnly/u);
  assert.match(source, /SceneManagerController/u);
  assert.match(source, /固定场景最多 7 个/u);
  assert.match(source, /case 0x03/u);
  assert.match(source, /case 0x04/u);
  assert.match(source, /scene_selection_started/u);
  assert.match(source, /scene_selection_active/u);
  assert.match(source, /fixed_slot_pasted/u);
  assert.match(source, /clearsSlotAfterPaste: false/u);
});

test("native helper consumes the frozen EasyInput Clipboard v1 HID report", async () => {
  const source = await readFile(new URL("../native/clipboard-controller.swift", import.meta.url), "utf8");
  assert.match(source, /IOHIDManagerRegisterInputReportCallback/u);
  assert.match(source, /reportID == 0x11/u);
  assert.match(source, /payload\[0\] == 0x06/u);
  assert.match(source, /payload\[3\] == 6/u);
  assert.match(source, /lastFirmwareSequence/u);
  assert.match(source, /macOSReport/u);
});

test("native helper sends a bounded host-control report and waits for hardware exit confirmation", async () => {
  const source = await readFile(new URL("../native/clipboard-controller.swift", import.meta.url), "utf8");
  assert.match(source, /makeClipboardModeExitReport/u);
  assert.match(source, /clipboardControlFeatureReportID: CFIndex = 0x10/u);
  assert.match(source, /clipboardControlPayloadLength = 63/u);
  assert.match(source, /IOHIDDeviceSetReport/u);
  assert.match(source, /kIOHIDReportTypeFeature/u);
  assert.match(source, /hardwareExitConfirmationMilliseconds = 1_500/u);
  assert.match(source, /hardware_mode_exit_requested/u);
  assert.match(source, /hardware_mode_exit_confirmed/u);
  assert.match(source, /confirmation_timeout/u);
});

test("native helper has an explicit metadata-only raw HID diagnostic mode", async () => {
  const source = await readFile(new URL("../native/clipboard-controller.swift", import.meta.url), "utf8");
  assert.match(source, /--diagnose-hid/u);
  assert.match(source, /hid_raw_report/u);
  assert.match(source, /bytes\.prefix\(12\)/u);
});

test("clipboard helper path is kept inside the project native bin directory", () => {
  assert.match(defaultClipboardControllerPath(), /native\/bin\/easyinput-clipboard-controller$/u);
});
