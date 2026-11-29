import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: Review and apply

/// The diff of one step, file by file, with Apply (all or chosen files) and Discard.
struct ReviewSheet: View {
  let session: Session
  let onChanged: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var diff: DiffResp?
  @State private var file: String?
  @State private var chosen: Set<String> = []
  @State private var error: String?
  @State private var actionError: String?
  @State private var busy = false
  @State private var confirmApply = false
  @State private var confirmDiscard = false

  private var canApply: Bool { session.worktreeBranch != nil && session.status != "applied" && session.status != "discarded" }
  private var files: [FileDiff] { diff?.files ?? [] }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Review changes").font(.title2.weight(.semibold))
          Text(session.title).foregroundStyle(.secondary).lineLimit(1)
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      .padding(18)
      Divider()
      if let e = diff?.error ?? error {
        ContentUnavailableView("Can't show the changes", systemImage: "exclamationmark.triangle", description: Text(e))
      } else if diff == nil {
        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if files.isEmpty {
        ContentUnavailableView("No changes", systemImage: "doc", description: Text("This step didn't change any file."))
      } else {
        HSplitView {
          List(selection: $file) {
            ForEach(files) { f in
              HStack(spacing: 8) {
                if canApply {
                  Toggle("", isOn: Binding(get: { chosen.contains(f.path) }, set: { on in if on { chosen.insert(f.path) } else { chosen.remove(f.path) } }))
                    .labelsHidden().toggleStyle(.checkbox)
                }
                VStack(alignment: .leading, spacing: 1) {
                  Text((f.path as NSString).lastPathComponent).lineLimit(1)
                  Text(f.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text("+\(f.additions)").foregroundStyle(.green).font(.caption.monospaced())
                Text("−\(f.deletions)").foregroundStyle(.red).font(.caption.monospaced())
              }
              .tag(f.path)
            }
          }
          .frame(minWidth: 260, idealWidth: 300)
          PatchView(patch: patchFor(file ?? files.first?.path ?? ""))
            .frame(minWidth: 420)
        }
        Divider()
        if let actionError {
          Label(actionError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.top, 10).textSelection(.enabled)
        }
        HStack {
          if diff?.truncated == true { Label("The diff is large and was cut off.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
          Spacer()
          if canApply {
            Button("Discard…", role: .destructive) { confirmDiscard = true }
            Button(chosen.count == files.count ? "Apply to Project" : "Apply \(chosen.count) of \(files.count) Files") { confirmApply = true }
              .buttonStyle(.borderedProminent).disabled(busy || chosen.isEmpty)
          } else {
            Text(session.status == "applied" ? "Already in your project." : "These changes were made directly in your project folder.").foregroundStyle(.secondary)
          }
        }
        .padding(14)
      }
    }
    .frame(minWidth: 900, idealWidth: 1000, minHeight: 600, idealHeight: 680)
    .task {
      do {
        let d = try await API.get("/api/sessions/\(session.id)/diff", as: DiffResp.self)
        diff = d
        chosen = Set((d.files ?? []).map(\.path))
        file = d.files?.first?.path
      } catch { self.error = error.localizedDescription }
    }
    .confirmationDialog(chosen.count == files.count ? "Apply these changes to your project?" : "Apply \(chosen.count) of \(files.count) files?", isPresented: $confirmApply) {
      Button("Apply") { run(["action": "apply", "confirm": true, "files": Array(chosen)]) }
    } message: { Text("Nexus copies the chosen files from the agent's branch into your project.") }
    .confirmationDialog("Discard this step's changes?", isPresented: $confirmDiscard) {
      Button("Discard", role: .destructive) { run(["action": "discard", "confirm": true]) }
    } message: { Text("The agent's branch and its changes are deleted. This can't be undone.") }
  }

  private func patchFor(_ path: String) -> String {
    guard let p = diff?.patch else { return "" }
    let chunks = p.components(separatedBy: "diff --git ")
    return chunks.first { $0.hasPrefix("a/\(path) ") }.map { "diff --git " + $0 } ?? ""
  }

  private func run(_ body: [String: Any]) {
    busy = true
    actionError = nil
    Task {
      defer { busy = false }
      do {
        try await API.send("/api/sessions/\(session.id)/action", body)
        onChanged()
        dismiss()
      } catch { actionError = error.localizedDescription }
    }
  }
}

struct PatchView: View {
  let patch: String
  var body: some View {
    ScrollView([.vertical, .horizontal]) {
      Text(styled).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).padding(14).frame(maxWidth: .infinity, alignment: .leading)
    }
    .background(Color(nsColor: .textBackgroundColor))
  }
  private var styled: AttributedString {
    var out = AttributedString()
    var body = false
    for line in patch.split(separator: "\n", omittingEmptySubsequences: false).prefix(4000) {
      if line.hasPrefix("@@") { body = true }
      if !body { continue }
      var a = AttributedString(line + "\n")
      if line.hasPrefix("+") { a.foregroundColor = .green; a.backgroundColor = Color.green.opacity(0.08) }
      else if line.hasPrefix("-") { a.foregroundColor = .red; a.backgroundColor = Color.red.opacity(0.08) }
      else if line.hasPrefix("@@") { a.foregroundColor = .secondary }
      out += a
    }
    return out
  }
}

// MARK: Ask a friend

struct HelpResp: Decodable {
  struct Engines: Decodable { let backboard: Bool; let local: Bool; let auto: Bool?; let first: String? }
  let help: HelpState?
  let engines: Engines?
}
func quickName(_ id: String?) -> String {
  switch id {
  case "backboard": return "Backboard"
  case "claude-code": return "Claude Haiku through your Claude sign-in"
  case "codex": return "Codex through your ChatGPT sign-in"
  case "ollama": return "Ollama on this Mac"
  default: return "your fastest model"
  }
}

struct PacketResp: Decodable { let help: HelpState; let html: String }
struct ExplainResp: Decodable { let explanation: Explanation }

/// Understand the change, send one file to a friend, and bring their reply back.
struct FriendSheet: View {
  let session: Session
  @Environment(\.dismiss) private var dismiss
  @State private var tab = 0
  @State private var help: HelpState?
  @State private var engines: HelpResp.Engines?
  @State private var reader = "beginner"
  @State private var explanation: Explanation?
  @State private var ask = ""
  @State private var reply = ""
  @State private var busy = false
  @State private var error: String?
  @State private var savedTo: URL?
  @State private var turned: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("Understand it, then ask a friend").font(.title2.weight(.semibold))
          Text("A friend, classmate or teacher reviews it from any device. No account, no app.").foregroundStyle(.secondary)
        }
        Spacer()
        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      .padding(18)
      Picker("Step", selection: $tab) {
        Text("1  Understand").tag(0)
        Text("2  Ask").tag(1)
        Text("3  Replies\(help?.replies.isEmpty == false ? " (\(help!.replies.count))" : "")").tag(2)
      }
      .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 18)
      Divider().padding(.top, 14)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          if let error { Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red) }
          switch tab {
          case 0: understand
          case 1: askTab
          default: replies
          }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .frame(width: 680, height: 600)
    .task { await load() }
  }

  private var understand: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Picker("Explain for", selection: $reader) {
          Text("Someone new to code").tag("beginner")
          Text("A teammate").tag("teammate")
          Text("A designer").tag("designer")
        }
        .frame(width: 280)
        Button { Task { await explain() } } label: {
          if busy { ProgressView().controlSize(.small) } else { Label("Explain This Change", systemImage: "graduationcap") }
        }
        .buttonStyle(.borderedProminent).disabled(busy || engines?.auto != true)
      }
      Text(engines?.auto == true ? "Uses \(quickName(engines?.first)), in about 5 seconds. Secrets and secret files are removed first." : "Sign in to Claude Code or Codex in Agents first. No local model is needed.").font(.callout).foregroundStyle(.secondary)
      if let x = explanation ?? help?.explanation {
        Text(x.summary).font(.title3)
        ForEach(Array(x.how.enumerated()), id: \.offset) { i, h in Text("\(i + 1). \(h)") }
        if !x.terms.isEmpty {
          DisclosureGroup("Words that may be new") {
            ForEach(x.terms, id: \.term) { t in (Text(t.term).bold() + Text(": \(t.meaning)")).frame(maxWidth: .infinity, alignment: .leading) }
          }
        }
        if !x.quiz.isEmpty {
          Text("Could you explain it to someone? Think of your answer, then open it.").font(.headline).padding(.top, 6)
          ForEach(x.quiz, id: \.q) { q in
            DisclosureGroup(q.q) { Text(q.a).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading) }
          }
        }
        Text("Explained by \(x.engine). It can be wrong; the code is the source.").font(.caption).foregroundStyle(.tertiary)
        Button("Next: Ask a Friend") { tab = 1 }
      }
    }
  }

  private var askTab: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("What would you like help with?").font(.headline)
      TextField("Does the sign-up page make sense to you?", text: $ask, axis: .vertical).lineLimit(2...5).textFieldStyle(.roundedBorder)
      Text("Your friend gets one file that opens in any browser, even on a phone. It holds the project name, the task\(help?.explanation != nil || explanation != nil ? ", the explanation" : "") and the code changes. Nexus hides what looks like a secret, but read it before you send it.")
        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button { Task { await packet() } } label: { Label("Save Help File…", systemImage: "square.and.arrow.down") }
          .buttonStyle(.borderedProminent).disabled(busy || ask.trimmingCharacters(in: .whitespaces).isEmpty)
        if let savedTo {
          ShareButton(url: savedTo)
          Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([savedTo]) }
        }
      }
      if savedTo != nil {
        Label("Saved. Send it with AirDrop, Messages or Mail. When they reply, open step 3.", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
      }
    }
  }

  private var replies: some View {
    VStack(alignment: .leading, spacing: 12) {
      ForEach(Array((help?.replies ?? []).enumerated()), id: \.offset) { _, r in
        VStack(alignment: .leading, spacing: 6) {
          Text("\(r.from): \(verdict(r.verdict))").font(.headline)
          if !r.overall.isEmpty { Text(r.overall) }
          ForEach(r.notes, id: \.self) { n in (Text(n.file).font(.callout.monospaced()) + Text(": \(n.text)")).foregroundStyle(.secondary) }
          if session.status != "discarded" && (!r.overall.isEmpty || !r.notes.isEmpty) {
            Button("Turn Into a Change") { Task { await turn(r) } }
          }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 10))
      }
      if let turned { Label(turned, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
      Text("Paste a reply").font(.headline)
      TextEditor(text: $reply).font(.callout.monospaced()).frame(height: 110)
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator)).disabled(help?.ask.isEmpty ?? true)
      Text(help?.ask.isEmpty ?? true ? "Save a help file on step 2 first." : "Your friend presses Copy reply or Save reply at the end of the file.").font(.callout).foregroundStyle(.secondary)
      HStack {
        Button("Add Reply") { Task { await addReply() } }.buttonStyle(.borderedProminent).disabled(busy || reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button("Load Reply File…") { loadReply() }.disabled(help?.ask.isEmpty ?? true)
      }
    }
  }

  private func verdict(_ v: String) -> String { v == "good" ? "Looks good" : v == "changes" ? "Would change something" : "Has a question" }

  private func load() async {
    if let r = try? await API.get("/api/sessions/\(session.id)/help", as: HelpResp.self) {
      help = r.help
      engines = r.engines
      if let h = r.help, !h.ask.isEmpty { ask = h.ask }
    }
  }

  private func explain() async {
    busy = true; error = nil
    defer { busy = false }
    do {
      let r = try await API.post("/api/sessions/\(session.id)/explain", ["reader": reader, "engine": "auto"], as: ExplainResp.self)
      explanation = r.explanation
      await load()
    } catch { self.error = error.localizedDescription }
  }

  private func packet() async {
    busy = true; error = nil
    defer { busy = false }
    do {
      let r = try await API.post("/api/sessions/\(session.id)/help", ["action": "packet", "ask": ask], as: PacketResp.self)
      help = r.help
      let p = NSSavePanel()
      p.allowedContentTypes = [.html]
      p.nameFieldStringValue = "Can you look at this.html"
      p.message = "Save the help file, then send it to a friend."
      guard p.runModal() == .OK, let url = p.url else { return }
      try r.html.write(to: url, atomically: true, encoding: .utf8)
      savedTo = url
    } catch { self.error = error.localizedDescription }
  }

  private func addReply() async {
    busy = true; error = nil
    defer { busy = false }
    do {
      let r = try await API.post("/api/sessions/\(session.id)/help", ["action": "reply", "text": reply], as: HelpResp.self)
      help = r.help
      reply = ""
    } catch { self.error = error.localizedDescription }
  }

  private func loadReply() {
    let p = NSOpenPanel()
    p.allowedContentTypes = [.json, .plainText]
    guard p.runModal() == .OK, let url = p.url, let t = try? String(contentsOf: url, encoding: .utf8) else { return }
    reply = t
  }

  private func turn(_ r: HelpReply) async {
    var t = "\(r.from) reviewed this change and said: \(r.overall.isEmpty ? verdict(r.verdict) : r.overall)"
    if !r.notes.isEmpty { t += "\n\nNotes on files:\n" + r.notes.map { "- \($0.file): \($0.text)" }.joined(separator: "\n") }
    t += "\n\nMake the changes they ask for. Keep everything else the same."
    do {
      try await API.send("/api/sessions/\(session.id)/action", ["action": "revise", "feedback": t])
      turned = "Sent to the agent. A new step started; watch it on the run."
    } catch { self.error = error.localizedDescription }
  }
}

/// The system share menu: AirDrop, Messages, Mail.
struct ShareButton: NSViewRepresentable {
  let url: URL
  func makeNSView(context: Context) -> NSButton {
    let b = NSButton(title: "Share…", target: context.coordinator, action: #selector(Coordinator.share(_:)))
    b.bezelStyle = .rounded
    b.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
    b.imagePosition = .imageLeading
    return b
  }
  func updateNSView(_ v: NSButton, context: Context) { context.coordinator.url = url }
  func makeCoordinator() -> Coordinator { Coordinator(url: url) }
  final class Coordinator: NSObject {
    var url: URL
    init(url: URL) { self.url = url }
    @objc func share(_ sender: NSButton) {
      NSSharingServicePicker(items: [url]).show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }
  }
}
