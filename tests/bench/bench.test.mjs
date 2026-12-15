import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { mkdtempSync, rmSync, writeFileSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"

const script = fileURLToPath(new URL("bench.py", import.meta.url))
function bench(...args) {
  return execFileSync("python3", [script, ...args], { encoding: "utf8", stdio: "pipe", timeout: 5000 })
}

test("run and soak sample just the requested process", () => {
  for (const mode of ["run", "soak"]) {
    const data = bench(mode, "--pid", String(process.pid), "--samples", "2", "--interval", "0.02")
    const rows = data.trim().split("\n").map(line => JSON.parse(line))
    assert.equal(rows.length, 2)
    assert.equal(rows[0].start_ticks, rows[1].start_ticks)
    assert.ok(rows[1].elapsed_s > rows[0].elapsed_s)
    for (const row of rows) {
      assert.equal(row.pid, process.pid)
      assert.ok(row.cpu_pct >= 0 && row.rss_mib > 0 && row.fds > 0 && row.threads > 0)
      assert.ok(row.child_cpu_pct >= 0)
      assert.ok(row.pss_mib === null || row.pss_mib > 0)
      assert.ok(row.vram_mib === null || row.vram_source)
    }
  }
})

test("compare reports median deltas and drift, keeps unknown VRAM separate from zero", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-bench-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  function report(name, values, vram) {
    const path = join(dir, name)
    writeFileSync(path, values.map((n, i) => JSON.stringify({
      pid: 12, start_ticks: 34, elapsed_s: i + 1, cpu_pct: n, rss_mib: 8,
      pss_mib: null, vram_mib: vram, fds: 7, threads: 2
    })).join("\n"))
    return path
  }
  const a = report("a", [8, 1, 4], null)
  const b = report("b", [6, 8], 0)
  const output = bench("compare", a, b)
  const metric = key => output.split("\n").find(line => line.startsWith(key)).trim().split(/\s+/).slice(1)
  assert.deepEqual(metric("cpu_pct").map(Number), [4, 7, 3, -4, 2])
  assert.deepEqual(metric("vram_mib"), ["n/a", "0.000", "n/a", "n/a", "0.000"])
  assert.deepEqual(metric("child_cpu_pct"), Array(5).fill("n/a"))
  assert.throws(() => bench("compare", a, report("empty", [], null)), /must contain samples/)
})
