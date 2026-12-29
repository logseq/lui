import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

const generator = fileURLToPath(new URL('../../tools/gen_json_view.py', import.meta.url));
const source = new URL('../../src/lui_elements.mli', import.meta.url);
const renderer = new URL('../../src/lui_json_view.ml', import.meta.url);

function fixture(t) {
  const cwd = mkdtempSync(join(tmpdir(), 'lui-json-view-'));
  t.after(() => rmSync(cwd, { recursive: true, force: true }));
  mkdirSync(join(cwd, 'src'));
  const input = join(cwd, 'src/lui_elements.mli');
  const output = join(cwd, 'src/lui_json_view.ml');
  copyFileSync(source, input);
  const generate = () => spawnSync('python3', [generator], { cwd, encoding: 'utf8' });
  return { generate, input, output };
}

test('JSON generator reproduces the complete renderer from the interface alone', (t) => {
  const { generate, output } = fixture(t);
  const expected = readFileSync(renderer, 'utf8');
  for (let pass = 0; pass < 2; pass++) {
    const result = generate();
    assert.equal(result.status, 0, result.stderr || result.stdout);
    const actual = readFileSync(output, 'utf8');
    assert.ok(actual === expected, 'Run make generate-json-view and check the generated diff');
    assert.doesNotMatch(actual, /E\.virtual_rows\b|\?scroll_key:/);
    assert.match(actual, /E\.virtual_list\b/);
    assert.match(actual, /E\.tree_virtual_list\b/);
    for (const builder of ['toolbar_menu_item', 'dropdown_menu_item', 'tree_row']) {
      assert.ok(actual.includes('-> Some (build_' + builder + ' ~emit props child_nodes)'));
    }
  }
});

test('JSON generator decodes new props and rejects unknown types before overwriting', (t) => {
  const { generate, input, output } = fixture(t);
  const mli = readFileSync(input, 'utf8');
  const addProp = (type) => writeFileSync(input,
    mli.replace(/val row\s*:/, 'val row : ?test_prop:' + type + ' ->'));
  addProp('string');
  const result = generate();
  assert.equal(result.status, 0, result.stderr || result.stdout);
  const generated = readFileSync(output, 'utf8');
  assert.match(generated, /\?test_prop:\(v_str props "test-prop"\)/);

  addProp('unknown_type');
  const failure = generate();
  assert.notEqual(failure.status, 0);
  assert.match(failure.stderr, /row\.test_prop.*unknown_type/);
  assert.equal(readFileSync(output, 'utf8'), generated);
});

test('JSON generator preserves nested callback arrows when parsing arguments', () => {
  const result = spawnSync('python3', ['-c', `
import runpy
import sys
module = runpy.run_path(sys.argv[1])
parse = module['parse_signature']
extra = module['extra_arg']
for name, typ, parse_fn in [
    ('grid_template_columns', 'Layout.columns', 'parse_columns'),
    ('grid_template_rows', 'Layout.track list', 'parse_tracks'),
    ('container_query', 'Layout.rule list', 'parse_query')]:
    wire = name.replace('_', '-')
    assert extra(name, typ) == f'?{name}:(layout_prop props "{wire}" Lui_layout_spec.{parse_fn})'
assert extra('flex_wrap', 'flex_wrap') == '?flex_wrap:(flex_wrap_opt (v_str props "flex-wrap"))'
assert parse('text:string -> t list -> t') == ([('text', 'string', False)], ['t list'], 't')
arguments, children, result = parse('''?on_press:(unit -> unit) ->
    ?on_input:(string -> unit) -> ?on_toggle:(bool -> unit) ->
    ?on_resize:(float -> unit) -> ?nested:((int -> unit) -> unit) -> t list -> t''')
assert children == ['t list'] and result == 't'
assert all(optional for _, _, optional in arguments)
assert [(name, typ) for name, typ, _ in arguments] == [
    ('on_press', '(unit -> unit)'), ('on_input', '(string -> unit)'),
    ('on_toggle', '(bool -> unit)'), ('on_resize', '(float -> unit)'),
    ('nested', '((int -> unit) -> unit)')]
for (name, typ, _), decoder in zip(arguments, ['ev', 'ev_input', 'ev_toggle', 'ev_value']):
    assert extra(name, typ, 'button').startswith('?' + name + ':(' + decoder + ' ')
for malformed in ['?on_press:(unit -> unit', '?on_press:unit) -> unit']:
    try:
        parse(malformed)
    except ValueError:
        pass
    else:
        raise AssertionError('accepted unbalanced type')
` , generator], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr || result.stdout);
});
