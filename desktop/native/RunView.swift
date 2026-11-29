import AppKit
import SwiftUI

struct WorkflowResp: Decodable {
  struct W: Decodable { let id: String; let name: String; let brief: String? }
  let workflow: W
  let sessions: [Session]
}
struct LogResp: Decodable { let events: [AgentEvent]; let session: Session }
struct ViewResp: Decodable { let url: String? }
struct TalkResp: Decodable { let messages: [TalkMessage] }

/// One run: where each step stands, what the agent is doing right now, the result, and a place to talk.
struct RunView: View {
  let id: String
  @Environment(Store.self) private var store
  @State private var name = ""
  @State private var sessions: [Session] = []
  @State private var picked: String?
  @State private var error: String?
  @State private var review: Session?
  @State private var friend: Session?
  @State private var loaded = false

  private var lanes: [Session] { sessions.sorted { $0.createdAt < $1.createdAt } }
  private var allDone: Bool { !sessions.isEmpty && sessions.allSatisfy { $0.done || $0.status == "discarded" } && sessions.contains { $0.permissions.editFiles } }
  private var lastBuilder: Session? { lanes.last { $0.permissions.editFiles && $0.startedAt != nil && $0.done } }
  private var shown: Session? {
    if let p = picked, let s = lanes.first(where: { $0.id == p }) { return s }
    return lanes.first { $0.status == "failed" } ?? lanes.first { $0.status == "running" || $0.status == "starting" } ?? lanes.last
  }
  private var live: Bool { sessions.contains { $0.live } }

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          header
          if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
          if allDone, let last = lastBuilder {
            ResultCard(sessions: sessions, last: last, onReview: { review = last }, onFriend: { friend = last })
          }
          if lanes.count > 1 { steps }
          if let s = shown {
            StepPanel(session: s, onRetry: { act(s, "retry") }, onStop: { act(s, "cancel") })
              .id(s.id)
          } else if loaded {
            ContentUnavailableView("No steps", systemImage: "list.bullet")
          }
        }
        .padding(28)
        .frame(maxWidth: 1100, alignment: .leading)
        .frame(maxWidth: .infinity)
      }
      Divider()
      Composer(workflow: id, live: live, name: shown.map { store.agentName($0.agentId) } ?? "the agent")
    }
    .navigationTitle(name.isEmpty ? "Run" : name)
    .task {
      while !Task.isCancelled {
        await load()
        try? await Task.sleep(for: .seconds(live || !loaded ? 2 : 6))
      }
    }
    .sheet(item: $review) { s in ReviewSheet(session: s) { Task { await load() } } }
    .sheet(item: $friend) { s in FriendSheet(session: s) }
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(name).font(.system(size: 26, weight: .semibold)).lineLimit(2).textSelection(.enabled)
        let st = RunState(sessions)
        Label(st.rawValue, systemImage: st.icon).foregroundStyle(st.color).font(.callout)
      }
      Spacer()
      if let s = sessions.first(where: { $0.status == "running" || $0.status == "starting" }) {
        Button(role: .destructive) { act(s, "cancel") } label: { Label("Stop", systemImage: "stop.fill") }
          .keyboardShortcut(".", modifiers: .command)
          .help("Stop the step that is working (⌘.)")
      }
    }
  }

  private var steps: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(Array(lanes.enumerated()), id: \.element.id) { i, s in
          let on = s.id == shown?.id
          Button { picked = s.id } label: {
            HStack(spacing: 6) {
              StatusDot(status: s.status)
              Text("\(i + 1). \(s.title)").lineLimit(1)
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(on ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(on ? Color.accentColor : .clear))
          }
          .buttonStyle(.plain)
        }
      }
    }
  }

  private func load() async {
    do {
      let r = try await API.get("/api/workflows/\(id)", as: WorkflowResp.self)
      name = r.workflow.name
      sessions = r.sessions
      error = nil
    } catch { self.error = error.localizedDescription }
    loaded = true
  }

  private func act(_ s: Session, _ action: String) {
    Task {
      do { try await API.send("/api/sessions/\(s.id)/action", ["action": action]) } catch { self.error = error.localizedDescription }
      await load()
    }
  }
}

struct StatusDot: View {
  let status: String
  var body: some View {
    Circle().fill(color).frame(width: 8, height: 8)
      .symbolEffect(.pulse, isActive: status == "running")
  }
  var color: Color {
    switch status {
    case "running", "starting": return .accentColor
    case "completed", "applied": return .green
    case "failed": return .red
    case "cancelled", "discarded": return .orange
    default: return .secondary
    }
  }
}

/// The end of a build: what was made, how long it took, and the next step.
struct ResultCard: View {
  let sessions: [Session]
  let last: Session
  let onReview: () -> Void
  let onFriend: () -> Void
  @State private var url: URL?
  @State private var files: Int?

  var body: some View {
    let clean = (last.summary ?? "").cleanedReply
    let parts = split(clean)
    let steps = sessions.filter(\.done).count
    let start = sessions.compactMap(\.startedAt).min(), end = sessions.compactMap(\.endedAt).max()
    let toApply = last.worktreeBranch != nil && last.status != "applied"
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 10) {
        Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.green).fontWeight(.medium)
        if let t = took(start, end) { Text("Made in \(t)") }
        if let files { Text("\(files) file\(files == 1 ? "" : "s") changed") }
        Text("\(steps) step\(steps == 1 ? "" : "s")")
      }
      .font(.callout).foregroundStyle(.secondary)
      Text(parts.headline).font(.system(size: 22, weight: .semibold)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      if !parts.rest.isEmpty {
        Text(markdown(parts.rest)).font(.body).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
      }
      Text(toApply ? "Next: look it over, then copy it into your project. A friend can check it too." : url != nil ? "Next: try it, then ask a friend to look it over." : "Next: ask a friend, classmate or teacher to look it over.")
      HStack(spacing: 10) {
        if toApply {
          Button(action: onReview) { Label("Review and Apply", systemImage: "arrow.right") }.buttonStyle(.borderedProminent).controlSize(.large)
        } else if let url {
          Button { NSWorkspace.shared.open(url) } label: { Label("Try It", systemImage: "arrow.up.right.square") }.buttonStyle(.borderedProminent).controlSize(.large)
        }
        if !toApply && url == nil {
          Button(action: onFriend) { Label("Ask a Friend", systemImage: "person.2.fill") }.buttonStyle(.borderedProminent).controlSize(.large)
        } else {
          Button(action: onFriend) { Label("Ask a Friend", systemImage: "person.2") }.controlSize(.large)
        }
        if !toApply { Button("See the Changes", action: onReview).controlSize(.large) }
        Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: last.cwd)]) } label: { Label("Finder", systemImage: "folder") }
          .buttonStyle(.borderless).controlSize(.large)
      }
    }
    .padding(22)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
    .task(id: last.id) {
      if let v = try? await API.get("/api/view?session=\(last.id)", as: ViewResp.self), let u = v.url { url = URL(string: u) }
      if let d = try? await API.get("/api/sessions/\(last.id)/diff", as: DiffResp.self) { files = d.files?.count }
    }
  }

  private func split(_ s: String) -> (headline: String, rest: String) {
    guard let r = s.range(of: #"^[^\n]+?[.!?](\s|$)"#, options: .regularExpression) else { return (s.isEmpty ? "Finished" : String(s.prefix(160)), "") }
    let head = s[r].trimmingCharacters(in: .whitespaces)
    return (head, String(s[r.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines))
  }
}

/// One step's live output, newest at the bottom, with what to do when it fails.
struct StepPanel: View {
  let session: Session
  let onRetry: () -> Void
  let onStop: () -> Void
  @Environment(Store.self) private var store
  @State private var events: [AgentEvent] = []
  @State private var current: Session?

  var body: some View {
    let s = current ?? session
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 10) {
        StatusDot(status: s.status)
        Text(s.title).font(.headline).lineLimit(1)
        Text("\(s.role == "plan" ? "Plan · " : s.permissions.editFiles ? "Build · " : "")\(store.agentName(s.agentId))\(s.model.map { " \($0)" } ?? "")")
          .font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(1)
        Spacer()
        if let t = s.tokens { Text("\(compactTokens(t)) tokens").font(.callout.monospaced()).foregroundStyle(.secondary) }
        if let t = took(s.startedAt, s.endedAt) { Text(t).font(.callout.monospaced()).foregroundStyle(.secondary) }
      }
      .padding(14)
      Divider()
      if let notice = s.notice, s.error == nil {
        Label(notice, systemImage: "info.circle").font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading).background(Color.accentColor.opacity(0.1))
      }
      if let err = s.error {
        VStack(alignment: .leading, spacing: 8) {
          Label(s.status == "cancelled" ? "Stopped" : "This step failed", systemImage: "exclamationmark.triangle.fill").font(.headline).foregroundStyle(.red)
          Text(err).font(.callout.monospaced()).foregroundStyle(.secondary).lineLimit(6).textSelection(.enabled)
          Button(action: onRetry) { Label("Retry with \(store.agentName(s.agentId))", systemImage: "arrow.clockwise") }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(Color.red.opacity(0.08))
      }
      ScrollViewReader { proxy in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 6) {
            ForEach(mergeText(events)) { e in EventRow(e: e, cwd: s.cwd).frame(maxWidth: .infinity, alignment: .leading).id(e.id) }
            if s.live {
              HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s.status == "queued" ? "Waiting to start…" : "Working…").foregroundStyle(.secondary) }.padding(.top, 4)
            }
            Color.clear.frame(height: 1).id("end")
          }
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 260, maxHeight: 460)
        .onChange(of: events.count) { proxy.scrollTo("end", anchor: .bottom) }
      }
    }
    .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12))
    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
    .task(id: session.id) {
      var after = 0
      while !Task.isCancelled {
        if let r = try? await API.get("/api/advanced/log?id=\(session.id)&after=\(after)", as: LogResp.self) {
          if !r.events.isEmpty { events = Array((events + r.events).suffix(1500)); after = r.events.last!.id }
          current = r.session
          if !r.session.live && after > 0 && r.events.isEmpty { try? await Task.sleep(for: .seconds(6)); continue }
        }
        try? await Task.sleep(for: .seconds(1.2))
      }
    }
  }
}

struct EventRow: View {
  let e: AgentEvent
  let cwd: String
  var body: some View {
    let t = e.text.replacingOccurrences(of: cwd + "/", with: "")
    switch e.kind {
    case "text":
      let c = t.cleanedReply
      if !c.isEmpty { Text(markdown(c)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).padding(.vertical, 2) }
    case "tool" where ["Write:", "Edit:", "MultiEdit:"].contains(where: { t.hasPrefix($0) }):
      EmptyView()  // The file row right after says which file.
    case "tool":
      Label { Text(t).font(.callout.monospaced()).lineLimit(3).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "terminal").foregroundStyle(.secondary) }
    case "file":
      Label { Text(t.tildePath).font(.callout.monospaced()).lineLimit(1) } icon: { Image(systemName: "doc.text").foregroundStyle(.green) }
    case "error", "stderr":
      Label { Text(t).font(.callout.monospaced()).lineLimit(4) } icon: { Image(systemName: "exclamationmark.circle").foregroundStyle(.red) }
    case "thinking", "usage", "tool-result":
      EmptyView()
    default:
      if !t.hasPrefix("Started:") && !t.hasPrefix("Lean context") { Text(t).font(.caption).foregroundStyle(.tertiary).lineLimit(2) }
    }
  }
}

/// Talk to the run at any time: the agent reads it without losing its place.
struct Composer: View {
  let workflow: String
  let live: Bool
  let name: String
  @State private var text = ""
  @State private var sent: String?
  @State private var busy = false
  @FocusState private var focused: Bool

  var body: some View {
    HStack(spacing: 10) {
      TextField(live ? "Tell \(name) what to change. It reads this without losing its place." : "Ask for a change…", text: $text, axis: .vertical)
        .textFieldStyle(.plain)
        .lineLimit(1...5)
        .focused($focused)
        .onSubmit { Task { await send() } }
        .padding(10)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(focused ? Color.accentColor : Color.secondary.opacity(0.25)))
      Button { Task { await send() } } label: {
        if busy { ProgressView().controlSize(.small) } else { Image(systemName: "paperplane.fill") }
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      .help("Send (Return)")
    }
    .overlay(alignment: .topLeading) {
      if let sent { Text(sent).font(.caption).foregroundStyle(.secondary).offset(y: -18) }
    }
    .padding(14)
    .background(.bar)
  }

  private func send() async {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    busy = true
    defer { busy = false }
    do {
      try await API.send("/api/talk", ["workflow": workflow, "text": t, "now": true])
      text = ""
      sent = live ? "Sent. The agent reads it now." : "Sent. A follow-up step started."
    } catch {
      sent = error.localizedDescription
    }
  }
}
