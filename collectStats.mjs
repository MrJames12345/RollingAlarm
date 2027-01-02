#!/usr/bin/env node
import { spawn } from "node:child_process";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = dirname(fileURLToPath(import.meta.url));
const APP_PATH = resolve(__dirname);
const libScript = resolve(__dirname, "..", "the-good-library", "appScripts", "collectStats.mjs");

const child = spawn(process.execPath, [libScript, APP_PATH, ...process.argv.slice(2)], {
    stdio: "inherit",
    shell: false
});
child.on("error", err => {
    console.error(err.message);
    process.exit(1);
});
child.on("close", code => process.exit(code ?? 0));
