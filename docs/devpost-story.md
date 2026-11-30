## Inspiration

Students now build with AI coding agents, often alone. The agent writes code they can't explain, says "all tests pass" when nobody saw a test run, and there is nobody to ask: a friend who wants to help would need the same tools, the same accounts and the same project. AI tools usually answer this with another bot. We wanted to bring a person back in.

## What it does

Nexus runs the coding agents already on your computer (Claude Code, Codex) with your own sign-in, and puts people back in the loop.

- **Understand.** When a run finishes, Nexus checks the agent's claims (did a test actually run?), explains the change at your level, and asks three questions you should be able to answer.
- **Ask a friend.** One click saves a single HTML file with your question, the explanation and the code changes. Send it any way you already talk. Your friend, classmate or teacher opens it on any device, even a phone, with no account, no install and no network. Secrets are removed first.
- **Replies.** The friend leaves notes and praise and sends a reply back. You choose which notes the agent acts on.

You can use it three ways, all on one local engine:

- **Mac app**: the full Nexus interface, with Mac menus and shortcuts.
- **iPhone app**: pair by QR code, then watch runs, message an agent mid-run, review the diff and apply it, from anywhere. Same Wi-Fi goes straight to the Mac; any other network goes through an encrypted relay.
- **Terminal**: `nexus` shows every agent working side by side, the way each agent's own CLI shows it, and lets you message or stop the one in focus.

## What changed after real feedback

Two software engineers tried Nexus. They said it helped, but they wouldn't use it, for three reasons. We fixed all three:

1. **"It doesn't use the free limit resets."** Nexus can now spend one free Claude or Codex reset for you when a step hits its limit (opt-in, at most once per agent every 15 minutes), through each tool's own reset flow.
2. **"Messaging agents is slow, and I need a local model."** Messages now reach a working Claude Code agent mid-run in about a second, with no restart. Explanations use the hackathon's Backboard credits if you add the key, else Claude Haiku through your own Claude sign-in (about 2 seconds). No local model is needed.
3. **"I can't use it away from my desk."** We built the iPhone app and the relay.

## How we built it

- **Engine**: Next.js 16 and React 19 on the user's own machine, bound to 127.0.0.1. Agents run as child processes; Claude Code's stream-json input lets us send messages into a live run. Each run edits its own git worktree and waits for review before anything touches the project.
- **Mac app**: SwiftUI around the same interface, with Node.js bundled so people install nothing else.
- **iPhone app**: SwiftUI and CryptoKit. Every request is signed with HMAC-SHA256 and every body sealed with AES-256-GCM, using a key that travels only from screen to camera in the QR code.
- **Relay**: a small MQTT-over-WebSocket client we wrote in both TypeScript and Swift, meeting on a free public broker. The topic is derived from the pairing key, and the broker sees only ciphertext.
- **Terminal**: a zero-dependency Node script that reads the engine's live event stream and draws each agent the way its own CLI does.
- 121 automated tests (Vitest), and a GitHub Actions workflow that builds the Mac app and checks the iOS build on every release tag.

## Challenges we ran into

- Getting a message into an agent that is already working, without restarting it and losing its context.
- Using free limit resets safely: Claude's reset only exists inside Claude Code's own interactive screen, so Nexus drives that screen and refuses to touch folders Claude doesn't already trust.
- Reaching a laptop from a phone on cellular without asking anyone to make an account or open a port, while keeping everything end-to-end encrypted.
- Next.js loads some modules once per route, so the phone gateway and relay had to keep their state shared across copies.

## What we learned

- Asking for help has to cost the helper nothing: no account, no install, no setup. A single file that opens anywhere was the simplest way we found.
- Real users' "I wouldn't use it because..." was worth more than any feature list. All three complaints were fixable in days.
- Encryption, signing and replay protection for a phone link, from first principles.

## What's next

Put Nexus in front of more students and the friends who help them, and measure whether the help file gets answered.
