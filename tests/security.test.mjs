import { test } from "node:test"
import assert from "node:assert/strict"
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, writeFileSync } from "node:fs"
import { spawnSync } from "node:child_process"
import { tmpdir } from "node:os"
import { join } from "node:path"

const root = new URL("../", import.meta.url)
const files = readdirSync(root).filter(name => /\.(qml|js)$/.test(name))
  .map(name => [name, readFileSync(new URL(name, root), "utf8")])

test("display labels (including inline components) cannot interpret markup", () => {
  for (const [file, src] of files) {
    // Look only at the properties of the current Text, never a nested child.
    for (const node of src.matchAll(/\b(?:Text|TextEdit|Label)\s*\{([^{}]*)/g)) {
      const where = file + ":" + src.slice(0, node.index).split("\n").length
      assert.match(node[1], /\btextFormat:\s*Text(?:Edit)?\.PlainText\b/, where)
    }
    assert.doesNotMatch(src, /Text(?:Edit)?\.(?:StyledText|RichText|AutoText|MarkdownText)\b/, file)
  }
})

test("QML passes dynamic arguments as data and never builds code at runtime", () => {
  for (const [file, src] of files) {
    assert.doesNotMatch(src, /\b(?:eval|Function|Qt\.createQmlObject)\s*\(/, file)
    // A shell script literal can span multiple quoted strings. Any file or
    // other input belongs in a separate argv element, after the script.
    for (const match of src.matchAll(/"(?:bash|sh)"\s*,\s*"-[a-z]*c"\s*,/g)) {
      const tail = src.slice(match.index + match[0].length)
      const literal = /^(?:"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*')\s*/
      let rest = tail.trimStart()
      while (literal.test(rest)) {
        rest = rest.replace(literal, "")
        if (!rest.startsWith("+")) break
        rest = rest.slice(1).trimStart()
      }
      assert.ok(literal.test(tail.trimStart()) && /^[,\]]/.test(rest), file + ": " + tail.slice(0, 100))
    }
  }
})

test("failed icon rendering and symlinks leave the dock cache intact", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-icons-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const src = join(dir, "icons/test")
  const cache = join(dir, "spacedock/icons")
  mkdirSync(src, { recursive: true })
  writeFileSync(join(dir, "omarchy-theme-set-templates"), "#!/bin/sh\nexit 0\n", { mode: 0o700 })
  function render(name) {
    return spawnSync("bash", ["scripts/icon-set.sh", name], {
      cwd: root, env: { HOME: dir, XDG_CACHE_HOME: dir, OMARCHY_PATH: dir, PATH: dir + ":/usr/bin" }
    }).status
  }
  for (const data of ["first", "updated"]) {
    writeFileSync(join(src, "ok.svg"), data)
    assert.equal(render("test"), 0)
    assert.equal(readFileSync(join(cache, "test/ok.svg"), "utf8"), data)
  }
  writeFileSync(join(src, "ok.svg.tpl"), "unrendered")
  assert.equal(render("test"), 1)
  symlinkSync(join(cache, "test"), join(cache, "link"))
  assert.equal(render("link"), 1)
  assert.equal(readFileSync(join(cache, "test/ok.svg"), "utf8"), "updated")
  assert.deepEqual(readdirSync(cache).sort(), ["link", "test"])
})
