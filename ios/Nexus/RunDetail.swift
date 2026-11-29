import SwiftUI

/// One run: where it stands, what the agent is saying, a box to talk to it, and review when done.
struct RunDetail: View {
  let id: String
  @State private var name = ""
  @State private var sessions: [Session] = []
  @State private var events: [AgentEvent] = []
  @State private var text = ""
  @State private var note: String?
  @State private var busy = false
  @State private var reviewing: Session?
  @State private var error: String?

  /// The step to watch: the one working now, else the newest that ran.
  private var focus: Session? {
    sessions.first { $0.status == "running" || $0.status == "starting" }
      ?? sessions.filter { $0.startedAt != nil }.sorted { ($0.startedAt ?? "") > ($1.startedAt ?? "") }.first
      ?? sessions.first
  }
  private var state: RunState { RunState(sessions) }
  private var merged: [AgentEvent] { mergeText(events) }
  private var reviewable: Session? { sessions.last { $0.status == "completed" && $0.permissions.editFiles } }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          header
          if let s = focus, let n = s.notice { Label(n, systemImage: "clock").font(.callout).foregroundStyle(.secondary) }
          if let s = focus, s.status == "failed", let e = s.error { Label(e, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.red) }
          if let r = reviewable {
            Button { reviewing = r } label: { Label("Review changes", systemImage: "doc.text.magnifyingglass").frame(maxWidth: .infinity) }
              .buttonStyle(.borderedProminent).controlSize(.large)
          }
          feed
          Color.clear.frame(height: 1).id("end")
        }
        .padding()
      }
      .onChange(of: events.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
    }
    .safeAreaInset(edge: .bottom) { composer }
    .navigationTitle(name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if state == .working || state == .waiting, let s = focus {
        Button(role: .destructive) { Task { await act(s, "cancel") } } label: { Image(systemName: "stop.fill") }.accessibilityLabel("Stop")
      } else if state == .failed || state == .stopped, let s = focus {
        Button { Task { await act(s, "retry") } } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel("Run again")
      }
    }
    .sheet(item: $reviewing) { ReviewSheet(session: $0) }
    .task { await loop() }
  }

  private var header: some View {
    HStack(spacing: 10) {
      Image(systemName: state.icon).foregroundStyle(state.color).symbolEffect(.pulse, isActive: state == .working).font(.title2)
      VStack(alignment: .leading, spacing: 2) {
        Text(state.rawValue).font(.headline)
        if let s = focus {
          Text([s.agentId == "claude-code" ? "Claude Code" : s.agentId == "codex" ? "Codex" : s.agentId, s.model, took(s.startedAt, s.endedAt)].compactMap { $0 }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
        }
      }
    }
  }

  private var feed: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(merged.suffix(120)) { e in Bubble(e: e, cwd: focus?.cwd ?? "") }
      if let s = focus, s.done, let sum = s.summary, events.isEmpty {
        Text(markdown(sum.cleanedReply)).font(.body)
      }
    }
  }

  private var composer: some View {
    VStack(spacing: 6) {
      if let n = note { Text(n).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
      HStack(alignment: .bottom) {
        TextField(state == .working ? "Tell the agent…" : "Ask for a change…", text: $text, axis: .vertical).lineLimit(1...5)
          .padding(10).background(.background.secondary, in: RoundedRectangle(cornerRadius: 18))
        Button { Task { await talk() } } label: { Image(systemName: "arrow.up.circle.fill").font(.system(size: 32)) }
          .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .padding(.horizontal).padding(.vertical, 8)
    .background(.bar)
  }

  private func loop() async {
    var after = 0
    var watching = ""
    while !Task.isCancelled {
      do {
        let r = try await Link.shared.get("/api/workflows/\(id)", as: WorkflowResp.self)
        name = r.workflow.name
        sessions = r.sessions
        if let s = focus {
          if s.id != watching {
            watching = s.id
            after = 0
            events = []
          }
          let l = try await Link.shared.get("/api/advanced/log?id=\(s.id)&after=\(after)", as: LogResp.self)
          if let last = l.events.last { after = last.id }
          events = Array((events + l.events.filter { ["text", "tool", "file", "error", "system"].contains($0.kind) }).suffix(400))
        }
        error = nil
      } catch {
        note = error.localizedDescription
      }
      try? await Task.sleep(for: .seconds(state == .working ? 1.5 : 5))
    }
  }

  private func talk() async {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty else { return }
    busy = true
    defer { busy = false }
    let live = state == .working
    do {
      try await Link.shared.send("/api/talk", ["workflow": id, "text": t, "now": true])
      text = ""
      note = live ? "Sent. The agent reads it at its next step." : "Sent. A follow-up step started."
      UINotificationFeedbackGenerator().notificationOccurred(.success)
    } catch {
      note = error.localizedDescription
    }
  }

  private func act(_ s: Session, _ action: String) async {
    do { try await Link.shared.send("/api/sessions/\(s.id)/action", ["action": action]) } catch { note = error.localizedDescription }
  }
}

/// One line from the agent, shaped like a chat: its words as text, tools and files as small rows.
struct Bubble: View {
  let e: AgentEvent
  let cwd: String
  var body: some View {
    let t = e.text.replacingOccurrences(of: cwd + "/", with: "")
    switch e.kind {
    case "text":
      let c = t.cleanedReply
      if !c.isEmpty { Text(markdown(c)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
    case "file":
      Label(t.tildePath, systemImage: "doc.text").font(.caption.monospaced()).foregroundStyle(.green).lineLimit(1)
    case "tool" where !["Write:", "Edit:", "MultiEdit:"].contains(where: { t.hasPrefix($0) }):
      Label(t, systemImage: "terminal").font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(2)
    case "error":
      Label(t, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.red)
    case "system" where t.hasPrefix("Sent to the agent") || t.hasPrefix("Continuing") || t.contains("reset"):
      Text(t).font(.caption).foregroundStyle(.secondary)
    default:
      EmptyView()
    }
  }
}

/// The changes a step made, file by file, with Apply and Discard.
struct ReviewSheet: View {
  let session: Session
  @Environment(\.dismiss) private var dismiss
  @State private var diff: DiffResp?
  @State private var error: String?
  @State private var busy = false
  @State private var confirmDiscard = false

  var body: some View {
    NavigationStack {
      List {
        if let e = error ?? diff?.error { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.red) }
        Section((diff?.files?.count ?? 0) == 1 ? "1 file" : "\(diff?.files?.count ?? 0) files") {
          ForEach(diff?.files ?? []) { f in
            HStack {
              Text(f.path).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
              Spacer()
              Text("+\(f.additions)").foregroundStyle(.green).font(.caption.monospaced())
              Text("−\(f.deletions)").foregroundStyle(.red).font(.caption.monospaced())
            }
          }
        }
        if let p = diff?.patch, !p.isEmpty {
          Section("Changes") {
            ScrollView(.horizontal) {
              Text(colored(String(p.prefix(60_000)))).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
            }
          }
        }
      }
      .overlay { if diff == nil && error == nil { ProgressView() } }
      .navigationTitle("Review")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
        ToolbarItem(placement: .bottomBar) {
          Button("Discard", role: .destructive) { confirmDiscard = true }.disabled(busy)
        }
        ToolbarItem(placement: .bottomBar) {
          Button { Task { await run(["action": "apply", "confirm": true]) } } label: { Text(busy ? "Applying…" : "Apply to project").bold() }
            .buttonStyle(.borderedProminent).disabled(busy || (diff?.files ?? []).isEmpty)
        }
      }
      .confirmationDialog("Throw these changes away?", isPresented: $confirmDiscard, titleVisibility: .visible) {
        Button("Discard changes", role: .destructive) { Task { await run(["action": "discard", "confirm": true]) } }
      }
      .task {
        do { diff = try await Link.shared.get("/api/sessions/\(session.id)/diff", as: DiffResp.self) } catch { self.error = error.localizedDescription }
      }
    }
  }

  private func run(_ body: [String: Any]) async {
    busy = true
    defer { busy = false }
    do {
      try await Link.shared.send("/api/sessions/\(session.id)/action", body)
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      dismiss()
    } catch {
      self.error = error.localizedDescription
    }
  }

  private func colored(_ patch: String) -> AttributedString {
    var out = AttributedString()
    for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
      var a = AttributedString(line + "\n")
      if line.hasPrefix("+") && !line.hasPrefix("+++") { a.foregroundColor = .green }
      else if line.hasPrefix("-") && !line.hasPrefix("---") { a.foregroundColor = .red }
      else if line.hasPrefix("@@") || line.hasPrefix("diff ") { a.foregroundColor = .secondary }
      out += a
    }
    return out
  }
}
