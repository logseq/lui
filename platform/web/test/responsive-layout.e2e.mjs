import assert from "node:assert/strict"
import { once } from "node:events"
import http from "node:http"
import test, { after, before } from "node:test"

import { createStaticServer } from "../../../tooling/serve_web.mjs"
import { createPlaywrightSession } from "./playwright-session.mjs"

const build = process.env.LUI_TEST_BUILD_DIR ?? "_build"
let server, origin, session, page

function createBuildServer(root) {
  const staticServer = createStaticServer(root)
  const handler = staticServer.listeners("request")[0]
  return http.createServer((request, response) => {
    if (request.url?.startsWith("/_build/"))
      request.url = `/${build}${request.url.slice("/_build".length)}`
    handler(request, response)
  })
}

before(async () => {
  session = await createPlaywrightSession()
  page = session.page
  server = createBuildServer(new URL("../../../", import.meta.url).pathname)
  server.listen(0, "127.0.0.1")
  await once(server, "listening")
  origin = `http://127.0.0.1:${server.address().port}`
})
after(async () => {
  if (session) await session.close()
  if (server?.listening) {
    const closed = once(server, "close")
    server.close()
    await closed
  }
})

async function openFixture(width = 600, height = 500) {
  await page.setViewportSize({ width, height })
  await page.goto(`${origin}/platform/web/test/fixtures/responsive-layout-regression.html`)
  await page.waitForFunction(() => window.responsiveFixture)
}
const near = (actual, expected, message) => assert.ok(Math.abs(actual - expected) < 0.51, `${message}: expected ${expected}, got ${actual}`)
const settle = () => page.evaluate(() => window.responsiveFixture.settle())
const measure = ids => page.evaluate(ids => window.responsiveFixture.measure(ids), ids)
const tracks = value => value.split(" ").filter(Boolean).map(Number.parseFloat)

test("adaptive columns use adjacent thresholds, preserve empty slots, and stay unary when unbounded", async () => {
  await openFixture()
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const fixture = f.node("column", f.root)
    const grid = f.node("grid", fixture, [
      ["width", "int", 500], ["gap", "int", 20], ["grid-template-columns", "string", "adaptive(240)"],
    ])
    const items = [0, 1, 2].map(() => f.box(grid, [["height", "int", 20]]))
    f.flush()
    return { fixture, grid, items }
  })
  await settle()
  let rects = await measure(ids.items)
  near(rects[ids.items[0]].width, 240, "first adaptive track")
  near(rects[ids.items[1]].width, 240, "second adaptive track")
  near(rects[ids.items[1]].x - rects[ids.items[0]].right, 20, "adaptive gap")
  near(rects[ids.items[2]].width, 240, "partial final row keeps track width")
  assert.ok(rects[ids.items[2]].y > rects[ids.items[0]].bottom, "third item wraps to the second row")

  await page.evaluate(({ grid }) => {
    const f = window.responsiveFixture
    f.prop(grid, "width", "int", 499)
    f.flush()
  }, { grid: ids.grid })
  await settle()
  rects = await measure(ids.items)
  near(rects[ids.items[0]].width, 499, "below threshold uses one column")
  assert.ok(rects[ids.items[1]].y > rects[ids.items[0]].bottom, "single column stacks items")

  await page.evaluate(({ grid }) => {
    const f = window.responsiveFixture
    f.prop(grid, "width", "int", 500)
    f.flush()
  }, { grid: ids.grid })
  await settle()
  rects = await measure(ids.items)
  near(rects[ids.items[0]].width, 240, "inclusive threshold restores two columns")

  const unbounded = await page.evaluate(({ fixture }) => {
    const f = window.responsiveFixture
    const row = f.node("row", fixture, [["width", "int", 500]])
    const grid = f.node("grid", row, [["gap", "int", 10], ["grid-template-columns", "string", "adaptive(80)"]])
    const items = [0, 1].map(() => f.box(grid, [["width", "int", 100], ["height", "int", 20]]))
    f.flush()
    return { row, grid, items }
  }, { fixture: ids.fixture })
  await settle()
  rects = await measure(unbounded.items)
  assert.ok(rects[unbounded.items[1]].y > rects[unbounded.items[0]].bottom, "unbounded width uses one column")
  await page.evaluate(({ grid }) => {
    const f = window.responsiveFixture
    f.prop(grid, "width", "string", "100%")
    f.prop(grid, "grid-template-columns", "string", "adaptive(240)")
    f.flush()
  }, unbounded)
  await settle()
  rects = await measure(unbounded.items)
  assert.equal(rects[unbounded.items[1]].y, rects[unbounded.items[0]].y, "full width follows the bounded row")
  await page.evaluate(({ fixture }) => {
    const f = window.responsiveFixture
    f.drop(fixture)
    f.flush()
  }, { fixture: ids.fixture })
})

test("explicit tracks, row spans, intersecting spans, and clamping follow the grid contract", async () => {
  await openFixture()
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const fixture = f.node("column", f.root)
    const mixed = f.node("grid", fixture, [
      ["width", "int", 500], ["gap", "int", 10],
      ["grid-template-columns", "string", "120px auto 1fr 2fr"],
    ])
    const mixedItems = [10, 70, 200, 10].map(width => f.box(mixed, [["width", "int", width], ["height", "int", 20]]))
    const rows = f.node("grid", fixture, [
      ["width", "int", 300], ["height", "int", 260], ["gap", "int", 10],
      ["grid-template-columns", "string", "1fr"], ["grid-template-rows", "string", "40px auto 1fr"],
    ])
    const rowItems = [20, 30, 20].map(height => f.box(rows, [["height", "int", height]]))
    const spans = f.node("grid", fixture, [
      ["width", "int", 620], ["gap", "int", 10],
      ["grid-template-columns", "string", "1fr 1fr 1fr"], ["grid-template-rows", "string", "40px 50px"],
    ])
    const a = f.box(spans, [["grid-column-span", "int", 2], ["grid-row-span", "int", 2]])
    const b = f.box(spans, [])
    const c = f.box(spans, [["grid-column-span", "int", 2]])
    const d = f.box(spans, [["grid-column-span", "int", 5]])
    f.flush()
    return { fixture, mixed, mixedItems, rows, rowItems, spans, a, b, c, d }
  })
  await settle()
  const measured = await measure([ids.mixed, ids.rows, ids.a, ids.b, ids.c, ids.d])
  const columns = tracks(measured[ids.mixed].gridTemplateColumns)
  assert.equal(columns.length, 4)
  for (const [index, expected] of [120, 70, 280 / 3, 560 / 3].entries())
    near(columns[index], expected, `mixed column ${index}`)
  const rowTracks = tracks(measured[ids.rows].gridTemplateRows)
  assert.equal(rowTracks.length, 3)
  for (const [index, expected] of [40, 30, 170].entries())
    near(rowTracks[index], expected, `mixed row ${index}`)
  near(measured[ids.a].width, 410, "column span includes the intervening gap")
  near(measured[ids.a].height, 100, "row span includes the intervening gap")
  const overlap = (a, b) => a.x < b.right && b.x < a.right && a.y < b.bottom && b.y < a.bottom
  assert.equal(overlap(measured[ids.a], measured[ids.c]), false, "auto placement skips occupied span cells")
  near(measured[ids.d].width, 620, "oversized column span clamps to the grid")
  const spanGrid = await measure([ids.spans])
  assert.equal(tracks(spanGrid[ids.spans].gridTemplateColumns).length, 3, "clamping does not create implicit columns")
  await page.evaluate(({ fixture }) => {
    const f = window.responsiveFixture
    f.drop(fixture)
    f.flush()
  }, { fixture: ids.fixture })
})

test("flex layout uses zero basis, wrapping order, weighted shrink, and minimum freezing", async () => {
  await openFixture()
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const fixture = f.node("column", f.root)
    const growRow = f.node("row", fixture, [["width", "int", 500], ["gap", "int", 10], ["flex-layout", "bool", true]])
    const growA = f.box(growRow, [["width", "int", 100], ["flex-basis", "int", 0], ["grow", "float", 1]])
    const growB = f.box(growRow, [["width", "int", 300], ["flex-basis", "int", 0], ["grow", "float", 2]])
    const wrapRow = f.node("row", fixture, [["width", "int", 260], ["gap", "int", 10], ["flex-layout", "bool", true], ["flex-wrap", "string", "wrap"]])
    const wrapItems = [0, 1, 2].map(() => f.box(wrapRow, [["flex-basis", "int", 120], ["grow", "float", 1], ["height", "int", 20]]))
    const shrinkRow = f.node("row", fixture, [["width", "int", 120], ["flex-layout", "bool", true]])
    const shrinkA = f.box(shrinkRow, [["flex-basis", "int", 200], ["shrink", "float", 2], ["min-width", "int", 100], ["height", "int", 20]])
    const shrinkB = f.box(shrinkRow, [["flex-basis", "int", 100], ["shrink", "float", 1], ["height", "int", 20]])
    f.flush()
    return { fixture, growRow, growA, growB, wrapRow, wrapItems, shrinkA, shrinkB }
  })
  await settle()
  const measured = await measure([ids.growRow, ids.growA, ids.growB, ...ids.wrapItems, ids.shrinkA, ids.shrinkB])
  assert.equal(measured[ids.growRow].dataFlexLayout, "")
  near(measured[ids.growA].width, 490 / 3, "zero basis grow one")
  near(measured[ids.growB].width, 980 / 3, "zero basis grow two")
  near(measured[ids.wrapItems[0]].width, 125, "wrapped first line grow")
  near(measured[ids.wrapItems[1]].width, 125, "wrapped second item grow")
  near(measured[ids.wrapItems[2]].width, 260, "final wrapped line grow")
  assert.equal(measured[ids.wrapItems[0]].y, measured[ids.wrapItems[1]].y, "first two items share a line")
  assert.ok(measured[ids.wrapItems[2]].y > measured[ids.wrapItems[0]].bottom, "third item wraps in logical order")
  near(measured[ids.shrinkA].width, 100, "shrink freezes at minimum width")
  near(measured[ids.shrinkB].width, 20, "remaining deficit redistributes after freezing")
  await page.evaluate(({ fixture }) => {
    const f = window.responsiveFixture
    f.drop(fixture)
    f.flush()
  }, { fixture: ids.fixture })
})

test("row container queries switch direction at inclusive thresholds without losing RTL order", async () => {
  await openFixture(500, 500)
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const row = f.node("row", f.root, [["gap", "int", 10], ["container-query", "string", "480:0:column,520:0:row"]])
    const first = f.box(row, [["width", "int", 20], ["height", "int", 20]])
    const second = f.box(row, [["width", "int", 20], ["height", "int", 20]])
    f.flush()
    return { row, first, second }
  })
  const direction = async () => (await measure([ids.row]))[ids.row].flexDirection
  await settle()
  assert.equal(await direction(), "column")
  for (const [width, expected] of [[519, "column"], [520, "row"], [479, "row"], [480, "column"]]) {
    await page.setViewportSize({ width, height: 500 })
    await settle()
    assert.equal(await direction(), expected, `viewport ${width}`)
  }
  await page.setViewportSize({ width: 520, height: 500 })
  await page.evaluate(() => { document.documentElement.dir = "rtl" })
  await settle()
  const measured = await measure([ids.first, ids.second])
  assert.equal((await measure([ids.row]))[ids.row].flexDirection, "row")
  assert.ok(measured[ids.first].x > measured[ids.second].x, "row direction remains logical in RTL")
  await page.evaluate(() => { document.documentElement.dir = "" })
  await page.evaluate(({ row }) => {
    const f = window.responsiveFixture
    f.remove(row, "container-query")
    f.flush()
  }, { row: ids.row })
  await settle()
  assert.equal(await direction(), "row", "removing the query restores the authored row direction")
  await page.evaluate(({ row }) => {
    const f = window.responsiveFixture
    f.drop(row)
    f.flush()
  }, { row: ids.row })
})

test("grid queries override templates, removal restores fallbacks, unbounded width cannot match, and children are retained", async () => {
  await openFixture(500, 500)
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const grid = f.node("grid", f.root, [
      ["columns", "int", 4], ["gap", "int", 10],
      ["grid-template-columns", "string", "120px 1fr"],
      ["container-query", "string", "520:0:3"],
    ])
    const input = f.input(grid, [["grid-column-span", "int", 2]])
    const trailing = f.box(grid, [])
    const hostRow = f.node("row", f.root, [["width", "int", 400]])
    const unbounded = f.node("grid", hostRow, [
      ["gap", "int", 10], ["grid-template-columns", "string", "100px 100px"],
      ["container-query", "string", "100:0:3"],
    ])
    const unboundedItems = [0, 1].map(() => f.box(unbounded, [["height", "int", 20]]))
    f.flush()
    return { grid, input, trailing, hostRow, unbounded, unboundedItems }
  })
  await settle()
  let measured = await measure([ids.grid, ids.input, ids.trailing, ids.unbounded])
  assert.equal(tracks(measured[ids.grid].gridTemplateColumns).length, 2, "template wins over the legacy count")
  assert.equal(tracks(measured[ids.unbounded].gridTemplateColumns).length, 2, "content-sized grid cannot satisfy a positive query")
  const inputElement = await page.evaluateHandle(({ input }) => {
    const element = window.responsiveFixture.element(input)
    element.value = "Retained café 中文 😀"
    element.focus()
    return element
  }, { input: ids.input })
  assert.equal(await page.evaluate(element => document.activeElement === element, inputElement), true)

  await page.setViewportSize({ width: 520, height: 500 })
  await settle()
  measured = await measure([ids.grid, ids.input])
  assert.equal(tracks(measured[ids.grid].gridTemplateColumns).length, 3, "matching query overrides the template")
  assert.equal(await page.evaluate(element => element.isConnected && element.value === "Retained café 中文 😀" && document.activeElement === element, inputElement), true)

  await page.evaluate(({ grid }) => {
    const f = window.responsiveFixture
    f.remove(grid, "container-query")
    f.flush()
  }, { grid: ids.grid })
  await settle()
  measured = await measure([ids.grid])
  assert.equal(tracks(measured[ids.grid].gridTemplateColumns).length, 2, "removing the query restores the template")
  await page.evaluate(({ grid }) => {
    const f = window.responsiveFixture
    f.remove(grid, "grid-template-columns")
    f.flush()
  }, { grid: ids.grid })
  await settle()
  measured = await measure([ids.grid])
  assert.equal(tracks(measured[ids.grid].gridTemplateColumns).length, 4, "removing the template restores the legacy count")
  await page.evaluate(({ grid, hostRow }) => {
    const f = window.responsiveFixture
    f.drop(grid)
    f.drop(hostRow)
    f.flush()
  }, { grid: ids.grid, hostRow: ids.hostRow })
})

for (const useClasses of [false, true]) {
  const syntax = useClasses ? "class and classList" : "responsive"
  test(`plugin rules preserve child identity on a named pane resize with ${syntax}`, () => checkPluginResize(useClasses))
}

async function checkPluginResize(useClasses) {
  if (useClasses) await page.emulateMedia({colorScheme: "light"})
  await openFixture(900, 600)
  const errors = []
  const onError = error => errors.push(error.message)
  page.on("pageerror", onError)
  try {
    await page.evaluate(async useClasses => {
      const Web = await import("lui.web.dom/shell/lui_web.js")
      const App = await import("lui/lui_app.js")
      const View = await import("lui/lui_json_view.js")
      const list = items => items.reduceRight((tl, hd) => ({hd, tl}), 0)
      function json(value) {
        if (Array.isArray(value)) return {TAG: 3, _0: list(value.map(json))}
        if (typeof value === "object")
          return {TAG: 4, _0: list(Object.entries(value).map(([key, val]) => [key, json(val)]))}
        return {TAG: {boolean: 0, number: 1, string: 2}[typeof value], _0: value}
      }
      const config = {
        kind: "column", "container-name": "pane", height: 240,
        children: [{
          kind: "column", gap: 4, "style-class": "tools",
          responsive: [{container: "pane", "min-width": 480, "min-ratio": 2,
            set: {direction: "row", gap: 16, padding: 8, "flex-wrap": "wrap"}}],
          children: [
            {kind: "text", value: "Save", "style-class": "caption",
             responsive: [{"max-width": 479, set: {show: false}},
                          {"min-width": 480, set: {order: 1, "font-size": "20px"}}]},
            {kind: "input", "style-class": "editor"}
          ]
        }]
      }
      if (useClasses) {
        delete config["container-name"]
        config.class = "@container/pane p-4 items-start"
        const tools = config.children[0]
        delete tools.gap
        delete tools.responsive
        tools.class = "w-full flex flex-col gap-1 @md/pane:flex-row @md/pane:p-2 @md/pane:flex-wrap"
        tools.classList = {"@md/pane:gap-4": true, "gap-8!": false}
        const caption = tools.children[0]
        delete caption.responsive
        caption.class = "@max-md:hidden @md:order-1 @md:text-xl"
        config.children.push({
          kind: "grid", "style-class": "fallback", class: "w-full grid-cols-1",
          "container-query": "448:0:3",
          children: ["One", "Two", "Three"].map(value => ({kind: "text", value}))
        }, {
          kind: "grid", "style-class": "cards",
          class: "grid grid-cols-1 @md/pane:grid-cols-[80px_1fr] bg-blue-500/50 dark:md:@md/pane:bg-black",
          children: [{kind: "text", value: "First"}, {kind: "text", value: "Second"}]
        })
      }
      const tree = json(config)
      const host = document.querySelector("#host")
      host.replaceChildren()
      const renderer = Web.create(undefined, undefined, host)
      const app = App.create(undefined, undefined, Web.backend(renderer), 0,
        (model, _action) => model, (_ctx, _model, _send) => View.render(() => {}, tree))
      Web.set_event_handler(renderer, event => {
        const dispatched = App.dispatch_event(app, event)
        App.flush(app)
        return dispatched
      })
      App.start(app)
      App.flush(app)
      Web.mount(renderer, App.root_node(app), host)
      const pane = host.firstElementChild
      pane.style.width = "479px"
      window.pane = pane
      window.editor = pane.querySelector("input")
      window.editor.value = "draft"
    }, useClasses)
    const read = () => page.evaluate(() => {
      const tools = window.pane.querySelector(".tools")
      const caption = tools.querySelector(".caption")
      const style = getComputedStyle(tools)
      const grid = window.pane.querySelector(".cards")
      return {
        ...(grid ? {columns: getComputedStyle(grid).gridTemplateColumns.split(" ").length,
          background: getComputedStyle(grid).backgroundColor} : {}),
        visible: caption.getClientRects().length > 0,
        direction: style.flexDirection, gap: style.gap, padding: style.paddingLeft,
        size: getComputedStyle(caption).fontSize,
        first: tools.firstElementChild === caption,
        retained: window.editor === tools.querySelector("input") && window.editor.value === "draft"
      }
    })
    await settle()
    const narrow = await read()
    assert.equal(narrow.visible, false)
    assert.equal(narrow.gap, "4px")
    assert.equal(narrow.first, true)
    const fallbackColumns = () => page.locator(".fallback").evaluate(grid =>
      getComputedStyle(grid).gridTemplateColumns.split(" ").length)
    if (useClasses) {
      assert.equal(narrow.columns, 1)
      assert.equal(await fallbackColumns(), 1)
    }
    await page.evaluate(() => { window.pane.style.width = "480px" })
    await settle()
    const wide = await read()
    assert.deepEqual(wide, { visible: true, direction: "row", gap: "16px", padding: "8px",
      size: "20px", first: false, retained: true,
      ...(useClasses ? {columns: 2, background: "rgba(48, 128, 255, 0.5)"} : {}) })
    if (useClasses) {
      assert.equal(await fallbackColumns(), 3)
      const metrics = () => page.evaluate(() => {
        const tools = window.pane.querySelector(".tools")
        return [tools.getBoundingClientRect().width, getComputedStyle(tools).paddingRight]
      })
      assert.deepEqual(await metrics(), [448, "8px"])
      await page.emulateMedia({colorScheme: "dark"})
      await settle()
      assert.equal((await read()).background, "rgb(0, 0, 0)")
      await page.setViewportSize({width: 767, height: 600})
      await settle()
      assert.deepEqual(await read(), wide)
      await page.setViewportSize({width: 768, height: 600})
      await settle()
      assert.equal((await read()).background, "rgb(0, 0, 0)")
      await page.emulateMedia({colorScheme: "light"})
      await settle()
      assert.deepEqual(await read(), wide)
    }
    await page.evaluate(() => { window.pane.style.width = "479px" })
    await settle()
    assert.deepEqual(await read(), narrow)
    assert.deepEqual(errors, [])
  } finally {
    page.off("pageerror", onError)
    if (useClasses) await page.emulateMedia({colorScheme: null})
  }
}

test("row-only templates follow child count and fractional widths survive refresh", async () => {
  await openFixture(999, 600)
  const { grid, a, b, left } = await page.evaluate(() => {
    const f = window.responsiveFixture
    const grid = f.node("grid", f.root, [["width", "int", 500], ["grid-template-rows", "string", "20px 20px"]])
    const a = f.box(grid), b = f.box(grid)
    const row = f.node("row", f.root, [["width", "int", 999]])
    const make = () => f.node("grid", row, [["grow", "float", 1], ["grid-template-columns", "string", "adaptive(250)"]])
    const left = make()
    make()
    f.flush()
    return {grid, a, b, left}
  })
  await settle()
  const first = await measure([a, b, left])
  assert.equal(first[a].y, first[b].y)
  assert.equal(first[a].width, 250)
  assert.equal(first[left].width, 499.5)
  await page.evaluate(({b, left}) => {
    const f = window.responsiveFixture
    f.drop(b)
    f.prop(left, "gap", "int", 0)
    f.flush()
  }, {b, left})
  await settle()
  const next = await measure([a, left])
  assert.equal(next[a].width, 500)
  assert.equal(tracks(next[left].gridTemplateColumns).length, 1)
  await page.evaluate(grid => {
    const f = window.responsiveFixture
    f.box(grid)
    f.flush()
  }, grid)
  await settle()
  assert.equal((await measure([a]))[a].width, 250)
})

test("fractional grow consumes all surplus only in flex mode, row spans keep default tracks", async () => {
  await openFixture()
  const ids = await page.evaluate(() => {
    const f = window.responsiveFixture
    const row = f.node("row", f.root, [["width", "int", 400], ["flex-layout", "bool", true]])
    const items = [1, 2].map(() => f.box(row, [["grow", "float", 0.25], ["flex-basis", "int", 0]]))
    const grid = f.node("grid", f.root, [["width", "int", 300]])
    const cells = [1, 2, 3].map(() => f.box(grid, [["height", "int", 20]]))
    f.prop(cells[0], "grid-row-span", "int", 2)
    f.flush()
    return {row, items, cells}
  })
  await settle()
  const initial = await measure([...ids.items, ...ids.cells])
  for (const item of ids.items) assert.equal(initial[item].width, 200)
  assert.deepEqual(ids.cells.map(id => initial[id].x), [0, 100, 200])
  await page.evaluate(({row, items}) => {
    const f = window.responsiveFixture
    const legacy = f.node("row", f.root, [["width", "int", 400]])
    f.reparent(items[0], legacy)
    f.remove(row, "flex-layout")
    f.flush()
  }, ids)
  await settle()
  const legacy = await measure(ids.items)
  for (const item of ids.items) assert.equal(legacy[item].width, 100)
})
