# Advanced mode compared with jcode and OpenCode

Written on 2026-11-25 from jcode's README and OAUTH.md (github.com/1jehuang/jcode) and the OpenCode site (opencode.ai). The aim is to take each tool's strengths into Nexus Advanced and avoid its weaknesses.

## What each one does well

| Strength | Seen in | Nexus Advanced now |
|---|---|---|
| Uses earned usage-limit resets so work continues | jcode (`/reset usage limits openai`) | Codex resets are spent through the installed Codex CLI's own app server, only after you confirm. Claude resets are used on claude.ai; then "I reset it, continue" starts the waiting steps |
| Agents learn when another agent changes a file they depend on | jcode swarm | A pane shows a warning when another session in the same project changed the same files in its own branch. One click tells the agent |
| A resume menu with a preview of each session | jcode | Cmd+P opens a search over every session with a preview of its last reply |
| A Build or Plan mode and the model, picked in the composer | OpenCode ("Build · Claude Opus 5.5") | New session has Build and Plan (Shift+Tab) and an agent picker with Auto. Plan sessions cannot edit files. Panes show "Plan ·" or "Build ·" |
| Esc to interrupt | OpenCode | Esc twice stops the focused session. The first press only shows a hint |
| Token and cache visibility | jcode (token optimization, cache-cold notice) | Each pane shows its token total and how much of the context window it used |
| Sessions, tabs, diffs and a built-in browser | OpenCode Desktop | Already in Nexus: split panes, review changes, and the app preview beside each terminal |

## Weaknesses Nexus avoids

| Weakness | Seen in | How Nexus avoids it |
|---|---|---|
| Auto-spends resets by default | jcode (OpenAI auto banked reset is on by default) | Nexus never spends a reset by itself. Each one needs a press and a confirmation |
| Reads OAuth tokens and calls private endpoints directly | jcode | Nexus never reads an agent's token. Codex makes the call with its own sign-in |
| Terminal-only interface with many commands to learn | jcode, OpenCode TUI | Keyboard shortcuts exist, but every action also has a visible button |
| API keys for each provider | OpenCode (200+ providers) | Agents use their own subscriptions and sign-ins. Nexus strips API-key variables |
| One agent's sessions only | Claude Code, Codex | Claude Code, Codex and local models run side by side in one workspace |

## Not built

- jcode's self-dev mode (the agent rebuilds the tool itself) and its RAM claims: Nexus drives the agents' own CLIs, so their memory use is theirs.
- OpenCode's mobile app: Nexus runs on this Mac only.
