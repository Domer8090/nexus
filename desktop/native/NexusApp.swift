import AppKit
import SwiftUI

@main
struct NexusApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
  @State private var store = Store.shared

  var body: some Scene {
    Window("Nexus", id: "main") {
      RootView()
        .environment(store)
        .frame(minWidth: 960, minHeight: 620)
    }
    .defaultSize(width: 1320, height: 860)
    .commands {
      CommandGroup(replacing: .newItem) {
        Button("New Task") { store.route = .newTask }.keyboardShortcut("n")
      }
      CommandGroup(after: .sidebar) {
        Button("Runs") { if let r = store.runs.first { store.route = .run(r.id) } }.keyboardShortcut("1")
        Button("Agents") { store.route = .agents }.keyboardShortcut("2")
        Button("Classic View") { store.route = .classic }.keyboardShortcut("3")
        Divider()
        Button("Refresh") { Task { await store.refresh(full: true) } }.keyboardShortcut("r")
      }
      CommandGroup(replacing: .help) {
        Button("Nexus on GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/Domer8090/nexus")!) }
      }
    }
    Settings {
      SettingsView().environment(store).frame(width: 560, height: 520)
    }
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ n: Notification) {
    NSApp.setActivationPolicy(.regular)
    Task { @MainActor in Store.shared.start() }
  }

  func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { false }

  func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
    let running = MainActor.assumeIsolated { Store.shared.runningCount }
    if running > 0 {
      let al = NSAlert()
      al.messageText = running == 1 ? "An agent is still working" : "\(running) agents are still working"
      al.informativeText = "Quitting stops them. Files they already wrote stay. Close the window instead to keep them going."
      al.addButton(withTitle: "Keep Working")
      al.addButton(withTitle: "Quit and Stop")
      if al.runModal() != .alertSecondButtonReturn { return .terminateCancel }
    }
    return .terminateNow
  }

  func applicationWillTerminate(_ n: Notification) {
    MainActor.assumeIsolated { Engine.shared.stop() }
  }
}

struct RootView: View {
  @Environment(Store.self) private var store

  var body: some View {
    if let f = store.failure {
      ContentUnavailableView {
        Label(f.title, systemImage: "exclamationmark.triangle")
      } description: {
        Text(f.text).textSelection(.enabled)
      } actions: {
        Button("Quit") { NSApp.terminate(nil) }
      }
    } else if !store.ready {
      VStack(spacing: 14) {
        ProgressView().controlSize(.large)
        Text("Starting Nexus…").foregroundStyle(.secondary)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      MainView()
    }
  }
}

struct MainView: View {
  @Environment(Store.self) private var store

  var body: some View {
    @Bindable var store = store
    NavigationSplitView {
      Sidebar()
        .navigationSplitViewColumnWidth(min: 230, ideal: 260, max: 340)
    } detail: {
      Group {
        switch store.route {
        case .newTask, .none: NewTaskView()
        case .run(let id): RunView(id: id).id(id)
        case .agents: AgentsView()
        case .settings: SettingsView()
        case .classic: ClassicView()
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .toolbar {
      ToolbarItem(placement: .navigation) { ProjectMenu() }
      ToolbarItem(placement: .primaryAction) {
        Button { store.route = .newTask } label: { Label("New Task", systemImage: "square.and.pencil") }
          .help("New task (⌘N)")
      }
    }
  }
}

struct ProjectMenu: View {
  @Environment(Store.self) private var store
  var body: some View {
    Menu {
      ForEach(store.projects) { p in
        Button { store.projectId = p.id } label: {
          if p.id == store.projectId { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
        }
      }
      Divider()
      Button("Add Project Folder…") { addProject() }
    } label: {
      Label(store.project?.name ?? "Choose a project", systemImage: "folder").labelStyle(.titleAndIcon)
    }
    .help(store.project?.path.tildePath ?? "Pick the folder agents work in")
  }

  private func addProject() {
    let p = NSOpenPanel()
    p.canChooseDirectories = true
    p.canChooseFiles = false
    p.canCreateDirectories = true
    p.prompt = "Add Project"
    p.message = "Agents work in the folder you choose."
    guard p.runModal() == .OK, let url = p.url else { return }
    Task {
      do {
        let r = try await API.post("/api/projects", ["path": url.path], as: AddProjectResp.self)
        await store.refresh(full: true)
        store.projectId = r.project.id
      } catch {
        let a = NSAlert()
        a.messageText = "That folder couldn't be added"
        a.informativeText = error.localizedDescription
        a.runModal()
      }
    }
  }
}

struct AddProjectResp: Decodable { let project: Project }

struct Sidebar: View {
  @Environment(Store.self) private var store

  var body: some View {
    @Bindable var store = store
    List(selection: $store.route) {
      Label("New Task", systemImage: "square.and.pencil").tag(Route.newTask)
      Section("Runs") {
        if store.runs.isEmpty {
          Text("No runs yet").foregroundStyle(.tertiary)
        }
        ForEach(store.runs.prefix(40)) { w in
          RunRow(w: w).tag(Route.run(w.id))
        }
      }
      Section("Nexus") {
        Label("Agents", systemImage: "person.2").tag(Route.agents)
        Label("Settings", systemImage: "gearshape").tag(Route.settings)
        Label("Classic View", systemImage: "rectangle.on.rectangle").tag(Route.classic)
      }
    }
    .listStyle(.sidebar)
    .safeAreaInset(edge: .bottom) {
      if let e = store.lastError {
        Label(e, systemImage: "wifi.exclamationmark").font(.caption).foregroundStyle(.orange).padding(10).frame(maxWidth: .infinity, alignment: .leading)
      } else if store.runningCount > 0 {
        Label("\(store.runningCount) working", systemImage: "circle.fill").font(.caption).foregroundStyle(.secondary).symbolEffect(.pulse).padding(10).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}

struct RunRow: View {
  let w: Workflow
  var body: some View {
    let st = w.state
    HStack(spacing: 8) {
      Image(systemName: st.icon).foregroundStyle(st.color).symbolEffect(.pulse, isActive: st == .working).frame(width: 16)
      VStack(alignment: .leading, spacing: 1) {
        Text(w.name).lineLimit(1)
        Text("\(st.rawValue) · \(relative(w.createdAt))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
    }
    .padding(.vertical, 2)
  }
}

func relative(_ iso: String) -> String {
  guard let d = iso.isoDate else { return "" }
  let f = RelativeDateTimeFormatter()
  f.unitsStyle = .abbreviated
  return f.localizedString(for: d, relativeTo: Date())
}
