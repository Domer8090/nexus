import AppKit
import Foundation
import Observation

enum Route: Hashable {
  case newTask
  case run(String)
  case agents
  case settings
  case classic
}

/// App-wide state from the engine, refreshed every few seconds while the app runs.
@MainActor @Observable
final class Store {
  static let shared = Store()

  var ready = false
  var failure: (title: String, text: String)?
  var route: Route? = .newTask
  var projects: [Project] = []
  var projectId: String? {
    didSet { if let p = projectId { UserDefaults.standard.set(p, forKey: "projectId") } }
  }
  var agents: [Agent] = []
  var workflows: [Workflow] = []
  var settings: EngineSettings?
  var lastError: String?
  private var timer: Timer?

  var project: Project? { projects.first { $0.id == projectId } }
  var runs: [Workflow] { workflows.filter { projectId == nil || $0.projectId == projectId } }
  var runningCount: Int { workflows.reduce(0) { $0 + ($1.sessions ?? []).filter { $0.status == "running" || $0.status == "starting" }.count } }

  func start() {
    let e = Engine.shared
    e.onReady = { [weak self] _, _ in
      guard let self else { return }
      self.ready = true
      Task { await self.refresh(full: true) }
      self.timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
        Task { @MainActor in await Store.shared.refresh() }
      }
    }
    e.onFail = { [weak self] title, text in self?.failure = (title, text) }
    e.start()
  }

  func refresh(full: Bool = false) async {
    var errors: [String] = []
    if full || projects.isEmpty {
      do {
        projects = try await API.get("/api/projects", as: ProjectsResp.self).projects
        if projectId == nil || !projects.contains(where: { $0.id == projectId }) {
          let saved = UserDefaults.standard.string(forKey: "projectId")
          projectId = projects.first { $0.id == saved }?.id ?? projects.first?.id
        }
      } catch { errors.append(error.localizedDescription) }
    }
    if full || agents.isEmpty {
      do { agents = try await API.get("/api/agents", as: AgentsResp.self).agents } catch { errors.append(error.localizedDescription) }
      settings = try? await API.get("/api/settings", as: SettingsResp.self).settings
    }
    do { workflows = try await API.get("/api/workflows", as: Wrap<[Workflow]>.self).workflows } catch { errors.append(error.localizedDescription) }
    lastError = errors.first
  }

  func agentName(_ id: String) -> String { agents.first { $0.id == id }?.displayName ?? id }
}

struct Wrap<T: Decodable>: Decodable {
  let workflows: T
}
struct ProjectsResp: Decodable { let projects: [Project] }
struct AgentsResp: Decodable { let agents: [Agent] }
struct SettingsResp: Decodable { let settings: EngineSettings }
