import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"

const src = readFileSync(new URL("../DockFit.js", import.meta.url), "utf8").replace(".pragma library", "")
const module = { exports: {} }
new Function("module", src)(module)
const Fit = module.exports

function group(key, count, options = {}) {
  return { key, count, digits: key.length * 0.7, pins: 0, folded: false, visit: -1,
    extra: ["shelf", "tailnet"].includes(key), ...options }
}

function input(available, options = {}) {
  return {
    available, size: 36, scale: 1, md: 6, sm: 4, xs: 3, hot: "",
    button: false, trash: false, folders: 0, drives: 0,
    sections: [group("1", 4, { active: true, pins: 2 }), group("2", 3)],
    shelf: group("shelf", 0), tailnet: group("tailnet", 0),
    ...options
  }
}

test("unconstrained geometry includes every gap, separator, label and stack", () => {
  const p = Fit.plan(input(4000, {
    button: true, folders: 2, drives: 2, trash: true, shelf: group("shelf", 2),
    tailnet: group("tailnet", 3, { folded: true })
  }))
  const row = n => n * 48 + (n - 1) * 6
  const sections = (20 + 8) * 2 + row(4) + 4 + row(3) + 3
  const strip = [48, 1, row(2), 1, sections, 1, 48, 48, 1, 48, 1, 48, 48, 1, 48]
  assert.equal(p.width, 8 + strip.reduce((a, b) => a + b) + (strip.length - 1) * 4)
  assert.equal(p.level, 0)
  assert.deepEqual(p.ids, ["1", "2"])
  assert.equal(Fit.stackWidth(36, 4, 3), 60)
  assert.equal(Fit.stackWidth(36, 4, 12), Fit.stackWidth(36, 4, 3))
})

function densityInput(density, options = {}) {
  const i = input(2000, options)
  const spacing = Fit.spacing(density, i.sm, i.md)
  return { ...i, compact: spacing.compact, md: spacing.inset, sm: spacing.gap }
}

test("compact matches Omarchy's icon pitch before space runs out", () => {
  const loose = Fit.plan(densityInput("relaxed"))
  const compact = Fit.plan(densityInput("compact"))
  assert.equal(compact.size, loose.size)
  assert.equal(compact.slot, 48)
  assert.equal(compact.iconGap, 0)
  assert.equal(Fit.rowWidth(compact, 3), 144)
  assert.ok(compact.width < loose.width && compact.gap < loose.gap)
})

test("extra compact trims slots and all four edges without shrinking the artwork", () => {
  for (const size of [24, 36, 64]) {
    const compact = Fit.plan(densityInput("compact", {size}))
    const dense = Fit.plan(densityInput("dense", {size}))
    assert.equal(dense.size, size)
    assert.equal(dense.iconGap, 0)
    assert.equal(dense.slot, size + 8)
    assert.equal(dense.gap, 1)
    assert.ok(dense.width < compact.width)
    assert.ok(dense.slot + 2 * dense.gap < compact.slot + 2 * compact.gap)
    assert.equal(Fit.rowWidth(dense, 3), 3 * (size + 8))
  }
})

test("spacing, idle folds, smaller icons, then overflow, in order", () => {
  const full = Fit.plan(input(2000))
  const tight = Fit.plan(input(full.width - 1))
  assert.ok(tight.iconGap < 6)
  assert.equal(tight.rows["2"].folded, false)
  const folded = Fit.plan(input(320))
  assert.equal(folded.rows["2"].folded, true)
  assert.equal(folded.size, 36)
  const smaller = Fit.plan(input(230))
  assert.equal(smaller.rows["1"].folded, false)
  assert.ok(smaller.size >= 24 && smaller.size < 36)
  assert.equal(smaller.overflow, false)
  const less = Fit.plan(input(152))
  assert.equal(less.size, 24)
  assert.ok(less.overflow)
  assert.ok(less.rows["1"].count > 0 && less.rows["1"].count < 4)
  assert.deepEqual(less.ids, ["1", "2"])
})

test("fold animations reserve the full row width even at normal spacing", () => {
  const i = input(2000, {
    sections: [group("1", 3, { folded: true, pins: 2 })],
    shelf: group("shelf", 3, { folded: true }),
    tailnet: group("tailnet", 4, { folded: true })
  })
  const p = Fit.plan(i)
  const full = p.width + Fit.rowWidth(p, 3, 2) - Fit.stackWidth(p.size, i.sm, 3)
    + Fit.rowWidth(p, 3) - Math.max(p.slot, Fit.stackWidth(p.size, i.sm, 3))
    + Fit.rowWidth(p, 4) - p.slot
  for (const available of [full, full - 1]) {
    const state = { ...i, available }
    const plan = Fit.plan(state)
    assert.equal(plan.level, 0)
    assert.equal(Fit.animationFits(state, plan), available === full)
  }
})

test("hover can reopen a forced fold without dropping earlier numbers or folding the active row", () => {
  const sections = [group("1", 4, { active: true }), group("2", 4, { visit: 0 }), group("3", 4, { visit: 1 })]
  const p = Fit.plan(input(355, { hot: "3", sections }))
  assert.equal(p.rows["2"].folded, true)
  for (const k of ["1", "3"]) {
    assert.equal(p.rows[k].folded, false)
    assert.equal(p.rows[k].count, 4)
  }
  assert.equal(p.overflow, false)
  const narrow = Fit.plan(input(160, { hot: "3", sections }))
  assert.deepEqual(narrow.ids, ["1", "2", "3"])
  assert.ok(narrow.rows["3"].count > 0 && narrow.rows["1"].count > 0)
})

test("hysteresis relaxes with headroom and never reuses a stale cut", () => {
  const full = Fit.plan(input(2000))
  const tight = Fit.plan(input(full.width - 1))
  assert.equal(Fit.plan(input(full.width + 2), tight).level, tight.level)
  assert.equal(Fit.plan(input(full.width + 8), tight).level, 0)
  const groups = Array.from({ length: 20 }, (_, i) => group(String(i + 1), 0))
  const before = Fit.plan(input(100, { sections: groups }))
  const after = Fit.plan(input(100, { sections: groups.map(s => ({ ...s, active: s.key === "20" })), hot: "19" }), before)
  assert.deepEqual(after.ids, ["19", "20"])
  assert.equal(Fit.hidden(input(100, { sections: groups }), after).length, 18)
})

test("overflow does not move an app back and forth at the threshold", () => {
  const many = { sections: [group("1", 40, { active: true })] }
  const first = Fit.plan(input(200, many))
  const edge = first.width + first.slot
  assert.equal(Fit.plan(input(edge, many), first).rows["1"].count, first.rows["1"].count)
  assert.equal(Fit.plan(input(edge + 8, many), first).rows["1"].count, first.rows["1"].count + 1)
})

test("every hidden app, number, folder, drive, device and control is reachable exactly once", () => {
  for (const scale of [0.85, 1, 1.5, 2]) {
    let prev
    for (let w = 1; w <= 3800; w += 17) {
      const i = input(w, {
        scale, size: Math.round(50 * scale), md: Math.round(7 * scale), sm: Math.round(4 * scale),
        button: true, folders: 6, drives: 5, trash: true, hot: "tailnet",
        sections: Array.from({ length: 12 }, (_, n) =>
          group(String(n + 1), n, { pins: n >> 1, active: n === 7, folded: n === 3 })),
        shelf: group("shelf", 11), tailnet: group("tailnet", 9, { visit: 0 })
      })
      const p = Fit.plan(i, prev)
      prev = p
      assert.ok(p.width <= w && p.width >= 0, `width ${p.width} at ${w} scale ${scale}`)
      assert.ok(p.size >= Math.round(24 * scale))
      const hidden = Fit.hidden(i, p)
      assert.equal(p.overflow, !!hidden.length)
      assert.equal(new Set(hidden.map(e => JSON.stringify(e))).size, hidden.length)
      assert.equal(hidden.filter(e => e.kind === "workspace").length + p.ids.length, i.sections.length)
      for (const g of i.sections.concat(i.shelf, i.tailnet)) {
        const hiddenItems = hidden.filter(e => e.key === g.key && e.index !== undefined)
        assert.equal(p.rows[g.key].count + hiddenItems.length, g.count)
        assert.ok(hiddenItems.every((e, n) => e.index === p.rows[g.key].count + n))
      }
      for (const [kind, field] of [["button", "button"], ["trash", "trash"], ["folder", "folders"], ["drive", "drives"]])
        assert.equal(hidden.filter(e => e.kind === kind).length + Number(p[field]), Number(i[field]))
    }
  }
})
