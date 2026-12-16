import { test } from "node:test"
import assert from "node:assert/strict"
import { mkdirSync, mkdtempSync, readFileSync, readdirSync, rmSync, symlinkSync, truncateSync, writeFileSync } from "node:fs"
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

test("wallpaper limits and a stalled decoder leave the theme fallback and cache intact", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-backdrop-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const current = join(dir, ".local/state/omarchy/current")
  const cache = join(dir, "spacedock/backdrop")
  mkdirSync(current, { recursive: true })
  const image = join(current, "background")
  function sample() {
    const result = spawnSync("bash", ["scripts/backdrop.sh", "128", "128"], {
      cwd: root, env: { HOME: dir, XDG_CACHE_HOME: dir, PATH: dir + ":/usr/bin" },
      encoding: "utf8", timeout: 6500
    })
    assert.ifError(result.error)
    assert.equal(result.status, 0, result.stderr)
    return result.stdout
  }
  function wallpaper(width) {
    writeFileSync(image, "P6\n" + width + " 16\n255\n")
    writeFileSync(image, Buffer.alloc(width * 16 * 3, 80), { flag: "a" })
  }
  wallpaper(16)
  assert.equal(sample(), "80 80 80\n")
  const previous = readFileSync(cache, "utf8")
  wallpaper(8193)
  assert.equal(sample(), "")
  assert.equal(readFileSync(cache, "utf8"), previous)

  // Even valid-looking output must be discarded if the decoder hangs and ignores TERM.
  writeFileSync(join(dir, "magick"), `#!/bin/bash
trap '' TERM
printf '1 2 3'
touch "$HOME/started"
exec sleep 10
`, { mode: 0o700 })
  // Skip oversized files before even starting the decoder.
  truncateSync(image, 64 * 1024 * 1024 + 1)
  assert.equal(sample(), "")
  assert.ok(!readdirSync(dir).includes("started"))

  wallpaper(32)
  assert.equal(sample(), "")
  assert.ok(readdirSync(dir).includes("started"))
  assert.equal(readFileSync(cache, "utf8"), previous)
})

const svg = fill => '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32" fill="' + fill + '"/></svg>'

test("failed icon rendering, broken SVGs and symlinks leave the dock cache intact", t => {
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
  for (const data of [svg("red"), svg("blue")]) {
    writeFileSync(join(src, "ok.svg"), data)
    assert.equal(render("test"), 0)
    assert.equal(readFileSync(join(cache, "test/ok.svg"), "utf8"), data)
  }
  for (const broken of ["", "<svg>", "<svg/>", "<html/>", "invalid"]) {
    writeFileSync(join(src, "ok.svg"), broken)
    assert.equal(render("test"), 1)
    assert.equal(readFileSync(join(cache, "test/ok.svg"), "utf8"), svg("blue"))
  }
  writeFileSync(join(src, "ok.svg.tpl"), "unrendered")
  assert.equal(render("test"), 1)
  symlinkSync(join(cache, "test"), join(cache, "link"))
  assert.equal(render("link"), 1)
  assert.equal(readFileSync(join(cache, "test/ok.svg"), "utf8"), svg("blue"))
  assert.deepEqual(readdirSync(cache).sort(), ["link", "test"])
})

test("Papercraft darkens stock Spotify waves only in the dock, respecting user icons", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-papercraft-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const src = join(dir, "icons/papercraft")
  const user = join(dir, ".config/omarchy/icons/papercraft")
  const current = join(dir, ".local/state/omarchy/current")
  for (const path of [src, user, current]) mkdirSync(path, { recursive: true })
  writeFileSync(join(current, "icons.name"), "papercraft\n")
  writeFileSync(join(dir, "omarchy-theme-set-templates"), `#!/bin/bash
for path in "$4"/*.svg.tpl; do name=\${path##*/}; cp "$path" "$3/\${name%.tpl}"; done
`, { mode: 0o700 })
  const paper = svg("{{ icon_paper }}")
  for (const name of ["spotify-client", "omarchy-spotify", "other"])
    writeFileSync(join(src, name + ".svg.tpl"), paper)
  function render(set) {
    const result = spawnSync("bash", ["scripts/icon-set.sh", set], {
      cwd: root, env: { HOME: dir, XDG_CACHE_HOME: dir, OMARCHY_PATH: dir, PATH: dir + ":/usr/bin" }
    })
    assert.equal(result.status, 0, String(result.stderr))
    return name => readFileSync(join(dir, "spacedock/icons", set, name + ".svg"), "utf8")
  }
  for (const set of ["papercraft", "own"]) {
    const svg = render(set)
    for (const name of ["spotify-client", "omarchy-spotify"]) {
      assert.equal(svg(name), paper.replace("{{ icon_paper }}", "#121212"))
      assert.equal(readFileSync(join(src, name + ".svg.tpl"), "utf8"), paper)
    }
    if (set === "papercraft") assert.equal(svg("other"), paper)
  }
  writeFileSync(join(user, "spotify-client.svg"), svg("green"))
  assert.equal(render("papercraft")("spotify-client"), svg("green"))
  assert.throws(() => render("own")("spotify-client"), {code: "ENOENT"})
})

test("an image decode error keeps the front buffer until a valid icon arrives", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-icon-swap-"))
  t.after(() => rmSync(dir, {recursive: true, force: true}))
  writeFileSync(join(dir, "SmoothIcon.qml"), readFileSync(new URL("SmoothIcon.qml", root)))
  writeFileSync(join(dir, "one.svg"), svg("red"))
  writeFileSync(join(dir, "two.svg"), svg("blue"))
  writeFileSync(join(dir, "bad.svg"), "<svg/>")
  writeFileSync(join(dir, "test.qml"), `
import QtQuick
SmoothIcon {
  id: icon
  width: 32
  height: 32
  source: "one.svg"
  property int step: 0
  Timer {
    running: true
    repeat: true
    interval: 10
    onTriggered: {
      var front = icon.children[icon.frontA ? 0 : 1]
      var back = icon.children[icon.frontA ? 1 : 0]
      if (icon.step === 0 && front.status === Image.Ready) {
        icon.step = 1
        icon.source = "bad.svg"
      } else if (icon.step === 1 && (front.status === Image.Error || back.status === Image.Error)) {
        if (front.status !== Image.Ready || !front.source.toString().endsWith("one.svg")) return Qt.exit(2)
        icon.step = 2
        icon.source = "two.svg"
      } else if (icon.step === 2 && front.status === Image.Ready && front.source.toString().endsWith("two.svg")) {
        icon.source = ""
        if (String(front.source) || String(back.source)) return Qt.exit(3)
        Qt.exit(0)
      }
    }
  }
}`)
  const result = spawnSync("/usr/bin/qml6", ["test.qml"], {
    cwd: dir, timeout: 5000, env: { HOME: dir, XDG_RUNTIME_DIR: dir, QT_QPA_PLATFORM: "offscreen" }
  })
  assert.equal(result.status, 0, String(result.stderr))
})
