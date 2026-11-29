import AppKit
import Foundation

/// Starts the Nexus engine (the same local server the web UI uses) and stops it with the app.
/// The engine prints `NEXUS_READY <port> <token>`; the token is a fresh secret for this launch,
/// and every request from this app carries it.
@MainActor
final class Engine {
  static let shared = Engine()
  private let server = Process()
  private let hold = Pipe()
  private var buf = ""
  private(set) var base: URL?
  private(set) var token = ""
  var quitting = false
  var onReady: ((URL, String) -> Void)?
  var onFail: ((String, String) -> Void)?

  func findNode() -> String? {
    let fm = FileManager.default
    // The release build carries its own Node, so nothing needs installing.
    if let bundled = Bundle.main.resourceURL?.appendingPathComponent("node/bin/node").path, fm.isExecutableFile(atPath: bundled), nodeOK(bundled) { return bundled }
    let home = fm.homeDirectoryForCurrentUser.path
    var paths = ["/opt/homebrew/bin/node", "/usr/local/bin/node", "\(home)/.volta/bin/node", "\(home)/.local/bin/node"]
    let nvm = "\(home)/.nvm/versions/node"
    paths += ((try? fm.contentsOfDirectory(atPath: nvm)) ?? []).sorted { $0.compare($1, options: .numeric) == .orderedDescending }.map { "\(nvm)/\($0)/bin/node" }
    return paths.first { fm.isExecutableFile(atPath: $0) && nodeOK($0) }
  }

  private func nodeOK(_ path: String) -> Bool {
    let p = Process(), out = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = ["-e", "const [a,b]=process.versions.node.split('.').map(Number);process.exit(a>22||(a===22&&b>=13)?0:1)"]
    p.standardOutput = out
    p.standardError = out
    guard (try? p.run()) != nil else { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
  }

  func start() {
    // For development: NEXUS_ENGINE=http://127.0.0.1:3000 and NEXUS_TOKEN attach to a running engine.
    let env = ProcessInfo.processInfo.environment
    if let u = env["NEXUS_ENGINE"], let url = URL(string: u) {
      base = url
      token = env["NEXUS_TOKEN"] ?? ""
      onReady?(url, token)
      return
    }
    guard let node = findNode() else {
      onFail?("Nexus needs Node.js 22.13 or newer", "Install it from nodejs.org or with Homebrew (brew install node), then open Nexus again.")
      return
    }
    let res = Bundle.main.resourceURL!
    server.executableURL = URL(fileURLWithPath: node)
    // Optional settings such as BACKBOARD_API_KEY live in ~/.nexus/.env, never inside the app.
    let dotenv = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nexus/.env").path
    server.arguments = (FileManager.default.fileExists(atPath: dotenv) ? ["--env-file=\(dotenv)"] : []) + [res.appendingPathComponent("boot.cjs").path]
    let out = Pipe()
    server.standardOutput = out
    server.standardError = out
    server.standardInput = hold
    out.fileHandleForReading.readabilityHandler = { h in
      let d = h.availableData
      guard !d.isEmpty else { h.readabilityHandler = nil; return }
      let s = String(decoding: d, as: UTF8.self)
      Task { @MainActor in Engine.shared.read(s) }
    }
    server.terminationHandler = { _ in
      Task { @MainActor in
        let e = Engine.shared
        if !e.quitting { e.onFail?("The Nexus engine stopped", String(e.buf.suffix(600))) }
      }
    }
    do { try server.run() } catch { onFail?("Nexus could not start", error.localizedDescription) }
  }

  private func read(_ s: String) {
    buf = String((buf + s).suffix(6000))
    guard base == nil, let r = buf.range(of: #"NEXUS_READY \d+ [0-9a-f]+\n"#, options: .regularExpression) else { return }
    let parts = buf[r].split(separator: " ")
    let port = String(parts[1]), tok = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
    let url = URL(string: "http://127.0.0.1:\(port)")!
    base = url
    token = tok
    onReady?(url, tok)
  }

  func stop() {
    quitting = true
    try? hold.fileHandleForWriting.close()
    if server.isRunning { server.terminate() }
  }
}

struct APIError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}

/// JSON calls to the engine. Errors carry the engine's own plain message.
enum API {
  @MainActor static func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 120) async throws -> Data {
    guard let base = Engine.shared.base, let url = URL(string: path, relativeTo: base) else { throw APIError(message: "Nexus is still starting.") }
    var r = URLRequest(url: url)
    r.httpMethod = body == nil ? method : (method == "GET" ? "POST" : method)
    r.timeoutInterval = timeout
    r.cachePolicy = .reloadIgnoringLocalCacheData
    r.setValue(Engine.shared.token, forHTTPHeaderField: "x-nexus-native")
    if let body {
      r.setValue("application/json", forHTTPHeaderField: "content-type")
      r.httpBody = try JSONSerialization.data(withJSONObject: body)
    }
    let (data, resp): (Data, URLResponse)
    do { (data, resp) = try await URLSession.shared.data(for: r) } catch {
      throw APIError(message: "Can't reach the Nexus engine. \(error.localizedDescription)")
    }
    let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
    if !(200..<300).contains(code) {
      let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
      let msg = ((j?["error"] as? [String: Any])?["message"] as? String) ?? (j?["error"] as? String) ?? "Request failed (\(code))."
      throw APIError(message: msg)
    }
    return data
  }

  @MainActor static func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
    try JSONDecoder().decode(T.self, from: try await request(path))
  }

  @MainActor static func post<T: Decodable>(_ path: String, _ body: [String: Any], method: String = "POST", as: T.Type = T.self) async throws -> T {
    try JSONDecoder().decode(T.self, from: try await request(path, method: method, body: body))
  }

  @MainActor @discardableResult static func send(_ path: String, _ body: [String: Any], method: String = "POST", timeout: TimeInterval = 120) async throws -> [String: Any] {
    let d = try await request(path, method: method, body: body, timeout: timeout)
    return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
  }
}
