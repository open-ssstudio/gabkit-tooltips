# gabkit-tooltips agent guide

Rules for agents working on this package. Claude Code reads this through `CLAUDE.md`. The machine-wide doctrine still applies.

| Fact | Owner |
|---|---|
| What a game writes and calls, kinds, cost | `README.md` |
| The tooltip core this module sits on (`Hooks.link`, `SourceInfo.text_links`, `Fill.text`, the session) | `docs/ui-stack.md` "Global tooltip (U12)" in GabKit |
| Loc table, link file, catalog | `docs/loc.md` in GabKit |

| Path | What |
|---|---|
| `src/keywords.zig` | `Keywords`, `Entry`, `Kind`: tables, lookups, the fill, links and link-name callbacks |
| `src/keywords_test.zig` | tests over a real `Controls`, text engine and catalog |
| `ui/KeywordCard.ui.zon` | the default card a game copies and reskins |
| `demo/` | the demo (`demo.zig`), its screen and loc table, also the fixtures of the tests |

- Game rules never live here. This package adds no input, placement or card logic: that is GabKit's tooltip core.
- Zero allocation per event once warm. No clock, no `Rng`.
- Every build and test: on lapfed with `~/ws/gabkit-release-0.2.0/artifacts/wave1/remote-build zig build ...` (the GabKit worktree must sit beside this repo on lapfed).
- Commit only when asked. No remote.
