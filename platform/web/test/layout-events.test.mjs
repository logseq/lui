import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'
import {registerHooks} from 'node:module'
import test from 'node:test'

const build = process.env.LUI_TEST_BUILD_DIR ?? '_build'
const modules = new URL(`../../../${build}/default/examples/components/web/lui-components-web/node_modules/`, import.meta.url)
const resolution = registerHooks({resolve(specifier, context, nextResolve) {
  return nextResolve(specifier, specifier === '@tanstack/virtual-core'
    ? {...context, parentURL: import.meta.url} : context)
}})
const [Store, Protocol, Schema, Apply, Events, Tables] = await Promise.all([
  import(new URL('lui.web.dom/core/lui_web_store.js', modules)),
  import(new URL('lui/lui_protocol.js', modules)),
  import(new URL('lui/lui_wire_schema.js', modules)),
  import(new URL('lui.web.dom/shell/lui_web_apply.js', modules)),
  import(new URL('lui.web.dom/events/lui_web_events.js', modules)),
  import(new URL('melange/hashtbl.js', modules)),
])
resolution.deregister()
const schema = JSON.parse(await readFile(new URL('../../../schema/components.json', import.meta.url)))
const named = (values, nameOf, name) => {
  for (let rest = values; rest; rest = rest.tl) if (nameOf(rest.hd) === name) return rest.hd
  throw new Error(`Unknown schema value: ${name}`)
}
const list = values => values.reduceRight((tl, hd) => ({hd, tl}), 0)
const prop = name => named(Schema.all_properties, Schema.property_name, name)

function fixture(name) {
  const kind = named(Schema.all_node_kinds, Schema.node_kind_name, name)
  const store = Store.create_store(), listeners = new Map(), events = []
  const element = {
    tagName: 'DIV', setAttribute() {}, removeAttribute() {}, hasAttribute() { return false },
    getAttribute() { return null },
    addEventListener(type, fn) {
      if (!listeners.has(type)) listeners.set(type, new Set())
      listeners.get(type).add(fn)
    },
    removeEventListener(type, fn) { listeners.get(type)?.delete(fn) },
  }
  const renderer = {web_store: store, web_cleanups: Tables.create(undefined, 4),
    web_focus_within_observers: Tables.create(undefined, 4),
    web_pointer_cleanups: Tables.create(undefined, 4),
    web_event_handler: {contents: e => { events.push(schema.events[e.TAG].lg); return true }}}
  let generation = 0
  const apply = (...ops) => assert.equal(Store.apply_batch(store, () => element,
    {generation: ++generation, ops: list(ops)}), true)
  const create = Protocol.create_node_op(1, kind)
  if (name === 'file-image' || name === 'timeline-item') {
    const key = name === 'file-image' ? 'path' : 'title'
    apply(create, Protocol.set_prop_op(1, prop(key), {TAG: 0, _0: 'example.png'}))
  } else apply(create)
  Events.sync_press_navigation_events(renderer, 1, kind, element)
  const set = (key, enabled) => {
    const p = prop(key), effects = Apply.new_effects()
    if (enabled === undefined) {
      apply(Protocol.remove_prop_op(1, p))
      Apply.apply_remove_prop(renderer, effects, 1, p)
    } else {
      const value = {TAG: 1, _0: enabled}
      apply(Protocol.set_prop_op(1, p, value))
      Apply.apply_set_prop(renderer, effects, 1, p, value)
    }
  }
  const send = (type, key, target = element) => {
    const event = {target, currentTarget: element, key, detail: 1, preventDefault() {}, stopPropagation() {}}
    for (const fn of listeners.get(type) ?? []) fn(event)
    return events.splice(0)
  }
  const counts = () => ['click', 'keydown'].map(type => listeners.get(type)?.size ?? 0)
  return {set, send, counts, dispose: () => Tables.find_opt(renderer.web_cleanups, 1)()}
}

for (const kind of ['row', 'box', 'column', 'card', 'text', 'file-image', 'table-cell', 'timeline-item']) {
  test(kind + ' without handlers installs no press or navigation listeners', () => {
    assert.deepEqual(fixture(kind).counts(), [0, 0])
  })
}

for (const kind of ['row', 'box']) {
  test(kind + ' toggles listeners and preserves press before navigation', () => {
    const f = fixture(kind)
    f.set('navigate-enabled', true)
    assert.deepEqual(f.counts(), [0, 1])
    assert.deepEqual(f.send('keydown', 'Home'), ['NavigationKey'])
    assert.deepEqual(f.send('keydown', 'Home', {}), [])
    f.set('press-enabled', true)
    f.set('press-enabled', true)
    assert.deepEqual(f.counts(), [1, 2])
    assert.deepEqual(f.send('click'), ['Press'])
    for (const key of ['Enter', ' ']) assert.deepEqual(f.send('keydown', key), ['Press', 'NavigationKey'])
    f.set('pointer-capture', true)
    assert.deepEqual(f.send('click'), [])
    f.set('press-enabled', false)
    assert.deepEqual(f.counts(), [0, 1])
    f.set('navigate-enabled')
    assert.deepEqual(f.counts(), [0, 0])
    f.set('navigate-enabled', true)
    if (kind === 'box') {
      f.set('inert', true)
      assert.deepEqual(f.send('keydown', 'End'), [])
    }
    f.set('press-enabled', true)
    f.dispose()
    assert.deepEqual(f.counts(), [0, 0])
  })
}
