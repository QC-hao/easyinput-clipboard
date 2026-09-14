import { spawn } from "node:child_process";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const OPERATIONS = new Map([
  ["status", "--check"],
  ["permission", "--request-permission"],
  ["discover", "--discover-keys"],
  ["run", "--run"],
  ["hid", "--run-hid"],
  ["demo", "--demo"],
  ["self-test", "--self-test"],
]);

export function defaultClipboardControllerPath() {
  const sourceDirectory = dirname(fileURLToPath(import.meta.url));
  return join(sourceDirectory, "..", "native", "bin", "easyinput-clipboard-controller");
}

export function buildClipboardControllerArgs({
  operation = "status",
  keyMapPath = null,
  holdMilliseconds = 3_000,
} = {}) {
  const nativeOperation = OPERATIONS.get(operation);
  if (!nativeOperation) {
    throw new Error(`clipboard operation must be one of: ${[...OPERATIONS.keys()].join(", ")}`);
  }
  if (!Number.isInteger(holdMilliseconds) || holdMilliseconds < 500 || holdMilliseconds > 10_000) {
    throw new Error("clipboard hold milliseconds must be an integer between 500 and 10000");
  }
  if (operation === "run" && !keyMapPath) {
    throw new Error("clipboard run requires --key-map <path>; use clipboard discover first");
  }

  const args = [nativeOperation];
  if (keyMapPath) args.push("--key-map", resolve(keyMapPath));
  if (operation === "run" || operation === "discover") {
    args.push("--hold-ms", String(holdMilliseconds));
  }
  return args;
}

export async function runClipboardController({
  operation = "status",
  keyMapPath = null,
  holdMilliseconds = 3_000,
  executablePath = defaultClipboardControllerPath(),
  platform = process.platform,
  spawnImpl = spawn,
} = {}) {
  if (platform !== "darwin") return { state: "unsupported", exitCode: null };
  const args = buildClipboardControllerArgs({ operation, keyMapPath, holdMilliseconds });
  const child = spawnImpl(executablePath, args, { stdio: "inherit" });
  return new Promise((resolvePromise, reject) => {
    child.once("error", (error) => {
      if (error?.code === "ENOENT") {
        resolvePromise({ state: "helper_missing", exitCode: null });
        return;
      }
      reject(error);
    });
    child.once("exit", (code, signal) => {
      resolvePromise({
        state: code === 0 ? "finished" : "failed",
        exitCode: code,
        signal: signal ?? null,
      });
    });
  });
}
