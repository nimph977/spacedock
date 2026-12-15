import { test } from "node:test"
import { execFileSync } from "node:child_process"

test("the optional wake workaround skips only merges onto FALLBACK", () => {
  execFileSync("lua", ["tests/workspace-fallback.lua"], { cwd: new URL("..", import.meta.url) })
})

test("Hyprland renumbering and mode rollback", () => {
  execFileSync("lua", ["tests/reorder.lua"], { cwd: new URL("..", import.meta.url) })
})

test("bounded configuration, stale revisions and workspace layout transactions", () => {
  execFileSync("python3", ["-I", "-S", "-B", "tests/state.py"], { cwd: new URL("..", import.meta.url), timeout: 10000 })
})
