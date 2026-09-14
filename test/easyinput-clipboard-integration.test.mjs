import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";

const contractUrl = new URL("../config/easyinput-clipboard-integration.json", import.meta.url);

test("production clipboard input uses EasyInput HID and preserves normal key actions", async () => {
  const contract = JSON.parse(await readFile(contractUrl, "utf8"));
  assert.equal(contract.input.transport, "easyinput-app-command-hid");
  assert.equal(contract.input.allowGlobalKeyboardEventFallback, false);
  assert.equal(contract.input.modeToggle.key, "S7");
  assert.equal(contract.input.modeToggle.holdMilliseconds, 3000);
  assert.equal(contract.input.reportId, "0x11");
  assert.equal(contract.input.commandKind, "0x06");
  assert.deepEqual(contract.input.slots, ["S1", "S2", "S3", "S4", "S5", "S6", "S7", "S8"]);
  assert.deepEqual(contract.host.overlay.hardwareLayout, [
    ["dial", "S8", "S7", "S6", "S5"],
    ["dial", "S4", "S3", "S2", "S1"],
  ]);
  assert.equal(contract.input.preserveOriginalActionsOutsideMode, true);
  assert.equal(contract.host.owner, "EasyInput Clipboard.app");
  assert.equal(contract.host.nativeHidListener, true);
  assert.equal(contract.host.overlay.draggable, true);
  assert.equal(contract.host.overlay.persistsPosition, true);
  assert.equal(contract.host.overlay.resizable, true);
  assert.equal(contract.host.overlay.persistsSize, true);
  assert.deepEqual(contract.host.overlay.minimumSize, { width: 640, height: 300 });
  assert.equal(contract.host.overlay.exitReminder.durationMilliseconds, 1200);
  assert.equal(contract.host.overlay.exitReminder.clearsSlotsBeforeDisplay, true);
  assert.equal(contract.host.sceneSelector.directSceneLimit, 8);
  assert.equal(contract.host.sceneSelector.fixedSceneLimit, 7);
  assert.equal(contract.host.sceneSelector.defaultSceneId, "transient-default");
  assert.equal(contract.host.sceneSelector.resetToDefaultOnModeEntry, true);
  assert.equal(contract.host.sceneSelector.entry, "dial-press");
  assert.equal(contract.host.sceneSelector.rotation, "dial-signed-detent-delta");
  assert.equal(contract.host.sceneSelector.autoConfirmMilliseconds, 1200);
  assert.equal(contract.host.sceneSelector.pressConfirms, true);
  assert.equal(contract.host.sceneSelector.ignoreSlotsWhileSelecting, true);
  assert.equal(contract.host.sceneSelector.fixedSceneSlotBehavior, "paste-repeatedly");
  assert.deepEqual(contract.host.sceneSelector.fixedContent.types, ["text", "url"]);
  assert.equal(contract.host.sceneSelector.fixedContent.persistence, "macos-keychain");
  assert.equal(contract.host.sceneSelector.firmwareEvents.dialPressed.eventType, "0x03");
  assert.equal(contract.host.sceneSelector.firmwareEvents.dialRotated.eventType, "0x04");
});

test("production firmware delivery reuses the guarded EasyInput updater", async () => {
  const contract = JSON.parse(await readFile(contractUrl, "utf8"));
  assert.equal(contract.firmwareUpdate.owner, "EasyInput.app");
  assert.equal(contract.firmwareUpdate.useEmbeddedFlasher, true);
  assert.equal(contract.firmwareUpdate.allowIndependentEspIdfSetup, false);
  assert.equal(contract.firmwareUpdate.allowDirectProductionFlash, false);
  assert.ok(contract.firmwareUpdate.prewriteGates.includes("device-mac-confirmation"));
  assert.ok(contract.firmwareUpdate.phases.includes("verifying_preserved_data"));
  assert.equal(contract.firmwareUpdate.retainSafeCheckpointOnCancel, true);
});

test("reports avoid clipboard content and redundant full scans", async () => {
  const contract = JSON.parse(await readFile(contractUrl, "utf8"));
  assert.equal(contract.report.includeClipboardContents, false);
  assert.equal(contract.report.retryPolicy, "one-idempotent-frame-only");
  assert.equal(contract.report.noRepeatedFullDeviceScan, true);
  assert.ok(contract.report.requiredFields.includes("deviceMac"));
  assert.ok(contract.report.requiredFields.includes("imageSha256"));
});
