# CSC Winter Sparkathon submission draft

<!-- Internal: delete this comment and every **YOU** marker before pasting into Devpost. Parts marked YOU must be in the team's own words. Submit by November 29: Devpost shows November 30, 12:00 AM PST, while the rules page says 12:00 PM. -->

## Project name

Nexus

## Problem

Students can now build with AI agents alone. They get code they can't explain, an agent that may say "done" when it isn't, and nobody to ask, because a friend would need the same tools, accounts and project to help.

## Who it is for

Students and beginners building with coding agents, and the friends, clubmates and teachers who want to help them.

## What it does

Nexus helps students support each other while they build with AI. One file lets any friend review AI-written code from a phone, and the student decides what the agent does next.

Nexus runs the coding agents on your computer and puts people back in the loop. It checks the agent's claims, explains the change at your level, and asks if you could explain it. Then Ask a friend makes one file anyone can open, even on a phone. They write notes and praise, and send a reply. You decide which parts the agent acts on.

## What changed after real feedback

Two software engineers tried it and said it helped, but they wouldn't use it because: it didn't use Claude or ChatGPT free resets by itself, messages to agents were slow and it needed a local model, and they couldn't use it away from the desk. We shipped all three:

- **Free resets, automatically** (opt-in): Nexus spends one free Claude reset (through Claude Code's own reset screen) or Codex reset (through the Codex app server) when a step hits a limit, at most once per agent every 15 minutes.
- **Fast, no local model**: messages reach a working Claude Code agent mid-run in about a second with no restart; explanations use the hackathon's Backboard credits, else Claude Haiku through your own sign-in (about 2 seconds).
- **Nexus for iPhone**: pair by QR code, then watch runs, message agents, review and apply changes from anywhere: straight over Wi-Fi, or through an encrypted relay on any other network, with no account. Requests are HMAC-signed and bodies AES-GCM encrypted.
- **A terminal view, too**: `nexus` shows every agent side by side the way each agent's own CLI shows it, and lets you message or stop the one in focus.

## How it meets the criteria

| Criterion | Where to look |
|---|---|
| Theme fit (connect and support) | Ask a friend on every finished run: a no-account file a friend reviews on a phone, and their reply goes back to the agent only with the student's approval |
| Learning | Understand step: plain explanation, terms, three questions. **YOU:** what you learned |
| Design | One flow: Understand, Ask, Replies. The friend needs no account or install |
| Creativity | AI review usually adds another bot. Nexus makes it easy to bring in a person |
| Functionality | Web, native Mac and iPhone apps on one engine; 121 automated tests; a `nexus` terminal command; `docs/sample-help-file.html` |
| Impact | Help can come from anyone with a browser. **YOU:** have two people try it and describe what happened |

## Tools and credits

Next.js, React, Tailwind CSS, SwiftUI, CryptoKit, AVFoundation, qrcode, MQTT over WebSocket (public EMQX/HiveMQ brokers as the relay), GitHub Actions, Zod, lucide-react, react-markdown, Vitest, SQLite; Claude Code, Codex CLI and Ollama (llama3.2:3b) as agents and models; Skills CLI and skills.sh; public npm and GitHub APIs; the Backboard API (optional; off without a key). <!-- Internal: list Backboard only if it ran live. --> Home sky adapted from mosaic-prompt-template by Kedhareswer Naidu (MIT).

## AI-use disclosure

Claude Code wrote much of the code, tests and documentation, including this draft, under the team's direction. Inside the app, Claude Code and Codex edit code, and Backboard, Claude Haiku, Codex or Ollama write explanations. **YOU:** say which decisions were yours and any other AI you used.

## Work from before the hackathon

The first commit in this repository is inside the hackathon period (October 29 to November 29). **YOU:** confirm, and list anything older.

## Team

**YOU:** names.

## Links

Code: https://github.com/Domer8090/nexus. **YOU:** add the 1 to 2 minute video.

## Video outline (90 seconds)

1. 0:00 The agent says "all tests pass". Proof checks show whether Nexus saw a test run.
2. 0:20 Explain the change for someone new to code. Answer one question.
3. 0:40 Save the help file. A friend opens it in Safari on a real phone and writes a note.
4. 1:05 Paste the reply, edit it, send it to the agent.
5. 1:15 On the iPhone: message the agent mid-run, then review and apply.
6. 1:25 Who it is for, and what you learned.
