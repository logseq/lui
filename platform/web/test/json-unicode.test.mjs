import assert from 'node:assert/strict'
import test from 'node:test'

const build = process.env.LUI_TEST_BUILD_DIR ?? '_build'
const modules = new URL(`../../../${build}/default/examples/components/web/lui-components-web/node_modules/lui/`, import.meta.url)
const picker = await import(new URL('lui_picked_files.js', modules))
const paint = await import(new URL('lui_paint_ops.js', modules))

test('escaped file paths and paint tokens preserve Unicode on Melange', () => {
  const escaped = String.raw`\u4e2d\ud83d\ude00`
  const files = name => picker.decode(`{"request":1,"files":[{"path":"${name}.txt"}]}`)
  assert.deepEqual(files(escaped), files('中😀'))
  const payload = `[{"op":"fill-path","commands":[{"op":"move-to","x":0,"y":1}],"color":"var(--${escaped})"}]`
  assert.deepEqual(JSON.parse(paint.encode(paint.decode(payload))), JSON.parse(payload))
  assert.throws(() => paint.decode(payload.replace(escaped, String.raw`\udc00`)))
})
