# AGENTS

- MUST NOT disable compiler warnings
- MUST NOT use magic methods to cast types (e.g. `Obj.magic`)
- MUST NOT modify any dune file during development unless explicitly asked

See `.agents/skills/` for platform-specific development guides and `docs/agent-guide/` for design specifications.
- **Supported backends**: macOS desktop is served by the Apple SwiftUI backend; Android, iOS and Web/Melange remain maintained. Logseq keeps Electron for Windows/Linux desktop builds. Desktop migrations must preserve the Apple Swift packages, Android Gradle/JNI backend and mobile build/test tooling used by `logseq/mobile` and `logseq/logseq_journal`. Do not retire mobile backends without explicit approval.
- **Reactive API (mandatory)**: Always load `.agents/skills/lui-reactive/SKILL.md` before writing or editing view code that builds `Lui_elements`. Direct `dyn` calls are forbidden; `reactive` is the only reactive form.
- Avoid O(n²) `List` patterns such as `List.concat` and repeated `List.append` on large sequences; when the project already depends on the `rrbvec` package, use `Rrbvec` vectors instead.
- All PR descriptions and code comments must be written in English.
- Record every public API, wire-contract, default and event behavior change in `docs/api-migrations.md`, including compatibility rules and concrete migration examples for downstream applications.
- Do not commit downloaded third-party dependency trees, caches, build outputs or demo recordings. Use pinned dependencies and authorized forks, and review both staged files and the complete PR diff before pushing.

For OCaml Unicode, encoding, escaping, offsets or truncation, load [ocaml-unicode](.agents/skills/ocaml-unicode/SKILL.md) before editing or reviewing.

## UI/UX pull requests

Every pull request that changes UI or UX must include a before-and-after comparison video showing the experience before and after the change.

Attach the video to the PR description so it plays inline, for example:

```sh
gh pr create --title "..." --body-file pr-body.md --attach ./ui-ux-before-after.mp4
gh pr edit --body-file pr-body.md --attach ./ui-ux-before-after.mp4
```

Keep video files out of Git commits. Attach recordings to the pull request only; do not add them to the repository.
