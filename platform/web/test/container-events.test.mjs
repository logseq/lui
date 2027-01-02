import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
import test from 'node:test'

const build = process.env.LUI_TEST_BUILD_DIR ?? '_build'
const modules = new URL(`../../../${build}/default/examples/components/web/lui-components-web/node_modules/`, import.meta.url)
const [Store, Protocol, Schema, Props, Events, Focus, Nodes, Tables] = await Promise.all([
  import(new URL('lui.web.dom/core/lui_web_store.js', modules)),
  import(new URL('lui/lui_protocol.js', modules)),
  import(new URL('lui/lui_wire_schema.js', modules)),
  import(new URL('lui.web.dom/render/lui_web_props.js', modules)),
  import(new URL('lui.web.dom/events/lui_web_events.js', modules)),
  import(new URL('lui.web.dom/focus/lui_web_focus.js', modules)),
  import(new URL('lui.web.dom/nodes/lui_web_nodes.js', modules)),
  import(new URL('melange/hashtbl.js', modules)),
])
const schema = JSON.parse(await readFile(new URL('../../../schema/components.json', import.meta.url)))
const named = (values, nameOf, name) => {
  for (let rest = values; rest; rest = rest.tl) if (nameOf(rest.hd) === name) return rest.hd
  throw new Error(`Unknown schema value: ${name}`)
}
const list = values => values.reduceRight((tl, hd) => ({hd, tl}), 0)
const prop = name => named(Schema.all_properties, Schema.property_name, name)
const kindOf = name => named(Schema.all_node_kinds, Schema.node_kind_name, name)

function makeElement(tagName, className = '', parentElement = null, doc = null) {
  const listeners = new Map()
  const attributes = new Map()
  if (className) attributes.set('class', className)
  const el = {
    tagName,
    className,
    parentElement,
    listeners,
    attributes,
    style: {
      setProperty() {},
      removeProperty() {},
      getPropertyValue() { return '' },
    },
    setAttribute(k, v) { attributes.set(k, String(v)) },
    removeAttribute(k) { attributes.delete(k) },
    hasAttribute(k) { return attributes.has(k) },
    getAttribute(k) { return attributes.has(k) ? attributes.get(k) : null },
    isSameNode(other) { return other === el },
    focus() { if (doc) doc.activeElement = el },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, new Set())
      listeners.get(type).add(fn)
    },
    removeEventListener(type, fn) { listeners.get(type)?.delete(fn) },
  }
  return el
}

function dispatchBubbling(target, type, fields = {}) {
  const event = {
    target,
    currentTarget: target,
    pointerId: 1,
    pointerType: 'mouse',
    button: type === 'contextmenu' ? 2 : 0,
    clientX: 24,
    clientY: 48,
    detail: 1,
    key: '',
    ctrlKey: false,
    shiftKey: false,
    metaKey: false,
    altKey: false,
    isTrusted: false,
    defaultPrevented: false,
    propagationStopped: false,
    preventDefault() { this.defaultPrevented = true },
    stopPropagation() { this.propagationStopped = true },
    ...fields,
  }
  for (let current = target; current && !event.propagationStopped; current = current.parentElement) {
    event.currentTarget = current
    for (const handler of [...(current.listeners?.get(type) ?? [])]) {
      handler(event)
    }
  }
  return event
}

function createHarness({fullAttach = false} = {}) {
  const store = Store.create_store()
  const events = []
  const doc = {defaultView: makeElement('WINDOW'), activeElement: null}
  const renderer = {
    web_store: store,
    web_document: doc,
    web_cleanups: Tables.create(undefined, 8),
    web_pointer_cleanups: Tables.create(undefined, 8),
    web_focus_within_observers: Tables.create(undefined, 8),
    web_context_hosts: Tables.create(undefined, 8),
    web_virtual_lists: Tables.create(undefined, 4),
    web_appear_pending: Tables.create(undefined, 4),
    web_appear_seen: Tables.create(undefined, 4),
    web_appear_timer: {contents: undefined},
    web_event_handler: {
      contents: e => {
        events.push({kind: schema.events[e.TAG].lg, node: e._0})
        return true
      },
    },
  }
  let generation = 0
  const apply = (ops, element) =>
    assert.equal(Store.apply_batch(store, () => element, {generation: ++generation, ops: list(ops)}), true)
  const nodes = new Map()
  const addNode = (id, kindName, tagName, className, parentId = null) => {
    const kind = kindOf(kindName)
    const parentEl = parentId == null ? null : nodes.get(parentId).el
    const el = makeElement(tagName, className, parentEl, doc)
    nodes.set(id, {kind, el})
    const ops = [Protocol.create_node_op(id, kind)]
    if (kindName === 'button') {
      ops.push(Protocol.set_prop_op(id, prop('text'), {TAG: 0, _0: 'Action'}))
    }
    if (kindName === 'tree') {
      ops.push(Protocol.set_prop_op(id, prop('accessibility-label'), {TAG: 0, _0: 'Tree'}))
    }
    if (parentId != null) {
      const parentChildren = Store.children(store, parentId)
      let index = 0
      for (let rest = parentChildren; rest; rest = rest.tl) index++
      ops.push(Protocol.insert_child_op(parentId, id, index))
    }
    apply(ops, el)
    Nodes.dom_node(renderer, id)
    if (fullAttach) {
      Events.attach_events(renderer, id, kind, el)
    } else {
      Events.sync_press_navigation_events(renderer, id, kind, el)
      Events.sync_pointer_events(renderer, id, kind, el)
    }
    return el
  }
  const setProp = (id, name, value) => {
    const {kind, el} = nodes.get(id)
    const p = prop(name)
    apply([Protocol.set_prop_op(id, p, value)], el)
    Props.apply_property(renderer, () => {}, id, kind, el, p, value)
    Events.sync_press_navigation_events(renderer, id, kind, el)
    Events.sync_pointer_events(renderer, id, kind, el)
  }
  const setBool = (id, name, enabled) => setProp(id, name, {TAG: 1, _0: enabled})
  const setString = (id, name, value) => setProp(id, name, {TAG: 0, _0: value})
  const removeProp = (id, name) => {
    const {kind, el} = nodes.get(id)
    const p = prop(name)
    apply([Protocol.remove_prop_op(id, p)], el)
    Props.remove_property(renderer, () => {}, id, kind, el, p)
    Events.sync_press_navigation_events(renderer, id, kind, el)
    Events.sync_pointer_events(renderer, id, kind, el)
  }
  const drain = () => events.splice(0)
  return {addNode, setBool, setString, removeProp, drain, nodes, renderer, doc}
}

test('ContextMenuPress prevents browser default and stops bubbling only for explicit context-menu hosts', () => {
  for (const containerKind of ['row', 'column', 'box', 'card']) {
    const h = createHarness()
    const outer = h.addNode(1, containerKind, 'DIV', `lui-${containerKind}`)
    const hoverRow = h.addNode(2, 'row', 'DIV', 'lui-row', 1)
    const pressBtn = h.addNode(3, 'button', 'BUTTON', 'lui-button', 2)
    const passiveText = h.addNode(4, 'text', 'SPAN', 'lui-text', 2)

    // Hover-only container and press-only button without context-menu-enabled:
    // neither installs a contextmenu listener nor prevents the browser default menu.
    h.setBool(2, 'pointer-enabled', true)
    h.setBool(3, 'pointer-enabled', true)
    h.setBool(3, 'press-enabled', true)
    assert.equal(hoverRow.listeners.get('contextmenu')?.size ?? 0, 0)
    assert.equal(pressBtn.listeners.get('contextmenu')?.size ?? 0, 0)

    const defaultEv = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(defaultEv.defaultPrevented, false)
    assert.equal(defaultEv.propagationStopped, false)
    assert.deepEqual(h.drain(), [])

    // Enable context-menu on the outer container: right-clicks through hover-only
    // row or press-only button bubble to the outer container, prevent browser default,
    // and stop propagation.
    h.setBool(1, 'pointer-enabled', true)
    h.setBool(1, 'context-menu-enabled', true)
    assert.equal(outer.attributes.has('data-context-menu-enabled'), true)

    const viaHover = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(viaHover.defaultPrevented, true)
    assert.equal(viaHover.propagationStopped, true)
    assert.deepEqual(h.drain(), [{kind: 'ContextMenuPress', node: 1}])

    const viaBtn = dispatchBubbling(pressBtn, 'contextmenu')
    assert.equal(viaBtn.defaultPrevented, true)
    assert.equal(viaBtn.propagationStopped, true)
    assert.deepEqual(h.drain(), [{kind: 'ContextMenuPress', node: 1}])

    // Nested context-menu host handles deepest target only; outer does not fire.
    h.setBool(2, 'context-menu-enabled', true)
    const nested = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(nested.defaultPrevented, true)
    assert.equal(nested.propagationStopped, true)
    assert.deepEqual(h.drain(), [{kind: 'ContextMenuPress', node: 2}])

    // Removing context-menu-enabled restores bubbling to outer, and removing
    // from outer restores browser default context menu.
    h.removeProp(2, 'context-menu-enabled')
    assert.equal(hoverRow.attributes.has('data-context-menu-enabled'), false)
    const backToOuter = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(backToOuter.defaultPrevented, true)
    assert.deepEqual(h.drain(), [{kind: 'ContextMenuPress', node: 1}])

    h.removeProp(1, 'context-menu-enabled')
    assert.equal(outer.listeners.get('contextmenu')?.size ?? 0, 0)
    const restored = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(restored.defaultPrevented, false)
    assert.deepEqual(h.drain(), [])

    // ContextMenuEnabled works with PointerEnabled omitted, while explicit
    // PointerEnabled = false suppresses ContextMenuPress (Native parity).
    h.removeProp(1, 'pointer-enabled')
    h.setBool(1, 'context-menu-enabled', true)
    const withoutPointer = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(withoutPointer.defaultPrevented, true)
    assert.equal(withoutPointer.propagationStopped, true)
    assert.deepEqual(h.drain(), [{kind: 'ContextMenuPress', node: 1}])

    h.setBool(1, 'pointer-enabled', false)
    assert.equal(outer.listeners.get('contextmenu')?.size ?? 0, 0)
    const pointerDisabled = dispatchBubbling(passiveText, 'contextmenu')
    assert.equal(pointerDisabled.defaultPrevented, false)
    assert.equal(pointerDisabled.propagationStopped, false)
    assert.deepEqual(h.drain(), [])
  }
})

test('Pressable containers activate on passive children without swallowing nested interactive controls', () => {
  for (const containerKind of ['row', 'column', 'box', 'card']) {
    const h = createHarness()
    const outer = h.addNode(1, containerKind, 'DIV', `lui-${containerKind}`)
    const passiveText = h.addNode(2, 'text', 'SPAN', 'lui-text', 1)
    const innerRow = h.addNode(3, 'row', 'DIV', 'lui-row', 1)
    const nestedBtn = h.addNode(4, 'button', 'BUTTON', 'lui-button', 1)
    const btnLabel = makeElement('SPAN', 'lui-button-label', nestedBtn)
    const checkboxLabel = makeElement('LABEL', 'lui-checkbox', outer)
    const checkboxText = makeElement('SPAN', 'lui-control-label', checkboxLabel)
    const checkboxInput = makeElement('INPUT', 'lui-checkbox-control', checkboxLabel)
    const textInput = makeElement('INPUT', 'lui-input', outer)
    const linkEl = makeElement('A', 'lui-link', outer)
    const passiveLabel = makeElement('LABEL', 'lui-label', outer)

    h.setBool(1, 'pointer-enabled', true)
    h.setBool(1, 'press-enabled', true)
    h.setBool(3, 'press-enabled', true)

    // Clicking passive text or passive label activates the container.
    dispatchBubbling(passiveText, 'click')
    assert.deepEqual(h.drain(), [{kind: 'PressDetail', node: 1}, {kind: 'Press', node: 1}])

    dispatchBubbling(passiveLabel, 'click')
    assert.deepEqual(h.drain(), [{kind: 'PressDetail', node: 1}, {kind: 'Press', node: 1}])

    // Clicking nested button (or its inner label), checkbox (input or label text),
    // text input, or link does not emit Press on the outer container, while
    // PressDetail still bubbles for delegated inspection.
    for (const target of [nestedBtn, btnLabel, checkboxInput, checkboxText, textInput, linkEl]) {
      dispatchBubbling(target, 'click')
      const fired = h.drain()
      assert.deepEqual(fired.filter(e => e.kind === 'PressDetail' && e.node === 1), [{kind: 'PressDetail', node: 1}])
      assert.equal(fired.some(e => e.kind === 'Press' && e.node === 1), false,
        `outer ${containerKind} must not emit Press for nested ${target.tagName}.${target.className}`)
    }

    // Clicking a nested pressable container fires Press only on the inner container.
    dispatchBubbling(innerRow, 'click')
    const innerFired = h.drain()
    assert.deepEqual(
      innerFired.filter(e => e.kind === 'Press'),
      [{kind: 'Press', node: 3}],
    )

    // Keyboard activation only fires when the container itself is the target.
    const fromInput = dispatchBubbling(textInput, 'keydown', {key: ' '})
    assert.equal(fromInput.defaultPrevented, false)
    assert.deepEqual(h.drain(), [])

    const onContainer = dispatchBubbling(outer, 'keydown', {key: 'Enter'})
    assert.equal(onContainer.defaultPrevented, true)
    assert.deepEqual(h.drain(), [{kind: 'PressDetail', node: 1}, {kind: 'Press', node: 1}])
    h.setBool(1, 'pointer-enabled', false)
    dispatchBubbling(outer, 'keydown', {key: ' '})
    assert.deepEqual(h.drain(), [{kind: 'Press', node: 1}])
  }
})

test('Tree cards activate once, honor nested controls, and keep tree navigation', () => {
  for (const rowKind of ['card', 'row', 'column', 'box', 'panel']) {
    const h = createHarness({fullAttach: true})
    h.addNode(1, 'tree', 'DIV', 'lui-tree')
    const item1 = h.addNode(2, rowKind, 'DIV', `lui-${rowKind}`, 1)
    const item2 = h.addNode(3, rowKind, 'DIV', `lui-${rowKind}`, 1)
    const title = h.addNode(4, 'text', 'SPAN', 'lui-text', 2)
    const nestedInput = makeElement('INPUT', 'lui-input', item1, h.doc)
    const nestedBtn = makeElement('BUTTON', 'lui-button', item1, h.doc)

    h.setString(2, 'role', 'treeitem')
    h.setString(3, 'role', 'treeitem')
    h.setBool(2, 'press-enabled', true)
    h.setBool(3, 'press-enabled', true)
    Focus.update_tree_roving(h.renderer, 1)

    // Passive click emits Press exactly once (no double activation).
    dispatchBubbling(title, 'click')
    assert.deepEqual(h.drain(), [{kind: 'Press', node: 2}],
      `${rowKind} treeitem must fire Press exactly once on passive click`)

    // Clicking nested controls does not activate the tree item.
    for (const nested of [nestedInput, nestedBtn]) {
      dispatchBubbling(nested, 'click')
      assert.deepEqual(h.drain(), [],
        `${rowKind} treeitem must ignore clicks on nested ${nested.tagName}`)
    }

    // Enter and Space on the tree item itself emit Press once.
    for (const key of ['Enter', ' ']) {
      const ev = dispatchBubbling(item1, 'keydown', {key})
      assert.equal(ev.defaultPrevented, true)
      assert.deepEqual(h.drain(), [{kind: 'Press', node: 2}],
        `${rowKind} treeitem must fire Press once on ${JSON.stringify(key)}`)
    }

    // Enter and Space inside a nested input do not activate the tree item.
    for (const key of ['Enter', ' ']) {
      const ev = dispatchBubbling(nestedInput, 'keydown', {key})
      assert.equal(ev.defaultPrevented, false)
      assert.deepEqual(h.drain(), [],
        `${rowKind} treeitem must ignore ${JSON.stringify(key)} from nested input`)
    }

    // ArrowDown still moves tree focus to the next tree item.
    const nav = dispatchBubbling(item1, 'keydown', {key: 'ArrowDown'})
    assert.equal(nav.defaultPrevented, true)
    assert.equal(item1.getAttribute('tabindex'), '-1')
    assert.equal(item2.getAttribute('tabindex'), '0')
    assert.equal(h.doc.activeElement, item2)
    assert.deepEqual(h.drain(), [{kind: 'Press', node: 3}])
  }
})

test('Pressable containers receive tabindex=0 while preserving authored and tree-managed tabindex', () => {
  const encodeAttrs = pairs =>
    Protocol.data_attrs_encode(list(pairs.map(([k, v]) => [k, v])))

  for (const containerKind of ['row', 'column', 'box', 'card']) {
    const h = createHarness()
    const el = h.addNode(1, containerKind, 'DIV', `lui-${containerKind}`)

    assert.equal(el.getAttribute('tabindex'), null)
    h.setBool(1, 'press-enabled', true)
    assert.equal(el.getAttribute('tabindex'), '0')

    // Disabling press removes the default tabindex.
    h.setBool(1, 'press-enabled', false)
    assert.equal(el.getAttribute('tabindex'), null)

    // Authored tabindex via data-attrs is preserved across press enable/disable.
    h.setString(1, 'data-attrs', encodeAttrs([['tabindex', '-1']]))
    assert.equal(el.getAttribute('tabindex'), '-1')
    h.setBool(1, 'press-enabled', true)
    assert.equal(el.getAttribute('tabindex'), '-1')
    h.removeProp(1, 'press-enabled')
    assert.equal(el.getAttribute('tabindex'), '-1')

    // Removing authored tabindex while press is enabled restores tabindex=0.
    h.setBool(1, 'press-enabled', true)
    assert.equal(el.getAttribute('tabindex'), '-1')
    h.removeProp(1, 'data-attrs')
    assert.equal(el.getAttribute('tabindex'), '0')
    h.removeProp(1, 'press-enabled')
    assert.equal(el.getAttribute('tabindex'), null)

    // Tree-managed roving tabindex is preserved when enabling/disabling press.
    const th = createHarness({fullAttach: true})
    th.addNode(10, 'tree', 'DIV', 'lui-tree')
    const itemA = th.addNode(11, containerKind, 'DIV', `lui-${containerKind}`, 10)
    const itemB = th.addNode(12, containerKind, 'DIV', `lui-${containerKind}`, 10)
    th.setString(11, 'role', 'treeitem')
    th.setString(12, 'role', 'treeitem')
    Focus.update_tree_roving(th.renderer, 10)
    assert.equal(itemA.getAttribute('tabindex'), '0')
    assert.equal(itemB.getAttribute('tabindex'), '-1')

    th.setBool(12, 'press-enabled', true)
    assert.equal(itemB.getAttribute('tabindex'), '-1')
    th.removeProp(12, 'press-enabled')
    assert.equal(itemB.getAttribute('tabindex'), '-1')
    th.removeProp(11, 'press-enabled')
    assert.equal(itemA.getAttribute('tabindex'), '0')
  }
})
