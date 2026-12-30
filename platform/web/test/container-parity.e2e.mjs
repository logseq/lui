import assert from "node:assert/strict"
import { once } from "node:events"
import { readFile } from "node:fs/promises"
import http from "node:http"
import test from "node:test"
import { createStaticServer } from "../../../tooling/serve_web.mjs"
import { createPlaywrightSession } from "./playwright-session.mjs"

const build = process.env.LUI_TEST_BUILD_DIR ?? "_build"
const cases = JSON.parse(await readFile(new URL("../../../test/fixtures/layout/containers.json", import.meta.url)))

function createBuildServer(root) {
  const staticServer = createStaticServer(root)
  const handler = staticServer.listeners("request")[0]
  return http.createServer((request, response) => {
    if (request.url?.startsWith("/_build/"))
      request.url = `/${build}${request.url.slice("/_build".length)}`
    handler(request, response)
  })
}
test("retained DOM container frames match the shared layout cases", async t => {
  const session = await createPlaywrightSession()
  const server = createBuildServer(new URL("../../../", import.meta.url).pathname)
  t.after(async () => {
    await session.close()
    server.close()
  })
  server.listen(0, "127.0.0.1")
  await once(server, "listening")
  const page = session.page
  await page.goto(`http://127.0.0.1:${server.address().port}/platform/web/test/fixtures/layer-regression.html`)
  for (const fixture of cases) {
    await t.test(fixture.name, async () => {
      const frames = await page.evaluate(async ({kind, props, items}) => {
        const Web = await import("lui.web.dom/shell/lui_web.js")
        const {Protocol, properties, kinds} = await import("./protocol-fixture.mjs")
        const host = document.body.appendChild(document.createElement("main"))
        const renderer = Web.create(undefined, undefined, host)
        const ops = []
        function add(id, kind, values) {
          ops.push(Protocol.create_node_op(id, kinds.get(kind)))
          for (const [name, value] of Object.entries({...values, "accessibility-identifier": "geom-" + id})) {
            const tag = typeof value === "string" ? 0 : typeof value === "boolean" ? 1 :
              ["grow", "shrink"].includes(name) ? 3 : 2
            ops.push(Protocol.set_prop_op(id, properties.get(name), {TAG: tag, _0: value}))
          }
          if (id > 1) ops.push(Protocol.insert_child_op(1, id, id - 2))
        }
        add(1, kind, props)
        items.forEach((props, i) => add(i + 2, "box", props))
        Web.backend(renderer).apply_batch({generation: 1, ops: ops.reduceRight((tl, hd) => ({hd, tl}), 0)})
        Web.mount(renderer, 1, host)
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
        const rect = id => host.querySelector("#geom-" + id).getBoundingClientRect()
        const parent = rect(1)
        const frames = items.map((_, i) => {
          const r = rect(i + 2)
          return [r.x - parent.x, r.y - parent.y, r.width, r.height]
        })
        host.remove()
        return frames
      }, fixture)
      assert.deepEqual(frames.map(frame => frame.map(Math.round)), fixture.frames)
    })
  }
  await t.test("resizing a pane retains the focused editor and restores fallback columns", async () => {
    const result = await page.evaluate(async () => {
      const Web = await import("lui.web.dom/shell/lui_web.js")
      const {Protocol, properties, kinds} = await import("./protocol-fixture.mjs")
      const host = document.body.appendChild(document.createElement("main"))
      const renderer = Web.create(undefined, undefined, host)
      let generation = 0
      const flush = (...ops) => Web.backend(renderer).apply_batch({
        generation: ++generation, ops: ops.reduceRight((tl, hd) => ({hd, tl}), 0)
      })
      const remove = key => Protocol.remove_prop_op(1, properties.get(key))
      flush(
        Protocol.create_node_op(1, kinds.get("grid")),
        Protocol.set_prop_op(1, properties.get("columns"), {TAG: 2, _0: 1}),
        Protocol.set_prop_op(1, properties.get("grid-template-columns"), {TAG: 0, _0: "adaptive(100)"}),
        Protocol.set_prop_op(1, properties.get("container-query"), {TAG: 0, _0: "240:0:3"}),
        Protocol.create_node_op(2, kinds.get("input")),
        Protocol.insert_child_op(1, 2, 0)
      )
      Web.mount(renderer, 1, host)
      const editor = host.querySelector("input")
      editor.focus()
      editor.value = "draft"
      editor.setSelectionRange(1, 3)
      const counts = []
      async function resize(width) {
        host.style.width = width + "px"
        await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))
        counts.push(getComputedStyle(host.querySelector(".lui-grid")).gridTemplateColumns.split(" ").length)
      }
      for (const width of [199, 200, 240, 239, 199, 240]) await resize(width)
      flush(remove("container-query"))
      await resize(240)
      flush(remove("grid-template-columns"))
      await resize(360)
      const kept = document.activeElement === editor && editor.value === "draft" &&
        editor.selectionStart === 1 && editor.selectionEnd === 3
      host.remove()
      return {counts, kept}
    })
    assert.deepEqual(result, {counts: [1, 2, 3, 2, 1, 3, 2, 1], kept: true})
  })
})
