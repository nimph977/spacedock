import { test } from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs"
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
      assert.ok(row.cpu_s >= 0 && row.child_cpu_s >= 0)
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
  assert.deepEqual(metric("child_cpu_s"), Array(3).fill("n/a"))
  assert.throws(() => bench("compare", a, report("empty", [], null)), /must contain samples/)
})

test("compare accounts for short-lived children and weights interval CPU by time", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-bench-"))
  t.after(() => rmSync(dir, {recursive: true, force: true}))
  function report(name, rows) {
    const path = join(dir, name)
    writeFileSync(path, rows.map(row => JSON.stringify({pid: 12, start_ticks: 34, ...row})).join("\n"))
    return path
  }
  const a = report("a", [{elapsed_s: 1, cpu_pct: 100, child_cpu_pct: 0},
    {elapsed_s: 10, cpu_pct: 0, child_cpu_pct: 0}])
  const b = report("b", Array.from({length: 10}, (_, i) => ({
    elapsed_s: i + 1, cpu_pct: 1, cpu_s: 0.01, child_cpu_pct: [2, 4, 7].includes(i) ? 10 : 0
  })))
  const output = bench("compare", a, b)
  const metric = key => output.split("\n").find(line => line.startsWith(key)).trim().split(/\s+/).slice(1).map(Number)
  assert.deepEqual(metric("child_cpu_pct"), [0, 0, 0, 0, 0])
  assert.deepEqual(metric("child_cpu_s"), [0, 0.3, 0.3])
  assert.deepEqual(metric("child_cpu_avg%"), [0, 3, 3])
  assert.deepEqual(metric("cpu_s"), [1, 0.1, -0.9])
  assert.deepEqual(metric("cpu_avg%"), [10, 1, -9])
  assert.throws(() => bench("compare", b, report("invalid", [{elapsed_s: 0}])), /must increase/)
})

test("isolated comparisons flag separated ranges, reject mixed workloads and keep the baseline read-only", t => {
  const dir = mkdtempSync(join(tmpdir(), "sd-compare-"))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const scenario = fileURLToPath(new URL("scenario.py", import.meta.url))
  const baseline = fileURLToPath(new URL("baseline.json", import.meta.url))
  const compare = (...args) => execFileSync("python3", [scenario, "compare", ...args],
    { encoding: "utf8", stdio: "pipe", timeout: 5000 })
  const raw = readFileSync(baseline, "utf8")
  const data = JSON.parse(raw)
  assert.ok(data.runs.length >= 3)
  assert.match(compare(baseline, "--check"), /idle_private_mib\s+\S+\s+\S+\s+\+0\.000/)
  function fixture(name, numbers) {
    const path = join(dir, name)
    const runs = numbers.map(open_p50_ms => ({ ...data.runs[0], open_p50_ms }))
    writeFileSync(path, JSON.stringify({ ...data, runs }))
    return path
  }
  const a = fixture("a", [10, 11, 12])
  const b = fixture("b", [13, 14, 18])
  assert.match(compare(a, b), /open_p50_ms\s+11\.000\s+14\.000\s+\+3\.000\s+higher/)
  assert.throws(() => compare(a, b, "--check"), { status: 1 })
  assert.match(compare(b, a, "--check"), /open_p50_ms.*lower/)
  assert.doesNotThrow(() => compare(a, fixture("overlap", [12, 12, 99]), "--check"))
  assert.throws(() => compare(a, fixture("short", [13]), "--check"), /three with --check/)
  data.machine.cpu = "other"
  assert.throws(() => compare(a, fixture("other", [10, 11, 12]), "--check"), /matching hardware/)
  data.batches++
  assert.throws(() => compare(a, fixture("mixed", [12]), "--check"), /batch count/)
  assert.equal(readFileSync(baseline, "utf8"), raw)
})

test("cache probe samples the same Qt resolver from zero to 50,000 window classes", t => {
  if (!existsSync("/usr/bin/quickshell") || !existsSync("/usr/bin/pacman"))
    return t.skip("requires Quickshell and pacman")
  const scenario = fileURLToPath(new URL("scenario.py", import.meta.url))
  const report = JSON.parse(execFileSync("python3", [scenario, "cache"], { timeout: 25000 }))
  assert.equal(report.scenario, "cache-v1")
  assert.deepEqual(report.samples.map(row => row.classes), [0, 10000, 20000, 30000, 40000, 50000])
  assert.equal(report.samples[0].cpu_ms, 0)
  for (const [i, row] of report.samples.entries()) {
    assert.ok(row.private_mib > 0)
    if (i) assert.ok(row.cpu_ms >= report.samples[i - 1].cpu_ms)
  }
})
