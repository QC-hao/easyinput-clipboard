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
  assert.match(source, /minSize = NSSize\(width: 640, height: 300\)/u);
  assert.match(source, /setFrameAutosaveName/u);
  assert.match(source, /setFrameUsingName/u);
  assert.match(source, /windowDidEndLiveResize/u);
  assert.match(source, /saveFrame\(usingName:/u);
  assert.match(source, /\["S8", "S7", "S6", "S5"\]/u);
  assert.match(source, /\["S4", "S3", "S2", "S1"\]/u);
  assert.match(source, /NSStackView\(views: \[dial, keyGrid\]\)/u);
  assert.match(source, /let card = SlotRowView\(slot: slot\)/u);
  assert.doesNotMatch(source, /isModeKey: slot == "S7"/u);
  assert.match(source, /chamferedPath/u);
  assert.match(source, /ModeDialView/u);
  assert.match(source, /SceneSelectionView/u);
  assert.match(source, /KnobBackdropView/u);
  assert.match(source, /SceneCarouselCardView/u);
  assert.match(source, /ScenePageIndicatorView/u);
  assert.match(source, /转动旋钮切换 · 按下确认/u);
  assert.match(source, /停转 1\.2 秒后自动选择/u);
  assert.match(source, /maximumDirectSceneCount/u);
  assert.match(source, /mainStack\.isHidden = isSelecting/u);
  assert.match(source, /sceneSelectionView\.isHidden = !isSelecting/u);
  assert.match(source, /frameBeforeSceneSelection/u);
  assert.match(source, /width: min\(max\(current\.width, 980\)/u);
  assert.match(source, /height: min\(max\(current\.height, 420\)/u);
  assert.match(source, /knob-background-v2\.png/u);
  assert.match(source, /hideFromCloseButton/u);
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
  assert.match(source, /sceneSelectionAutoConfirmMilliseconds = 1_200/u);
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

test("native helper has an explicit metadata-only raw HID diagnostic mode", async () => {
  const source = await readFile(new URL("../native/clipboard-controller.swift", import.meta.url), "utf8");
  assert.match(source, /--diagnose-hid/u);
  assert.match(source, /hid_raw_report/u);
  assert.match(source, /bytes\.prefix\(12\)/u);
});

test("clipboard helper path is kept inside the project native bin directory", () => {
  assert.match(defaultClipboardControllerPath(), /native\/bin\/easyinput-clipboard-controller$/u);
});
