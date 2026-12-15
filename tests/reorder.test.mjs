import { test } from "node:test"
import { execFileSync } from "node:child_process"
import { mkdirSync, mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"

test("the optional wake workaround skips only merges onto FALLBACK", () => {
  execFileSync("lua", ["tests/workspace-fallback.lua"], { cwd: new URL("..", import.meta.url) })
})

test("Hyprland renumbering, saved layouts and rollback", t => {
  const state = mkdtempSync(join(tmpdir(), "spacedock-"))
  t.after(() => rmSync(state, { recursive: true, force: true }))
  mkdirSync(join(state, "omarchy/workspace-layouts"), { recursive: true })
  execFileSync("lua", ["tests/reorder.lua"], {
    cwd: new URL("..", import.meta.url),
    env: { ...process.env, SPACEDOCK_TEST_STATE: state }
  })
})
