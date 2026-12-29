import { execFileSync } from "node:child_process"
import { copyFileSync, mkdtempSync, rmSync } from "node:fs"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { fileURLToPath } from "node:url"
import test from "node:test"

const root = fileURLToPath(new URL("../../", import.meta.url))
const run = args => execFileSync("opam", ["exec", "--", ...args], {cwd: root})

test("native retained container frames match the shared layout cases", t => {
  const dir = mkdtempSync(join(tmpdir(), "lui-container-frames-"))
  t.after(() => rmSync(dir, {recursive: true, force: true}))
  const source = join(dir, "container_frames.ml")
  const binary = join(dir, "frames")
  copyFileSync(join(root, "tooling/test/fixtures/container_frames.ml"), source)
  const libraries = ["lui", "lui_scene", "lui_store", "lui_spatial", "lui_paint", "lui_flex", "lui_layout"]
  const paths = libraries.map(name => name === "lui" ? "src" : "platform/native/" + name)
  const targets = paths.map((path, i) => path + "/" + libraries[i] + ".cmxa")
  // The PPX suites build concurrently in the default directory.
  const build = join(dir, "build")
  run(["dune", "build", "--build-dir", build, ...targets])
  const objects = paths.flatMap((path, i) => {
    const base = build + "/default/" + path + "/." + libraries[i] + ".objs/"
    return ["-I", base + "byte", "-I", base + "native", build + "/default/" + targets[i]]
  })
  run(["ocamlfind", "ocamlopt", "-package", "yojson,ocaml-signal", "-linkpkg", ...objects, source, "-o", binary])
  execFileSync(binary, [join(root, "test/fixtures/layout/containers.json")])
})
