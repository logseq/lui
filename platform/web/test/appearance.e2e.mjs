import assert from "node:assert/strict"
import { once } from "node:events"
import test, { after, before } from "node:test"

import { createStaticServer } from "../../../tooling/serve_web.mjs"
import { createPlaywrightSession } from "./playwright-session.mjs"

let server, origin, session, page
before(async () => {
  session = await createPlaywrightSession()
  page = session.page
  server = createStaticServer(new URL("../../../", import.meta.url).pathname)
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

test("typed appearance props land as styles and state channels", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)

  // Typography + text overflow on the text node.
  const typography = page.locator(`#lui-node-${await page.evaluate(() => window.probe.typography)}`)
  assert.deepEqual(await typography.evaluate((el) => {
    const style = getComputedStyle(el)
    return {
      fontSize: style.fontSize,
      fontWeight: style.fontWeight,
      lineHeight: style.lineHeight,
      letterSpacing: style.letterSpacing,
      whiteSpace: style.whiteSpace,
      textOverflow: style.textOverflow,
      userSelect: style.userSelect,
    }
  }), {
    fontSize: "12px", // 0.75rem at the 16px root
    fontWeight: "500",
    lineHeight: "20px", // 1.25rem
    letterSpacing: "-0.5px",
    whiteSpace: "nowrap",
    textOverflow: "ellipsis",
    userSelect: "none",
  })

  // Position, insets, z-index, overflow, cursor, viewport-relative sizing
  // on the box node.
  const positioned = page.locator(`#lui-node-${await page.evaluate(() => window.probe.positioned)}`)
  const positionedStyles = await positioned.evaluate((el) => {
    const style = getComputedStyle(el)
    return {
      position: style.position,
      top: style.top,
      right: style.right,
      bottom: style.bottom,
      left: style.left,
      zIndex: style.zIndex,
      overflow: style.overflow,
      cursor: style.cursor,
      width: style.width,
      maxHeight: style.maxHeight,
    }
  })
  assert.equal(positionedStyles.position, "absolute")
  assert.equal(positionedStyles.top, "320px") // inset-top overrides inset
  assert.equal(positionedStyles.right, "0px")
  assert.equal(positionedStyles.bottom, "0px")
  assert.equal(positionedStyles.left, "0px")
  assert.equal(positionedStyles.zIndex, "30")
  assert.equal(positionedStyles.overflow, "hidden")
  assert.equal(positionedStyles.cursor, "pointer")
  // width-viewport 0.5 and max-height-viewport 0.65 emit 50dvw/65dvh,
  // resolved against whatever viewport the shared session created.
  const viewport = await page.evaluate(() => ({
    width: window.innerWidth,
    height: window.innerHeight,
  }))
  assert.equal(positionedStyles.width, `${0.5 * viewport.width}px`)
  assert.equal(positionedStyles.maxHeight, `${0.65 * viewport.height}px`)

  // `shadow` and the state channels land as --lui-* custom properties so
  // the zero-specificity state rules in lui.css can compose them.
  const interactive = page.locator(`#lui-node-${await page.evaluate(() => window.probe.interactive)}`)
  // Read the emitted channel values from the inline style: getComputedStyle
  // resolves var() references in custom properties, which hides the token
  // the renderer actually wrote.
  assert.deepEqual(await interactive.evaluate((el) => {
    const style = el.style
    return {
      shadow: style.getPropertyValue("--lui-shadow").trim(),
      hoverBg: style.getPropertyValue("--lui-hover-bg").trim(),
      hoverOpacity: style.getPropertyValue("--lui-hover-opacity").trim(),
      hoverShadow: style.getPropertyValue("--lui-hover-shadow").trim(),
      pressedBg: style.getPropertyValue("--lui-pressed-bg").trim(),
      pressedOpacity: style.getPropertyValue("--lui-pressed-opacity").trim(),
      pressedShadow: style.getPropertyValue("--lui-pressed-shadow").trim(),
      focusShadow: style.getPropertyValue("--lui-focus-shadow").trim(),
      selectedBg: style.getPropertyValue("--lui-selected-bg").trim(),
      selectedShadow: style.getPropertyValue("--lui-selected-shadow").trim(),
      selectedHoverShadow: style.getPropertyValue("--lui-selected-hover-shadow").trim(),
      disabledOpacity: style.getPropertyValue("--lui-disabled-opacity").trim(),
    }
  }), {
    shadow: "0 1px 3px rgba(0,0,0,0.12)",
    hoverBg: "var(--color-accent)",
    hoverOpacity: "0.9",
    hoverShadow: "0 2px 4px rgba(0,0,0,0.2)",
    pressedBg: "var(--color-primary)",
    pressedOpacity: "0.8",
    pressedShadow: "inset 0 0 0 1px var(--color-primary)",
    focusShadow: "0 0 0 2px var(--color-ring)",
    selectedBg: "var(--color-accent)",
    selectedShadow: "inset 0 0 0 1px var(--color-accent)",
    selectedHoverShadow: "inset 0 0 0 2px var(--color-accent)",
    disabledOpacity: "0.5",
  })

  // Not selected and not disabled — the base channel paints `shadow`.
  // Chromium serializes an explicit spread radius, so accept either form.
  assert.match(
    await interactive.evaluate((el) => getComputedStyle(el).boxShadow),
    /^rgba\(0, 0, 0, 0\.12\) 0px 1px 3px( 0px)?$/)
  assert.equal(await interactive.evaluate((el) => getComputedStyle(el).opacity), "1")

  // Hover paints the hover channels through the lui.css state rules.
  await interactive.hover()
  const hoverStyle = await interactive.evaluate((el) => {
    const style = getComputedStyle(el)
    return {
      background: style.backgroundColor,
      shadow: style.boxShadow,
      opacity: style.opacity,
    }
  })
  assert.equal(hoverStyle.background, "oklch(0.97 0 0)") // --color-accent, resolved through var()
  assert.match(hoverStyle.shadow, /^rgba\(0, 0, 0, 0\.2\) 0px 2px 4px( 0px)?$/)
  assert.equal(hoverStyle.opacity, "0.9")
})

test("explicit base appearance composes with hover, press, selection and disablement", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
  const explicit = page.getByRole('button', {name: 'Explicit appearance', exact: true})
  const read = () => explicit.evaluate(el => {
    const style = getComputedStyle(el)
    return {background: style.backgroundColor, image: style.backgroundImage,
      foreground: style.color, border: style.borderTopColor, opacity: style.opacity}
  })
  assert.equal((await read()).opacity, '0.6')
  assert.match((await read()).image, /^linear-gradient/)
  await explicit.hover()
  assert.deepEqual(await read(), {background: 'rgb(171, 205, 239)', image: 'none',
    foreground: 'rgb(18, 52, 86)', border: 'rgb(101, 67, 33)', opacity: '0.9'})
  await page.mouse.down()
  assert.equal((await read()).background, 'rgb(119, 136, 153)')
  assert.equal((await read()).opacity, '0.7')
  await page.mouse.up()
  await page.getByRole('button', {name: 'Select appearance', exact: true}).click()
  await explicit.hover()
  await page.mouse.down()
  assert.equal((await read()).background, 'rgb(153, 136, 119)')
  assert.equal((await read()).opacity, '0.7')
  await page.mouse.up()
  await page.getByRole('button', {name: 'Disable appearance', exact: true}).click()
  // Disabled buttons opt out of hit testing; the assertions below read the
  // disabled base appearance, so the pointer only needs to reach the control.
  await explicit.hover({ force: true })
  assert.equal((await read()).foreground, 'rgb(16, 32, 48)')
  assert.equal((await read()).border, 'rgb(48, 64, 80)')
  assert.equal((await read()).opacity, '0.4')
  assert.match((await read()).image, /^linear-gradient/)
  await page.getByRole('button', {name: 'Enable appearance', exact: true}).click()
  await page.getByRole('button', {name: 'Remove base appearance', exact: true}).click()
  assert.equal((await read()).opacity, '1')
  await explicit.hover()
  assert.equal((await read()).background, 'rgb(171, 205, 239)')
  assert.equal((await read()).foreground, 'rgb(18, 52, 86)')
  assert.equal((await read()).opacity, '0.9')
})

test("menu hover channels override their defaults independently", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
  await page.mouse.move(1250, 850)
  const variants = await page.evaluate(() => window.probe.menuItems)
  for (const items of Object.values(variants)) {
    const baseline = page.locator(`#lui-node-${items.baseline}`)
    const ordinaryInk = await baseline.evaluate(el => getComputedStyle(el).color)
    await baseline.hover()
    const defaultHighlight = await baseline.evaluate(el => getComputedStyle(el).backgroundColor)
    const background = page.locator(`#lui-node-${items.hoverBg}`)
    await background.hover()
    assert.deepEqual(await background.evaluate(el => ({
      background: getComputedStyle(el).backgroundColor,
      color: getComputedStyle(el).color,
    })), { background: "rgb(18, 52, 86)", color: ordinaryInk })
    const foreground = page.locator(`#lui-node-${items.hoverFg}`)
    await foreground.hover()
    assert.deepEqual(await foreground.evaluate(el => ({
      background: getComputedStyle(el).backgroundColor,
      color: getComputedStyle(el).color,
    })), { background: defaultHighlight, color: "rgb(18, 52, 86)" })
    await page.evaluate(id => {
      window.probe.unset(id, "hover-foreground")
      window.probe.flush()
    }, items.hoverFg)
    assert.notEqual(await foreground.evaluate(el => getComputedStyle(el).color), "rgb(18, 52, 86)")
  }
})

test("menu focus channels override their defaults independently", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
  await page.mouse.move(1250, 850)
  await page.keyboard.press("Tab")
  const variants = await page.evaluate(() => window.probe.menuItems)
  for (const items of Object.values(variants)) {
    const baseline = page.locator(`#lui-node-${items.baseline}`)
    await baseline.focus()
    const defaultHighlight = await baseline.evaluate(el => getComputedStyle(el).backgroundColor)
    const background = page.locator(`#lui-node-${items.focusBg}`)
    await background.focus()
    assert.equal(await background.evaluate(el => el.matches(":focus-visible")), true)
    assert.equal(await background.evaluate(el => getComputedStyle(el).backgroundColor), "rgb(18, 52, 86)")
    await page.evaluate(id => {
      window.probe.unset(id, "focus-within-background")
      window.probe.flush()
    }, items.focusBg)
    assert.equal(await background.evaluate(el => getComputedStyle(el).backgroundColor), defaultHighlight)
    const border = page.locator(`#lui-node-${items.focusBorder}`)
    await border.focus()
    assert.equal(await border.evaluate(el => getComputedStyle(el).borderTopColor), "rgb(18, 52, 86)")
    const shadow = page.locator(`#lui-node-${items.focusShadow}`)
    await shadow.focus()
    assert.match(await shadow.evaluate(el => getComputedStyle(el).boxShadow), /^rgb\(18, 52, 86\) 0px 0px 0px 2px$/)
  }
})

for (const theme of ["light", "dark"]) {
  test(`authored menu focus backgrounds keep normal label ink in ${theme}`, async () => {
    await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
    await page.evaluate(theme => { document.documentElement.dataset.kbTheme = theme }, theme)
    await page.mouse.move(1250, 850)
    await page.keyboard.press("Tab")
    const variants = await page.evaluate(() => window.probe.menuItems)
    for (const items of Object.values(variants)) {
      const item = page.locator(`#lui-node-${items.focusBg}`)
      const label = item.locator(".lui-menu-item-label")
      const normalInk = await label.evaluate(el => getComputedStyle(el).color)
      await page.evaluate(id => {
        window.probe.set(id, "focus-within-background", "muted")
        window.probe.flush()
      }, items.focusBg)
      await item.focus()
      assert.equal(await item.evaluate(el => el.matches(":focus-visible")), true)
      assert.equal(await label.evaluate(el => getComputedStyle(el).color), normalInk)
      assert.equal(await item.evaluate(el => getComputedStyle(el).backgroundColor),
        theme === "light" ? "oklch(0.97 0 0)" : "oklch(0.269 0 0)")
    }
  })
}

test("disabled menu items ignore authored hover channels", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
  await page.mouse.move(1250, 850)
  const variants = await page.evaluate(() => window.probe.menuItems)
  for (const items of Object.values(variants)) {
    const item = page.locator(`#lui-node-${items.disabled}`)
    const ordinaryInk = await item.evaluate(el => getComputedStyle(el).color)
    await item.hover({ force: true })
    assert.equal(await item.evaluate(el => getComputedStyle(el).color), ordinaryInk)
  }
})

test('retained button content preserves owned slots and intrinsic spacing', async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/button-content-regression.html`)
  await page.getByRole('button', {name: 'Audit retained content', exact: true}).click()
  const audit = JSON.parse(await page.locator('#report').textContent())
  assert.equal(audit.total, 46)
  assert.deepEqual(audit.checks.filter(check => !check.pass), [])
})

test("shared-cell containers preserve child paint and hit order", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html`)
  const topLayer = kind => page.locator(`#${kind}-frame`).evaluate(frame => {
    const r = frame.getBoundingClientRect()
    return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)?.id
  })
  for (const kind of ["stack", "panel", "card", "resizable"]) {
    assert.equal(await topLayer(kind), `${kind}-upper`,
      "Later overlays cover earlier positioned children and spacers stay hit-transparent")
  }
  await page.getByRole("button", { name: "Raise lower layers", exact: true }).click()
  for (const kind of ["stack", "panel", "card", "resizable"]) {
    assert.equal(await topLayer(kind), `${kind}-lower`,
      "An explicit typed z-index must still override child order")
  }
})

test("overlay panel positions, raises and clamps without replacing its element", async () => {
  await page.goto(`${origin}/platform/web/test/fixtures/appearance-regression.html?floating`)
  const state = await page.evaluate(async () => {
    const {desktop, surface, other, set, unset, flush} = window.probe
    const el = id => document.getElementById(`lui-node-${id}`)
    const frame = el(desktop), panel = el(surface)
    frame.scrollIntoView()
    const offset = () => {
      const p = panel.getBoundingClientRect(), f = frame.getBoundingClientRect()
      return [Math.round(p.left - f.left), Math.round(p.top - f.top)]
    }
    const top = () => {
      const f = frame.getBoundingClientRect()
      return document.elementFromPoint(f.left + 15, f.top + 20)
    }
    const start = offset(), upper = top() === panel
    set(surface, "layer", 0); flush()
    const tie = top() === el(other)
    set(surface, "clamp-to-overlay", true); set(surface, "x", 300); flush()
    await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))
    const clamped = offset()
    set(surface, "position-easing", "spring"); set(surface, "x", 20); flush()
    const curve = getComputedStyle(panel).transitionTimingFunction
    unset(surface, "position-easing"); set(surface, "x", 4); flush()
    return {start, upper, tie, clamped, spring: curve.startsWith("linear("),
      immediate: offset(), same: panel === el(surface)}
  })
  assert.deepEqual(state, {start: [6, 15], upper: true, tie: true, clamped: [130, 15],
    spring: true, immediate: [14, 15], same: true})
})
