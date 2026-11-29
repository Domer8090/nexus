import Foundation
import SwiftUI

/// The engine's JSON, decoded leniently: anything the native screens don't use is left out.
/// Shared by the Mac app and Nexus for iPhone (ios/).

struct Project: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let path: String
}

struct Command: Codable, Hashable {
  let label: String?
  let command: String?
}

struct Agent: Codable, Identifiable, Hashable {
  let id: String
  let displayName: String
  let kind: String?
  let vendor: String?
  let install: String?
  let auth: String?
  let authDetail: String?
  let version: String?
  let models: [String]?
  let nexusCapabilities: [String]?
  let loginCommand: Command?
  let installCommands: [Command]?

  var ready: Bool { install == "installed" && (auth == "authenticated" || auth == "not-required") && (kind != "local-runtime" || !(models ?? []).isEmpty) }
  var canBuild: Bool { ready && (nexusCapabilities ?? []).contains("edits-project") }
  var statusText: String {
    if install != "installed" { return "Not installed" }
    switch auth {
    case "authenticated": return "Signed in"
    case "not-required": return (models ?? []).isEmpty && kind == "local-runtime" ? "No models" : "Ready"
    case "needs-sign-in": return "Needs sign-in"
    default: return "Sign-in unknown"
    }
  }
}

struct Permissions: Codable, Hashable {
  let editFiles: Bool
  let runShell: Bool?
  let isolate: Bool?
}

struct Usage: Codable, Hashable {
  let inputTokens: Int?
  let outputTokens: Int?
  let cacheReadTokens: Int?
  let contextWindow: Int?
}

struct Session: Codable, Identifiable, Hashable {
  let id: String
  let workflowId: String?
  let projectId: String
  let agentId: String
  let role: String
  let title: String
  let brief: String
  let status: String
  let cwd: String
  let worktreeBranch: String?
  let permissions: Permissions
  let model: String?
  let usage: Usage?
  let error: String?
  let summary: String?
  let notice: String?
  let createdAt: String
  let startedAt: String?
  let endedAt: String?

  var live: Bool { ["running", "starting", "queued"].contains(status) }
  var done: Bool { ["completed", "applied"].contains(status) }
  var tokens: Int? {
    guard let u = usage else { return nil }
    let t = (u.inputTokens ?? 0) + (u.cacheReadTokens ?? 0) + (u.outputTokens ?? 0)
    return t > 0 ? t : nil
  }
}

struct Workflow: Codable, Identifiable, Hashable {
  let id: String
  let projectId: String
  let name: String
  let createdAt: String
  let sessions: [Session]?

  var state: RunState { RunState(sessions ?? []) }
}

/// One word for where a run stands, from its steps.
enum RunState: String {
  case working = "Working", waiting = "Waiting", failed = "Needs you", done = "Done", stopped = "Stopped", applied = "Applied"
  init(_ s: [Session]) {
    if s.contains(where: { $0.status == "running" || $0.status == "starting" }) { self = .working }
    else if s.contains(where: { $0.status == "queued" }) { self = .waiting }
    else if s.contains(where: { $0.status == "failed" }) { self = .failed }
    else if !s.isEmpty && s.allSatisfy({ $0.status == "applied" || $0.status == "discarded" }) { self = .applied }
    else if s.contains(where: { $0.status == "cancelled" }) && !s.contains(where: { $0.done }) { self = .stopped }
    else { self = .done }
  }
  var color: Color {
    switch self {
    case .working: return .accentColor
    case .waiting: return .secondary
    case .failed: return .red
    case .done, .applied: return .green
    case .stopped: return .orange
    }
  }
  var icon: String {
    switch self {
    case .working: return "circle.dotted.circle"
    case .waiting: return "clock"
    case .failed: return "exclamationmark.triangle.fill"
    case .done: return "checkmark.circle.fill"
    case .applied: return "checkmark.seal.fill"
    case .stopped: return "stop.circle"
    }
  }
}

struct AgentEvent: Codable, Identifiable, Hashable {
  let id: Int
  let kind: String
  let text: String
  let at: String
}

struct FileDiff: Codable, Hashable, Identifiable {
  let path: String
  let status: String
  let additions: Int
  let deletions: Int
  var id: String { path }
}

struct DiffResp: Codable {
  let patch: String?
  let files: [FileDiff]?
  let truncated: Bool?
  let error: String?
}

struct Explanation: Codable, Hashable {
  struct Term: Codable, Hashable { let term: String; let meaning: String }
  struct Quiz: Codable, Hashable { let q: String; let a: String }
  let summary: String
  let how: [String]
  let terms: [Term]
  let quiz: [Quiz]
  let engine: String
}

struct HelpReply: Codable, Hashable {
  struct Note: Codable, Hashable { let file: String; let text: String }
  let from: String
  let verdict: String
  let overall: String
  let notes: [Note]
  let at: String
}

struct HelpState: Codable, Hashable {
  let id: String
  let ask: String
  let replies: [HelpReply]
  let explanation: Explanation?
}

struct TalkMessage: Codable, Identifiable, Hashable {
  let id: Int
  let text: String
  let step: String?
  let read: Bool?
}

struct EngineSettings: Codable {
  let concurrency: Int?
  let mode: String?
  let keepAwake: Bool?
  let autoResets: Bool?
}

// MARK: helpers

extension String {
  /// "2026-11-25T07:36:49.870Z" as a Date.
  var isoDate: Date? {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f.date(from: self) ?? ISO8601DateFormatter().date(from: self)
  }
  /// Paths under the home folder as ~/...
  var tildePath: String {
    #if os(macOS)
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return hasPrefix(home) ? "~" + dropFirst(home.count) : self
    #else
    // On the phone the paths are the Mac's: /Users/<name>/... reads as ~/...
    return replacingOccurrences(of: #"^/Users/[^/]+"#, with: "~", options: .regularExpression)
    #endif
  }
  /// Markdown the agent wrote, without checklists or code fences, ready for Text.
  var cleanedReply: String {
    var s = replacingOccurrences(of: #"```[\s\S]*?(```|$)"#, with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: #"(?m)^\s*[-*] \[[ xX?]\].*$\n?"#, with: "", options: .regularExpression)
    s = s.replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
    return s.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// The agent's words arrive in small streamed pieces: joined, each reply reads as one block.
func mergeText(_ events: [AgentEvent]) -> [AgentEvent] {
  var out: [AgentEvent] = []
  for e in events {
    if e.kind == "text", let last = out.last, last.kind == "text" {
      out[out.count - 1] = AgentEvent(id: last.id, kind: "text", text: last.text + e.text, at: last.at)
    } else {
      out.append(e)
    }
  }
  return out
}

func compactTokens(_ n: Int) -> String {
  n < 1000 ? "\(n)" : n < 1_000_000 ? String(format: n < 10_000 ? "%.1fk" : "%.0fk", Double(n) / 1000) : String(format: "%.1fM", Double(n) / 1_000_000)
}

func took(_ from: String?, _ to: String?) -> String? {
  guard let a = from?.isoDate, let b = (to?.isoDate ?? (from == nil ? nil : Date())) else { return nil }
  let m = Int(b.timeIntervalSince(a) / 60)
  return m < 1 ? "under a minute" : m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
}

/// Markdown as styled text, falling back to plain text.
func markdown(_ s: String) -> AttributedString {
  (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}
