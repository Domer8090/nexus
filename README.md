<p align="center"><img src="docs/media/thumbnail.png" alt="Nexus" width="720"></p>

<h1 align="center">Nexus</h1>

<p align="center"><b>Your coding agents do the work. A real person helps you understand it.</b></p>

<p align="center">
  <a href="https://github.com/Domer8090/nexus/releases/latest"><b>Download for Mac</b></a> ·
  <a href="#terminal">Terminal</a> ·
  <a href="#iphone">iPhone</a> ·
  <a href="docs/DETAILS.md">Full reference</a>
</p>

---

AI agents write code you can't explain, say "all tests pass" when no test ran, and leave you with nobody to ask. Nexus runs the agents already on your Mac (**Claude Code**, **Codex**) with your own sign-in, checks what they claim, and makes it easy to pull a friend in.

## What it does

| | |
|---|---|
| **Proof checks** | Did a test actually run? Did the agent delete one? Nexus reads the diff and the commands and flags it. |
| **Understand** | A plain explanation at your level, plus three questions you should be able to answer. |
| **Ask a friend** | One HTML file with your question and the change. Opens on any phone. No account, no install, secrets removed. |
| **Talk mid-run** | Your message reaches a working Claude Code agent in about a second. No restart. |
| **Free resets** | Hit a limit? Nexus spends one free Claude or Codex reset for you (opt-in). |
| **Safe by default** | Each run edits its own git worktree. Nothing touches your project until you press Apply. |

<p align="center"><img src="docs/media/help-file.png" alt="A help file open on a phone" width="640"></p>

## Get it

**Mac.** Download `Nexus.dmg` from [Releases](https://github.com/Domer8090/nexus/releases/latest) and drag it to Applications. Node.js is bundled. First launch: right-click, Open (the app isn't notarized).

**From source.**

```bash
npm install && npm run app
```

You need Claude Code or Codex, signed in with your own account. No API keys. No local model.

## Terminal

The agents themselves, side by side, drawn the way each one's own CLI draws them.

<p align="center"><img src="docs/media/terminal.png" alt="nexus in a terminal" width="720"></p>

```
nexus              live split view: tab to focus, enter to message, x to stop, r for raw output
nexus ls           every step, working ones first
nexus tail 1       stream one step (--raw for process output)
nexus say 1 ...    message an agent
nexus stop 1       stop it
```

Install it from the Mac app (**Nexus → Install Terminal Command…**) or with `npm link`.

## iPhone

Pair by QR code, then watch runs, message agents, and review and apply diffs from anywhere. Same Wi-Fi goes straight to the Mac; anywhere else goes through an end-to-end encrypted relay (HMAC-SHA256 signed, AES-256-GCM sealed; the broker sees only ciphertext). Build it from `ios/Nexus.xcodeproj` in Xcode.

## Three modes

- **Beginner**: guided screens, no terminals.
- **Advanced**: a terminal multiplexer for agents with split panes, raw output, process trees, and a live project map.
- **Hackathon**: deadline and rubric in, then PRD, build, test, polish, submission and judge.

## Built with

Next.js 16 · React 19 · SwiftUI · CryptoKit · SQLite · MQTT over WebSocket · Vitest (121 tests) · GitHub Actions

```bash
npm run typecheck && npm run lint && npm test
```

## Privacy

Everything runs on `127.0.0.1` and lives in `~/.nexus`. Agents never get API keys. Logs redact secrets. Installs, applies and resets each need your approval.

---

<p align="center">Want every detail? Agents, skills, token savings, security, architecture: <a href="docs/DETAILS.md"><b>docs/DETAILS.md</b></a></p>
