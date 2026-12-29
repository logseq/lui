import assert from "node:assert/strict"
import { once } from "node:events"
import test from "node:test"

import { createStaticServer } from "../../../tooling/serve_web.mjs"
import { createPlaywrightSession } from "./playwright-session.mjs"

test("actual Gallery boots, navigates, and retains its native event targets", async () => {
  const server = createStaticServer(new URL("../../../", import.meta.url).pathname)
  server.listen(0, "127.0.0.1")
  await once(server, "listening")
  let session
  try {
    session = await createPlaywrightSession()
    const { page } = session
    const errors = []
    page.on("pageerror", error => errors.push(error.message))
    const origin = `http://127.0.0.1:${server.address().port}`
    await page.goto(`${origin}/examples/components/web/index.html`)
    await page.waitForFunction(() => document.querySelector("#app[data-error]")
      || document.querySelector(".lui-gallery-nav-item"))
    assert.equal(await page.locator("#app").getAttribute("data-error"), null,
      await page.locator("#app").innerText())

    for (const name of ["Dialog", "DropdownMenu", "Tree", "Event payloads"]) {
      await session.command("click-text", ".lui-gallery-nav-item", name)
      await page.getByRole("heading", { name, exact: true }).waitFor({ state: "visible" })
    }
    assert.equal(await page.locator("#events-picker").count(), 1)
    const status = page.locator("#events-status")
    const before = await status.textContent()
    await page.getByRole("button", { name: "Inspect event", exact: true }).click()
    await page.waitForFunction(before => document.querySelector("#events-status")?.textContent !== before, before)
    assert.deepEqual(errors, [])
  } finally {
    await session?.close()
    const closed = once(server, "close")
    server.close()
    await closed
  }
})

test("playground shares settings and reflows real controls without losing an edit", async () => {
  const server = createStaticServer(new URL("../../../", import.meta.url).pathname)
  server.listen(0, "127.0.0.1")
  await once(server, "listening")
  let session
  try {
    session = await createPlaywrightSession()
    const { page } = session
    const errors = []
    page.on("pageerror", error => errors.push(error.message))
    page.setDefaultTimeout(5000)
    const origin = `http://127.0.0.1:${server.address().port}`
    await page.goto(`${origin}/examples/components/web/index.html`)
    await page.locator(".lui-gallery-nav-item:visible").filter({hasText: /^Button$/}).click()
    const search = page.getByLabel("Search components")
    await search.fill("gRiD")
    assert.equal(await search.evaluate(el => document.activeElement === el), true)
    assert.equal(await page.locator(".lui-gallery-nav-item:visible").count(), 1)
    await page.getByText("Open playground").click()
    const select = async name => {
      await page.getByRole("link", { name, exact: true }).click()
      await page.getByRole("heading", { name, exact: true }).waitFor()
    }
    const frame = page.getByRole("spinbutton", {name: "Frame width"})
    const setWidth = async width => {
      await frame.fill(String(width))
      await frame.press("Enter")
    }
    const columns = n => page.waitForFunction(n => {
      const grid = document.querySelector(".story-preview .lui-grid")
      return grid && getComputedStyle(grid).gridTemplateColumns.split(" ").length === n
    }, n)
    await columns(2)
    assert.equal(await page.locator(".lui-grid .lui-icon:visible").count(), 6)
    assert.match(await page.locator("code .keyword").first().innerText(), /^open$/)
    const field = page.getByLabel("Review", {exact: true})
    assert.equal(await field.evaluate(el => getComputedStyle(el).borderWidth), "0px")
    await field.fill("editable")
    await field.press("End")
    await page.keyboard.type(" card")
    const handle = page.getByLabel("Resize preview")
    const rect = await handle.boundingBox()
    await page.mouse.move(rect.x + 12, rect.y + 30)
    await page.mouse.down()
    await page.mouse.move(rect.x + 11, rect.y + 30)
    await page.mouse.up()
    await columns(1)
    assert.equal(await field.evaluate(el => document.activeElement === el && el.selectionStart === 13), true)
    await field.press("ControlOrMeta+z")
    assert.equal(await field.inputValue(), "editable")
    for (const [width, count] of [[239,1], [485,1], [486,2], [731,2], [732,3]]) {
      await setWidth(width)
      await columns(count)
    }
    await field.focus()
    await page.keyboard.press("Tab")
    assert.equal(await page.getByLabel("Plan", { exact: true }).evaluate(el => el === document.activeElement), true)
    await page.getByLabel("Theme").selectOption("dark")
    await page.reload()
    await columns(3)
    assert.equal(await frame.inputValue(), "732")
    assert.equal(await page.getByLabel("Theme").inputValue(), "dark")
    assert.equal(page.url().includes("editable"), false)
    await setWidth(400)
    await columns(1)
    const minimum = page.getByRole("spinbutton", {name: "Min. column width"})
    await minimum.fill("120")
    await minimum.press("Enter")
    await columns(3)
    await select("Fixed grid")
    await page.getByRole("spinbutton", { name: "Columns" }).fill("3")
    await page.getByRole("spinbutton", { name: "Columns" }).press("Enter")
    await columns(3)
    assert.match(await page.locator("code").innerText(), /grid ~columns:3/)
    await page.reload()
    await columns(3)
    assert.match(await page.locator("code").innerText(), /grid ~columns:3 ~gap:6/)
    await page.getByText("Reset", {exact:true}).click()
    await columns(2)
    const count = page.getByRole("spinbutton", {name:"Columns"})
    await count.fill("6")
    await count.press("Enter")
    await setWidth(330)
    await columns(6)
    assert.ok((await field.boundingBox()).width >= 32)
    await field.click()
    await field.fill("Draft")
    assert.equal(await field.inputValue(), "Draft")
    await page.evaluate(() => {
      const replace = history.replaceState
      try {
        history.replaceState = () => { throw new DOMException("rate limit", "SecurityError") }
        document.querySelector("lui-playground").change("columns", 3)
      } finally { history.replaceState = replace }
    })
    await columns(3)
    assert.match(await page.locator("code").innerText(), /~columns:3/)
    assert.equal(await field.inputValue(), "Review")
    await field.fill("Keep on resize")
    await setWidth(460)
    assert.equal(await field.inputValue(), "Keep on resize")
    const gap = page.getByRole("spinbutton", { name: "Gap" })
    await gap.fill("10")
    await gap.press("Enter")
    assert.equal(await field.inputValue(), "Review")
    await select("Button")
    await page.getByLabel("Variant").selectOption("ghost")
    assert.match(await page.locator("code").innerText(), /~variant:`ghost/)
    await page.getByRole("button", {name:"Apply"}).click()
    assert.equal(await page.locator(".event").innerText(), "Press → Apply")
    await page.getByLabel("Disabled").check()
    assert.equal(await page.getByRole("button", {name:"Apply"}).isDisabled(), true)
    await select("Split")
    await page.getByRole("separator").press("ArrowRight")
    assert.equal(await page.getByRole("spinbutton", {name:"First pane"}).inputValue(), "0.4")
    await setWidth(1440)
    const divider = page.getByRole("separator")
    for (const [value, pixels] of [[0, 64], [1, 1432 - 64]]) {
      const field = page.getByRole("spinbutton", {name:"First pane"})
      await field.fill(String(value))
      await field.press("Enter")
      const applied = Number(await divider.getAttribute("aria-valuenow"))
      assert.ok(Math.abs(applied * 1432 - pixels) < 0.01)
      assert.equal(Number(new URLSearchParams(page.url().split("?").at(-1)).get("fraction")), applied)
    }
    await divider.press("Home")
    const drag = (event, x, pointerId = 7) => divider.dispatchEvent(event,
      {pointerType: "touch", pointerId, clientX: x, button: 0, bubbles: true})
    const start = await divider.getAttribute("aria-valuenow")
    await drag("pointerdown", 100)
    await drag("pointermove", 175, 8)
    assert.equal(await divider.getAttribute("aria-valuenow"), start)
    await drag("pointermove", 175)
    const moved = await divider.getAttribute("aria-valuenow")
    assert.ok(Number(moved) > Number(start))
    await drag("pointercancel", 175)
    await drag("pointermove", 220)
    assert.equal(await divider.getAttribute("aria-valuenow"), moved)
    await divider.press("Home")
    const position = await divider.getAttribute("aria-valuenow")
    assert.ok(Math.abs(Number(position) * (1440 - 8) - 64) < 0.01)
    await page.reload()
    assert.equal(await divider.getAttribute("aria-valuenow"), position)
    await select("Local width")
    for (const [width, padding] of [[160,5], [161,10], [160,5]]) {
      await setWidth(width)
      await page.waitForFunction(padding => {
        const card = document.querySelector(".story-preview input")?.parentElement
        return card && parseFloat(getComputedStyle(card).paddingLeft) === padding
      }, padding)
    }
    await select("Themed rail")
    const rail = page.locator(".story-preview .lui-row > .lui-column").first()
    for (const [width, expected] of [[240, 96], [486, 155], [800, 228]]) {
      await setWidth(width)
      await page.waitForFunction(expected =>
        document.querySelector(".story-preview .lui-row > .lui-column")?.offsetWidth === expected,
      expected)
    }
    assert.equal(await rail.evaluate(el => getComputedStyle(el).backgroundColor), "rgb(227, 224, 252)")
    await page.getByLabel("Theme").selectOption("dark")
    assert.equal(await rail.evaluate(el => getComputedStyle(el).backgroundColor), "rgb(37, 36, 72)")
    await select("View that fits")
    await setWidth(320)
    await page.getByText("Tasks", {exact:true}).waitFor({state:"visible"})
    await setWidth(500)
    await page.getByText("Tasks", {exact:true}).waitFor({state:"hidden"})
    await page.setViewportSize({ width: 390, height: 844 })
    await page.goto(origin + "/examples/components/web/index.html?playground#grid/fixed?columns=0&gap=-1&width=9999&draft=private")
    await columns(2)
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 390)
    assert.equal(page.url().includes("private"), false)
    assert.match(await page.locator("code").innerText(), /grid ~columns:2 ~gap:6/)
    assert.deepEqual(errors, [])
  } finally {
    await session?.close()
    const closed = once(server, "close")
    server.close()
    await closed
  }
})
