import SwiftUI

/// One run: where it stands, a chat with the agent, and review when it's done.
struct RunDetail: View {
  let id: String
  @Environment(\.dismiss) private var dismiss
  @State private var name = ""
  @State private var sessions: [Session] = []
  @State private var events: [AgentEvent] = []
  @State private var sent: [Sent] = []
  @State private var text = ""
  @State private var note: String?
  @State private var busy = false
  @State private var reviewing: Session?
  @State private var loaded = false
  @FocusState private var typing: Bool

  struct Sent: Identifiable { let id = UUID(); let text: String }

  /// The step to watch: the one working now, else the newest that ran.
  private var focus: Session? {
    sessions.first { $0.status == "running" || $0.status == "starting" }
      ?? sessions.filter { $0.startedAt != nil }.sorted { ($0.startedAt ?? "") > ($1.startedAt ?? "") }.first
      ?? sessions.first
  }
  private var state: RunState { RunState(sessions) }
  private var reviewable: Session? { sessions.last { $0.status == "completed" && $0.permissions.editFiles } }

  var body: some View {
    VStack(spacing: 0) {
      topBar
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 12) {
            statusPanel
            if let r = reviewable {
              Button { reviewing = r } label: { Label("Review changes", systemImage: "doc.text.magnifyingglass") }.buttonStyle(PrimaryButton())
            }
            Label2("Conversation").padding(.top, 4)
            feed
            Color.clear.frame(height: 1).id("end")
          }
          .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: events.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
        .onChange(of: sent.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
      }
      composer
    }
    .background(NX.canvas.ignoresSafeArea())
    .toolbar(.hidden, for: .navigationBar)
    .sheet(item: $reviewing) { ReviewSheet(session: $0) }
    .task { await loop() }
  }

  private var topBar: some View {
    HStack(spacing: 10) {
      Button { dismiss() } label: {
        Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundStyle(NX.ink).frame(width: 36, height: 36)
          .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius)).overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
      }
      .accessibilityLabel("Back")
      Text(name).font(.system(size: 15, weight: .semibold)).foregroundStyle(NX.ink).lineLimit(1)
      Spacer()
      if state == .working || state == .waiting, let s = focus {
        Button { Task { await act(s, "cancel") } } label: {
          Label("Stop", systemImage: "stop.fill").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(NX.bad)
            .padding(.horizontal, 10).frame(height: 32).overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.bad.opacity(0.5)))
        }
      } else if state == .failed || state == .stopped, let s = focus {
        Button { Task { await act(s, "retry") } } label: {
          Label("Run again", systemImage: "arrow.clockwise").font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(NX.ink)
            .padding(.horizontal, 10).frame(height: 32).overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.lineStrong))
        }
      }
    }
    .padding(.horizontal, 16).padding(.vertical, 10)
    .overlay(alignment: .bottom) { Rectangle().fill(NX.line).frame(height: 1) }
  }

  private var statusPanel: some View {
    Panel {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Chip(text: state.rawValue, tint: state.tint, pulse: state == .working)
          Spacer()
          if let s = focus, let t = took(s.startedAt, s.endedAt) { Text(t).font(.system(size: 11, design: .monospaced)).foregroundStyle(NX.ink3) }
        }
        if let s = focus {
          HStack(spacing: 14) {
            Meta(label: "Agent", value: agentName(s.agentId))
            if let m = s.model { Meta(label: "Model", value: m) }
            if let t = s.tokens { Meta(label: "Tokens", value: compactTokens(t)) }
          }
          if let n = s.notice { Text(n).font(.footnote).foregroundStyle(NX.warn) }
          if s.status == "failed", let e = s.error { Text(e).font(.footnote).foregroundStyle(NX.bad) }
        } else if !loaded {
          ProgressView().tint(NX.ink2)
        }
        if state == .working {
          ProgressView().progressViewStyle(.linear).tint(NX.accent)
        }
      }
    }
  }

  /// The agent's words and tool use, then what you said from this phone.
  private var feed: some View {
    let items = Array(mergeText(events).suffix(150))
    return VStack(alignment: .leading, spacing: 8) {
      if items.isEmpty && sent.isEmpty && loaded {
        Text(state == .waiting ? "Waiting to start…" : "Nothing yet.").font(.footnote).foregroundStyle(NX.ink3)
      }
      ForEach(items) { e in Bubble(e: e, cwd: focus?.cwd ?? "") }
      if let s = focus, s.done, let sum = s.summary, items.isEmpty {
        AgentText(text: sum.cleanedReply)
      }
      ForEach(sent) { m in
        HStack {
          Spacer(minLength: 50)
          Text(m.text).font(.callout).foregroundStyle(NX.ink)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(NX.accentSoft, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(NX.accent.opacity(0.4)))
        }
      }
    }
  }

  private var composer: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let n = note { Text(n).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NX.ink2) }
      HStack(alignment: .bottom, spacing: 8) {
        TextField("", text: $text, prompt: Text(state == .working ? "Tell the agent…" : "Ask for a change…").foregroundStyle(NX.ink3), axis: .vertical)
          .lineLimit(1...5).focused($typing).foregroundStyle(NX.ink)
          .padding(.horizontal, 12).padding(.vertical, 10)
          .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
          .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(typing ? NX.accent : NX.lineStrong))
        Button { Task { await talk() } } label: {
          Image(systemName: busy ? "ellipsis" : "arrow.up").font(.system(size: 16, weight: .bold)).foregroundStyle(NX.accentInk)
            .frame(width: 42, height: 42).background(NX.accent, in: RoundedRectangle(cornerRadius: NX.radius))
        }
        .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
        .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
        .accessibilityLabel("Send")
      }
    }
    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
    .background(NX.canvas)
    .overlay(alignment: .top) { Rectangle().fill(NX.line).frame(height: 1) }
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
          events = Array((events + l.events.filter { ["text", "tool", "file", "error"].contains($0.kind) }).suffix(400))
        }
        loaded = true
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
      sent.append(Sent(text: t))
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

private struct Meta: View {
  let label: String
  let value: String
  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(label.uppercased()).font(.system(size: 9.5, weight: .medium, design: .monospaced)).tracking(0.6).foregroundStyle(NX.ink3)
      Text(value).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(NX.ink).lineLimit(1)
    }
  }
}

private struct AgentText: View {
  let text: String
  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Mark(size: 16).padding(5).background(NX.surface2, in: RoundedRectangle(cornerRadius: NX.radius))
      Text(markdown(text)).font(.callout).foregroundStyle(NX.ink).textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}

/// One line from the agent: its words as a message, tools and files as small mono rows.
struct Bubble: View {
  let e: AgentEvent
  let cwd: String
  var body: some View {
    let t = e.text.replacingOccurrences(of: cwd + "/", with: "")
    switch e.kind {
    case "text":
      let c = t.cleanedReply
      if !c.isEmpty { AgentText(text: c) }
    case "file":
      Row(icon: "doc.text", text: t.tildePath, tint: NX.ok)
    case "tool" where !["Write:", "Edit:", "MultiEdit:"].contains(where: { t.hasPrefix($0) }):
      Row(icon: "terminal", text: t, tint: NX.ink3)
    case "error":
      Row(icon: "exclamationmark.triangle", text: t, tint: NX.bad)
    default:
      EmptyView()
    }
  }

  struct Row: View {
    let icon: String
    let text: String
    let tint: Color
    var body: some View {
      HStack(spacing: 8) {
        Image(systemName: icon).font(.system(size: 11)).foregroundStyle(tint)
        Text(text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NX.ink2).lineLimit(2)
      }
      .padding(.horizontal, 10).padding(.vertical, 6)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
      .padding(.leading, 36)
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
    VStack(spacing: 0) {
      HStack {
        Text("Review changes").font(.system(size: 15, weight: .semibold)).foregroundStyle(NX.ink)
        Spacer()
        Button("Close") { dismiss() }.font(.system(.callout, design: .monospaced)).tint(NX.ink2)
      }
      .padding(16)
      .overlay(alignment: .bottom) { Rectangle().fill(NX.line).frame(height: 1) }
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if let e = error ?? diff?.error { Text(e).font(.footnote).foregroundStyle(NX.bad) }
          let files = diff?.files ?? []
          Label2(files.count == 1 ? "1 file" : "\(files.count) files")
          VStack(spacing: 0) {
            ForEach(files) { f in
              HStack {
                Text(f.path).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(NX.ink).lineLimit(1).truncationMode(.head)
                Spacer()
                Text("+\(f.additions)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NX.ok)
                Text("−\(f.deletions)").font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NX.bad)
              }
              .padding(.horizontal, 12).padding(.vertical, 10)
              if f.id != files.last?.id { Divider().overlay(NX.line) }
            }
          }
          .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
          .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
          if let p = diff?.patch, !p.isEmpty {
            Label2("Changes")
            ScrollView(.horizontal) {
              Text(colored(String(p.prefix(60_000)))).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).padding(12)
            }
            .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
            .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
          }
          if diff == nil && error == nil { ProgressView().tint(NX.ink2).frame(maxWidth: .infinity) }
        }
        .padding(16)
      }
      HStack(spacing: 10) {
        Button("Discard") { confirmDiscard = true }.buttonStyle(SecondaryButton()).disabled(busy)
        Button(busy ? "Applying…" : "Apply to project") { Task { await run(["action": "apply", "confirm": true]) } }
          .buttonStyle(PrimaryButton()).disabled(busy || (diff?.files ?? []).isEmpty)
      }
      .padding(16)
      .overlay(alignment: .top) { Rectangle().fill(NX.line).frame(height: 1) }
    }
    .background(NX.canvas.ignoresSafeArea())
    .confirmationDialog("Throw these changes away?", isPresented: $confirmDiscard, titleVisibility: .visible) {
      Button("Discard changes", role: .destructive) { Task { await run(["action": "discard", "confirm": true]) } }
    }
    .task {
      do { diff = try await Link.shared.get("/api/sessions/\(session.id)/diff", as: DiffResp.self) } catch { self.error = error.localizedDescription }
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
      if line.hasPrefix("+") && !line.hasPrefix("+++") { a.foregroundColor = NX.ok }
      else if line.hasPrefix("-") && !line.hasPrefix("---") { a.foregroundColor = NX.bad }
      else if line.hasPrefix("@@") || line.hasPrefix("diff ") { a.foregroundColor = NX.accent }
      else { a.foregroundColor = NX.ink2 }
      out += a
    }
    return out
  }
}
