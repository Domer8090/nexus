import SwiftUI
import UserNotifications

struct WorkflowsResp: Decodable { let workflows: [Workflow] }
struct ProjectsResp: Decodable { let projects: [Project] }
struct WorkflowResp: Decodable {
  struct W: Decodable { let id: String; let name: String }
  let workflow: W
  let sessions: [Session]
}
struct LogResp: Decodable { let events: [AgentEvent]; let session: Session }
struct AskResp: Decodable { let session: Session }
struct Hello: Decodable { let mac: String; let hosts: [String]? }

/// Everything the phone shows, refreshed every few seconds while the app is open.
@MainActor @Observable
final class PhoneStore {
  static let shared = PhoneStore()
  var paired = Link.shared.pairing != nil
  var macName = Link.shared.pairing?.mac ?? ""
  var runs: [Workflow] = []
  var projects: [Project] = []
  var error: String?
  var loaded = false
  /// "Wi-Fi" or "Relay": how the last request reached the Mac.
  var route = ""
  private var states: [String: RunState] = [:]
  private var hostsAsked = Date.distantPast
  private var poll: Task<Void, Never>?

  /// Pairs from a `nexus://pair?...` link (QR code, pasted, or tapped). Checks the Mac answers first.
  func pair(_ link: String) async -> String? {
    guard let p = Pairing(link: link) else { return "That isn't a Nexus pairing code. On the Mac open Settings, Phone, Pair a phone." }
    let before = Link.shared.pairing
    Link.shared.pairing = p
    do {
      let h = try await Link.shared.get("/phone/hello", as: Hello.self)
      if let hs = h.hosts { Link.shared.updateHosts(hs) }
      // The request above remembered which address answered.
      Vault.save(Link.shared.pairing ?? p)
      macName = h.mac
      paired = true
      start()
      // Asked only now, so the first screen is just pairing.
      _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
      return nil
    } catch {
      Link.shared.pairing = before
      return error.localizedDescription
    }
  }

  func unpair() {
    poll?.cancel()
    Vault.clear()
    Link.shared.pairing = nil
    paired = false
    runs = []
    projects = []
    loaded = false
  }

  func start() {
    poll?.cancel()
    poll = Task {
      while !Task.isCancelled {
        await refresh()
        try? await Task.sleep(for: .seconds(4))
      }
    }
  }

  func stop() { poll?.cancel() }

  func refresh() async {
    guard paired else { return }
    do {
      let w = try await Link.shared.get("/api/workflows", as: WorkflowsResp.self).workflows
      notifyChanges(w)
      runs = w.sorted { $0.createdAt > $1.createdAt }
      route = Link.shared.route
      // Over the relay, ask now and then for the Mac's current addresses, so the phone goes back to Wi-Fi when it can.
      if route == "Relay", Date().timeIntervalSince(hostsAsked) > 60 {
        hostsAsked = Date()
        if let h = try? await Link.shared.get("/phone/hello", as: Hello.self), let hs = h.hosts { Link.shared.updateHosts(hs) }
      }
      if projects.isEmpty { projects = (try? await Link.shared.get("/api/projects", as: ProjectsResp.self).projects) ?? [] }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
    loaded = true
  }

  /// A local notice when a run finishes or needs you, while the app is open (it doesn't poll in the background).
  private func notifyChanges(_ w: [Workflow]) {
    defer { states = Dictionary(uniqueKeysWithValues: w.map { ($0.id, $0.state) }) }
    guard !states.isEmpty else { return }
    for r in w {
      guard let was = states[r.id], was != r.state, was == .working || was == .waiting else { continue }
      guard r.state == .done || r.state == .failed else { continue }
      let c = UNMutableNotificationContent()
      c.title = r.state == .done ? "Done: \(r.name)" : "Needs you: \(r.name)"
      c.body = r.state == .done ? "Open it to review the changes." : "A step stopped. Open it to see why."
      UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: r.id, content: c, trigger: nil))
    }
  }
}

@main
struct NexusPhone: App {
  @State private var store = PhoneStore.shared
  @State private var pendingLink: String?
  @Environment(\.scenePhase) private var phase

  var body: some Scene {
    WindowGroup {
      Group {
        if store.paired { RunsView() } else { PairView() }
      }
      .environment(store)
      .preferredColorScheme(.dark)
      .tint(NX.accent)
      .onOpenURL { url in
        // A link pairs straight away only when nothing is paired; otherwise the person confirms first.
        if store.paired { pendingLink = url.absoluteString } else { Task { _ = await store.pair(url.absoluteString) } }
      }
      .alert("Pair with this Mac instead?", isPresented: Binding(get: { pendingLink != nil }, set: { if !$0 { pendingLink = nil } })) {
        Button("Pair") {
          let l = pendingLink ?? ""
          pendingLink = nil
          Task { _ = await store.pair(l) }
        }
        Button("Cancel", role: .cancel) { pendingLink = nil }
      } message: {
        Text("This replaces the Mac this phone is paired with now.")
      }
      .onChange(of: phase) { _, p in
        if p == .active { store.start() } else if p == .background { store.stop() }
      }
      .task { store.start() }
    }
  }
}
