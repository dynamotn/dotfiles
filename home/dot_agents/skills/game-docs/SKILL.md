---
name: game-docs
description: Use when writing or revising a game's design documents - pillars, a system's design (GDD), economy, factions, difficulty curve, levels, player journey, a technical design, a bug report or a post-mortem - picks the matching template and fills it from the game's own code and docs.
---

# Game design documents

Templates for the documents a game project keeps, from
[Claude Code Game Studios](https://github.com/donchitos/claude-code-game-studios)
(MIT, see `LICENSE`), at commit `abc0de79`.

## Pick the template

| Document | Template | Write it to |
|----------|----------|-------------|
| What the game must always be, and what it never is | `templates/game-pillars.md` | `design/gdd/game-pillars.md` |
| One system's rules, formulas, edge cases and tuning knobs | `templates/game-design-document.md` | `design/gdd/<system>.md` |
| Sources and sinks of every currency, prices, inflation | `templates/economy-model.md` | `design/gdd/economy.md` |
| A side, lord or faction: identity, strengths, AI behaviour | `templates/faction-design.md` | `design/gdd/factions/<name>.md` |
| How hard the game gets, and when | `templates/difficulty-curve.md` | `design/gdd/difficulty-curve.md` |
| A map, board or level | `templates/level-design-document.md` | `design/levels/<name>.md` |
| What the player feels from the first minute to the end | `templates/player-journey.md` | `design/gdd/player-journey.md` |
| How a system is built in code | `templates/technical-design-document.md` | `docs/architecture/<system>.md` |
| A bug found in play | `templates/bug-report.md` | the issue tracker, or `docs/bugs/` |
| What went right and wrong after a milestone | `templates/post-mortem.md` | `docs/post-mortems/<date>.md` |

When the project already keeps design docs elsewhere (one `DESIGN.md`, for
instance), follow its layout instead of the paths above, and use the template
for the sections only.

## Fill it

1. Read the template, and for a system GDD the matching section of
   `templates/guidance/game-design-document-guide.md`, one section at a time
   rather than the whole guide.
2. Fill each section from what the project already holds: its design docs,
   its code (constants, data files, rules) and its tests. A value the code
   sets is copied from the code, with the file it lives in.
3. Leave a section the project has no answer for as an open question in
   `## Open Questions`, never invented.
4. Drop a section that does not apply to this game (a turn-based board game
   has no `Game Feel` of frame timing, for one), and say so in one line.
5. Keep the project's own language rules: code and docs in the language the
   repository uses, player-facing text in the game's language.
