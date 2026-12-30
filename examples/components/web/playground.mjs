// The inspector owns shareable controls. The preview is mounted by web_main.ml.
const stories = {
  "grid/adaptive": ["Adaptive grid", "Resize the preview to see when another column fits.", ["minimum", "gap"]],
  "grid/fixed": ["Fixed grid", "Change the column count or resize the preview to compare card widths.", ["columns", "gap"]],
  "button": ["Button", "Switch variants, disable the action or press it to inspect events.", ["variant", "disabled"]],
  "split": ["Split", "Drag the divider or focus it and use the arrow keys.", ["fraction"]],
  "fit": ["View that fits", "Widen the preview to 420 pixels to reveal the full toolbar.", []],
  "rail": ["Themed rail", "Resize the rail between 96 and 228 pixels. Change the theme to mix a new tint.", []],
  "day": ["Local width", "The task inset changes from ten to five pixels at 160px.", []],
}
const defaults = {
  width: 486, gap: 6, minimum: 240, columns: 2, variant: "primary",
  disabled: false, fraction: 0.35, theme: "light",
}
const numbers = {
  width: ["Frame width", 144, 1440], gap: ["Gap", 0, 48],
  minimum: ["Min. column width", 120, 480], columns: ["Columns", 1, 6],
  fraction: ["First pane", 0, 1, 0.01],
}
const source = "https://github.com/logseq/lui/blob/main/examples/gallery/view.ml"
function readSettings(hash, variants) {
  const [id, query] = hash.slice(1).split("?")
  const story = Object.hasOwn(stories, id) ? id : "grid/adaptive"
  const settings = { ...defaults, story, width: Math.max(144, Math.min(defaults.width, window.innerWidth - 76)) }
  const params = new URLSearchParams(query)
  for (const key of ["width", "theme", ...stories[story][2]]) {
    const value = params.get(key)
    if (!value) continue
    if (Object.hasOwn(numbers, key)) {
      const [, min, max] = numbers[key]
      const n = Number(value)
      if (n >= min && n <= max && (key === "fraction" || Number.isInteger(n))) {
        settings[key] = n
      }
    } else if (key === "variant" && variants.includes(value)) settings.variant = value
    else if (key === "theme" && value === "dark") settings.theme = value
    else if (key === "disabled") settings.disabled = value === "true"
  }
  return settings
}

function snippet(s, css) {
  if (s.story.startsWith("grid/")) {
    const fixed = s.story === "grid/fixed"
    if (css) {
      const tracks = fixed ? s.columns + ", minmax(0, 1fr)" :
        `auto-fill, minmax(min(${s.minimum}px, 100%), 1fr)`
      return `.tray {\n  display: grid;\n  grid-template-columns: repeat(${tracks});\n  gap: ${s.gap}px;\n}`
    }
    const grid = fixed ? "grid ~columns:" + s.columns : "adaptive_grid ~min_column_width:" + s.minimum
    return `open Lui_elements

let cards =
  List.map (fun (name, title) ->
    row ~gap:8 ~padding:12 ~cross:\`center ~min_width:0
      ~background:"card" ~border_color:"border" ~border_width:1 ~corner_radius:10
      [ icon ~name ~size:\`sm []
      ; text_field ~grow:1. ~min_width:0 ~padding:0 ~border_width:0
          ~label:title ~text:title [] ])
    [ \`eye, "Review"; \`file_text, "Plan"; \`wrench, "Build"
    ; \`check_circle, "Test"; \`edit, "Document"; \`send, "Ship" ]

let preview = ${grid} ~gap:${s.gap} cards`
  }
  if (s.story === "button") return `open Lui_elements

let preview on_press =
  button ~text:"Apply" ~variant:\`${s.variant}
    ~disabled:${s.disabled} ~on_press []`
  if (s.story === "split") return `open Lui_elements

let preview on_resize =
  split ~height:180 ~gap:8 ~label:"Workspace"
    ~sizing:(Fraction ${Number.isInteger(s.fraction) ? s.fraction.toFixed(1) : s.fraction}) ~on_resize
    (panel ~min_width:64 ~padding:12 [text ~value:"List" []])
    (panel ~min_width:64 ~padding:12 [text ~value:"Editor" []])`
  if (s.story === "rail") {
    const base = s.theme === "dark" ? "171923" : "ffffff"
    if (css) return `.rail {
  width: clamp(96px, 32%, 228px);
  background: color-mix(in srgb, #6255ee 18%, #${base});
}`
    return `open Lui_elements

let preview =
  let tint = Tokens.color_value (Tokens.mix_srgb ~first:0.18 0x6255ee 0x${base}) in
  width_container (fun width ->
    row ~gap:8
      [ column ~width:(reactive (fun w -> Int.max 96 (Int.min 228 (w * 32 / 100))) width)
          ~background:tint ~padding:12 [text ~value:"Rail" []]
      ; column ~grow:1. ~min_width:0 [text ~value:"List" []] ])`
  }
  if (s.story === "day") return css ?
    ".day { container-type: inline-size; }\n.task { padding-inline: 10px; }\n@container (max-width: 160px) {\n  .task { padding-inline: 5px; }\n}" :
    `open Lui_elements

let preview =
  width_container (fun width ->
    column ~padding_horizontal:(reactive (fun w -> if w <= 160 then 5 else 10) width)
      ~background:"secondary" ~padding_vertical:10
      [text_field ~label:"Task" ~text:"Review" []])`
  return `open Lui_elements

let preview =
  view_that_fits
    [ card ~width:420 ~padding:16 [text ~value:"Review   /   Plan   /   Build" []]
    ; card ~padding:16 [text ~value:"Tasks" []] ]`
}

// Highlight the generated examples without interpreting code as HTML.
function highlight(code, source) {
  const tokens = /"[^"]*"|~\w+|\b(?:open|let|fun|if|then|else|in|true|false)\b|\b(?:0x[\da-f]+|\d+(?:\.\d+)?(?:px|fr)?)\b|[\w-]+(?=:)/g
  let start = 0
  code.replaceChildren()
  for (const match of source.matchAll(tokens)) {
    const token = document.createElement("span")
    const text = match[0]
    token.className = text.startsWith('"') ? "string" : /^\d/.test(text) ? "number" :
      text.startsWith("~") || source[match.index + text.length] === ":" ? "property" : "keyword"
    token.textContent = text
    code.append(source.slice(start, match.index), token)
    start = match.index + text.length
  }
  code.append(source.slice(start))
}

const symbols = {
  "grid/adaptive": "M3 3h7v7H3zM14 3h7v7h-7zM3 14h7v7H3zM14 17.5h7m-3.5-3.5v7",
  "grid/fixed": "M3 3h18v18H3zM3 12h18M12 3v18",
  button: "M4 3l16 8-7 2-2 7zM14 14l6 6",
  split: "M3 4h18v16H3zM12 4v16",
  fit: "M9 4H4v5m11-5h5v5M4 15v5h5m6 0h5v-5",
  rail: "M3 4h18v16H3zM9 4v16M6 8v3",
  day: "M3 5v14M21 5v14M7 12h10m-7-3-3 3 3 3m4-6 3 3-3 3",
}
const icon = path => `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="${path}"/></svg>`

class Playground extends HTMLElement {
  connectedCallback() {
    this.innerHTML = `
      <header><a class="brand" href="?"><b>${icon("M2 7l10-5 10 5-10 5zM2 12l10 5 10-5M2 17l10 5 10-5")}</b> LUI <span>/</span> Playground</a>
        <a href="?">Gallery ↗</a><button class="share">Copy link</button></header>
      <nav aria-label="Examples"><input type="search" placeholder="Search examples" aria-label="Search examples">
        <h2>Examples</h2><div class="examples"></div><p hidden>No matching examples</p></nav>
      <section class="workspace">
        <h1></h1><p class="description"></p>
        <div class="stage">
          <div class="stage-bar"><span class="live">Live preview</span><output class="size"></output><label>Theme
            <select aria-label="Theme"><option value="light">Light</option><option value="dark">Dark</option></select></label></div>
          <div class="canvas"><div class="frame">
            <div class="story-preview"></div>
            <div class="handle" tabindex="0" role="slider" aria-label="Resize preview" aria-valuemin="144" aria-valuemax="1440"></div>
          </div></div>
        </div>
        <div class="story-code"><div class="stage-bar">
          <button class="ml">OCaml</button><button class="css">CSS equivalent</button>
          <a href="${source}" target="_blank" rel="noopener">Source ↗</a><button class="copy">Copy code</button>
        </div><pre><code></code></pre></div>
      </section>
      <aside><div class="section-title"><h2>Inspector</h2><button class="reset">Reset</button></div>
        <div class="controls"></div><p class="hint"></p>
        <h2>Last event</h2><output class="event" aria-live="polite"></output>
        <h2>Renderer</h2><p class="renderer">Web renderer</p>
        <p>Apple, Android and SDL are unverified.</p>
      </aside>`
    const find = selector => this.querySelector(selector)
    this.find = find
    for (const [id, [title]] of Object.entries(stories)) {
      const entry = document.createElement("a")
      entry.innerHTML = icon(symbols[id])
      entry.append(title)
      entry.href = "#" + id
      entry.dataset.story = id
      find(".examples").append(entry)
    }
    find("input[type=search]").oninput = e => {
      const q = e.target.value.trim().toLowerCase()
      for (const a of this.querySelectorAll(".examples a")) a.hidden = !a.textContent.toLowerCase().includes(q)
      find("nav p").hidden = Boolean(find(".examples a:not([hidden])"))
    }
    find(".reset").onclick = () => this.load("#" + this.settings.story)
    find(".stage-bar select").onchange = e => this.change("theme", e.target.value)
    find(".ml").onclick = () => this.showCode(false)
    find(".css").onclick = () => this.showCode(true)
    find(".share").onclick = e => this.copy(e.target, this.shareURL())
    find(".copy").onclick = e => this.copy(e.target, find("code").textContent)
    const handle = find(".handle")
    let start
    const resize = value => this.change("width", Math.min(1440, Math.max(144, Math.round(value))))
    handle.onpointerdown = e => {
      e.preventDefault()
      this.dragging = true
      handle.setPointerCapture(e.pointerId)
      start = { x: e.clientX, width: this.settings.width }
    }
    handle.onlostpointercapture = () => {
      this.dragging = false
      clearTimeout(this.pendingLink)
      this.saveLink()
    }
    handle.onpointermove = e => {
      if (handle.hasPointerCapture(e.pointerId)) resize(start.width + e.clientX - start.x)
    }
    handle.onkeydown = e => {
      if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return
      e.preventDefault()
      resize(this.settings.width + (e.key === "ArrowLeft" ? -1 : 1) * (e.shiftKey ? 10 : 1))
    }
  }

  initialize(variants) {
    this.variants = variants
    this.load(location.hash)
    // Read back the actual rendered tracks, including host rounding.
    this.measure = new MutationObserver(() => this.measureGrid())
    this.measure.observe(this.find(".story-preview"), {
      childList: true, attributes: true, attributeFilter: ["style"], subtree: true,
    })
    window.addEventListener("hashchange", this.navigate)
  }

  navigate = () => this.load(location.hash)
  disconnectedCallback() {
    clearTimeout(this.pendingLink)
    this.measure?.disconnect()
    window.removeEventListener("hashchange", this.navigate)
  }

  measureGrid() {
    const grid = this.find(".story-preview .lui-grid")
    if (!grid) return
    const tracks = getComputedStyle(grid).gridTemplateColumns.split(" ").length
    this.find(".size").textContent = `${grid.clientWidth} px · ${tracks} ${tracks === 1 ? "column" : "columns"}`
  }

  async copy(button, value) {
    const label = button.textContent
    button.disabled = true
    try {
      await navigator.clipboard.writeText(value)
      button.textContent = "Copied"
    } catch {
      button.textContent = "Copy failed"
    }
    setTimeout(() => { button.textContent = label; button.disabled = false }, 1400)
  }

  load(hash) {
    const s = this.settings = readSettings(hash, this.variants)
    const [title, description, fields] = stories[s.story]
    this.find("h1").textContent = title
    document.title = title + " · LUI Playground"
    this.find(".description").textContent = description
    this.find(".stage-bar select").value = s.theme
    this.find(".css").hidden = !(s.story.startsWith("grid/") || s.story === "day" || s.story === "rail")
    for (const entry of this.querySelectorAll(".examples a")) {
      entry.setAttribute("aria-current", entry.dataset.story === s.story ? "page" : "false")
    }
    const controls = this.find(".controls")
    controls.replaceChildren()
    for (const key of ["width", ...fields]) {
      const label = document.createElement("label")
      if (key === "variant") {
        label.innerHTML = "Variant<select>" + this.variants.map(v => `<option>${v}</option>`).join("") + "</select>"
        label.lastChild.value = s.variant
        label.lastChild.onchange = e => this.change(key, e.target.value)
      } else if (key === "disabled") {
        label.innerHTML = 'Disabled<input type="checkbox">'
        label.lastChild.checked = s.disabled
        label.lastChild.onchange = e => this.change(key, e.target.checked)
      } else {
        const [name, min, max, step = 1] = numbers[key]
        const displayed = key === "fraction" ? Number(s[key].toFixed(2)) : s[key]
        const attrs = `min="${min}" max="${max}" step="${step}" value="${displayed}"`
        label.innerHTML = `${name}<input type="number" name="${key}" ${attrs} required>`
        const input = label.lastChild
        input.onchange = () => {
          if (input.validity.valid) this.change(key, input.valueAsNumber)
          else input.value = this.settings[key]
        }
        const slider = document.createElement("input")
        Object.assign(slider, { type: "range", name: key, min, max, step, value: s[key] })
        slider.setAttribute("aria-label", name + " slider")
        slider.oninput = () => this.change(key, slider.valueAsNumber)
        controls.append(label, slider)
        continue
      }
      controls.append(label)
    }
    this.find(".event").textContent = "Ready"
    this.find(".hint").textContent = s.story.startsWith("grid/") ?
      "Resizing keeps edits. Changing grid settings resets the cards." :
      s.story === "button" ? "Changing the variant rebuilds the button." : ""
    this.css = false
    this.sync()
  }

  change(key, value) {
    this.settings[key] = value
    this.sync(key)
    this.find(".event").textContent = `${key} → ${this.settings[key]}`
  }

  report(event, value) {
    if (event === "resize") {
      this.settings.fraction = value
      this.sync("fraction", false)
    }
    this.find(".event").textContent = event === "resize" ? "Resize → " + this.settings.fraction.toFixed(2) : "Press → Apply"
  }

  shareURL() {
    const s = this.settings
    const query = new URLSearchParams()
    for (const name of ["width", "theme", ...stories[s.story][2]]) query.set(name, s[name])
    return new URL("#" + s.story + "?" + query, location.href).href
  }

  saveLink() {
    try {
      history.replaceState(null, "", this.shareURL())
    } catch (error) {
      // WebKit can rate-limit History writes. The controls and Copy link still work.
      if (error.name !== "SecurityError") throw error
    }
  }

  sync(key, send = true) {
    const s = this.settings
    if (s.story === "split") {
      const minimum = 64 / (s.width - 8)
      const fraction = Math.max(minimum, Math.min(1 - minimum, s.fraction))
      if (fraction !== s.fraction) {
        s.fraction = fraction
        key = "fraction"
      }
    }
    for (const input of this.querySelectorAll(`input[name="${key}"]`)) {
      input.value = key === "fraction" ? Number(s[key].toFixed(2)) : s[key]
    }
    for (const slider of this.querySelectorAll('input[type="range"]')) {
      const fill = (slider.valueAsNumber - slider.min) / (slider.max - slider.min)
      slider.style.setProperty("--fill", (fill * 100) + "%")
    }
    // Keep an editable track even at the smallest supported width.
    const min = s.story === "grid/fixed" ? Math.max(144, s.columns * 44 + (s.columns - 1) * s.gap) : 144
    s.width = Math.max(min, s.width)
    for (const input of this.querySelectorAll('input[name="width"]')) {
      input.min = min
      input.value = s.width
    }
    this.find(".handle").setAttribute("aria-valuemin", min)
    this.find(".frame").classList.toggle("compact-cards",
      s.story === "grid/fixed" && (s.width - (s.columns - 1) * s.gap) / s.columns < 100)
    this.find(".frame").style.width = s.width + "px"
    this.find(".frame").dataset.kbTheme = s.theme
    this.find(".size").textContent = s.width + " px"
    if (s.story.startsWith("grid/")) this.measureGrid()
    this.find(".handle").setAttribute("aria-valuenow", s.width)
    clearTimeout(this.pendingLink)
    if (this.dragging || this.querySelector('input[type="range"]:active, [role="separator"]:active')) {
      this.pendingLink = setTimeout(() => this.saveLink(), 150)
    } else {
      this.saveLink()
    }
    if (key !== "width") this.showCode(this.css)
    if (send && key !== "width") this.dispatchEvent(new Event("lui-settings"))
  }

  showCode(css) {
    this.css = css
    this.find(".ml").setAttribute("aria-pressed", !css)
    this.find(".css").setAttribute("aria-pressed", css)
    highlight(this.find("code"), snippet(this.settings, css))
  }
}

if (new URLSearchParams(location.search).has("playground")) {
  customElements.define("lui-playground", Playground)
  document.querySelector("#app").append(document.createElement("lui-playground"))
}
