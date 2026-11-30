import AppKit
import CoreImage
import SwiftUI
import WebKit

// MARK: Agents

struct AgentsView: View {
  @Environment(Store.self) private var store
  @State private var copied: String?

  var body: some View {
    List {
      Section {
        ForEach(store.agents) { a in
          HStack(spacing: 14) {
            Text(String(a.displayName.prefix(2)))
              .font(.system(size: 13, weight: .semibold, design: .monospaced))
              .frame(width: 34, height: 34)
              .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
              Text(a.displayName).font(.headline)
              Text([a.vendor, a.version.map { "v\($0)" }, a.models.map { "\($0.count) models" }].compactMap { $0 }.joined(separator: " · "))
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !a.ready, let cmd = a.install == "installed" ? a.loginCommand?.command : a.installCommands?.first?.command {
              Button(copied == a.id ? "Copied" : (a.install == "installed" ? "Copy Sign-in Command" : "Copy Install Command")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmd, forType: .string)
                copied = a.id
              }
              .help(cmd)
            }
            Label(a.statusText, systemImage: a.ready ? "checkmark.circle.fill" : "exclamationmark.circle")
              .foregroundStyle(a.ready ? .green : .orange)
              .frame(width: 150, alignment: .trailing)
          }
          .padding(.vertical, 6)
        }
      } header: {
        Text("Agents run with their own sign-in. Nexus never gives them an API key.")
      } footer: {
        Text("Paste a copied command into Terminal, then press ⌘R to check again.").foregroundStyle(.secondary)
      }
    }
    .navigationTitle("Agents")
    .toolbar { Button { Task { await store.refresh(full: true) } } label: { Label("Check Again", systemImage: "arrow.clockwise") } }
  }
}

// MARK: Settings

struct ResetsResp: Decodable {
  struct Codex: Decodable {
    struct Credit: Decodable { let id: String; let expiresAt: String? }
    let ok: Bool
    let available: Int?
    let credits: [Credit]?
    let usedPercent: Double?
    let error: String?
  }
  struct Claude: Decodable { let url: String; let canUse: Bool? }
  let codex: Codex
  let claude: Claude
}

struct SettingsView: View {
  @Environment(Store.self) private var store
  @State private var concurrency = 2.0
  @State private var keepAwake = true
  @State private var resets: ResetsResp?
  @State private var msg: String?
  @State private var confirm = false
  @State private var openedClaude = false
  @State private var autoResets = false
  @State private var loaded = false
  @State private var confirmClaude = false

  var body: some View {
    Form {
      Section("Mode") {
        Text("This window is the native Mac app. Advanced terminals, Hackathon and Skills open in Classic View (⌘3).").foregroundStyle(.secondary)
      }
      Section("Work") {
        LabeledContent("Parallel sessions") {
          HStack {
            Slider(value: $concurrency, in: 1...8, step: 1) { _ in save(["concurrency": Int(concurrency)]) }.frame(width: 200)
            Text("\(Int(concurrency))").monospacedDigit().frame(width: 20)
          }
        }
        Toggle("Keep the Mac awake while agents work", isOn: $keepAwake).onChange(of: keepAwake) { save(["keepAwake": keepAwake]) }
      }
      Section {
        LabeledContent("Codex") {
          HStack {
            Text(codexText).foregroundStyle(.secondary)
            if (resets?.codex.available ?? 0) > 0 { Button("Use a Reset…") { confirm = true } }
          }
        }
        LabeledContent("Claude") {
          HStack {
            Text(openedClaude ? "Press Reset for free there, then continue." : resets?.claude.canUse == true ? "Nexus can use one through Claude Code." : "Resets are used on your Claude usage page.").foregroundStyle(.secondary)
            if resets?.claude.canUse == true && !openedClaude { Button("Use a Reset…") { confirmClaude = true } }
            if openedClaude {
              Button("I Reset It, Continue") { Task { await claudeContinue() } }
            } else {
              Button("Open Claude Usage") {
                NSWorkspace.shared.open(URL(string: resets?.claude.url ?? "https://claude.ai/settings/usage")!)
                openedClaude = true
              }
            }
          }
        }
        Toggle("Use free resets automatically", isOn: $autoResets).onChange(of: autoResets) { if loaded { save(["autoResets": autoResets]) } }
        if let msg { Text(msg).foregroundStyle(.secondary) }
      } header: {
        Text("Usage limit resets")
      } footer: {
        Text("Plans can include free resets that empty a usage limit early. With the switch on, a step that hits a limit uses one and keeps going, at most once per agent every 15 minutes. Off, Nexus asks first. It never buys usage.")
      }
      Section {
        PhonePairing()
      } header: {
        Text("Nexus for iPhone")
      } footer: {
        Text("Watch runs, message agents, review and apply changes from your phone. On this Wi-Fi it connects straight to the Mac; anywhere else through an encrypted relay. Keep the Mac awake with Nexus open.")
      }
      Section("Data") {
        LabeledContent("Stored in", value: "~/.nexus")
        Button("Show in Finder") { NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nexus")) }
      }
    }
    .formStyle(.grouped)
    .navigationTitle("Settings")
    .task {
      concurrency = Double(store.settings?.concurrency ?? 2)
      keepAwake = store.settings?.keepAwake ?? true
      autoResets = store.settings?.autoResets ?? false
      resets = try? await API.get("/api/limits/reset", as: ResetsResp.self)
      loaded = true
    }
    .confirmationDialog("Use one free Claude reset?", isPresented: $confirmClaude) {
      Button("Use Reset") { Task { await claudeUse() } }
    } message: {
      Text("Nexus opens Claude Code's own reset screen and presses Yes. If Claude has no reset on offer, or you aren't at a limit, nothing is used. It can't be undone. It costs nothing.")
    }
    .confirmationDialog("Use one free Codex reset?", isPresented: $confirm) {
      Button("Use Reset") { Task { await spend() } }
    } message: {
      Text("This spends one of your \(resets?.codex.available ?? 0) free resets and empties Codex's usage limit now. It can't be undone. It costs nothing. Steps waiting on Codex start right after.")
    }
  }

  private var codexText: String {
    guard let c = resets?.codex else { return "Checking…" }
    if !c.ok { return c.error ?? "Couldn't check." }
    let n = c.available ?? 0
    let used = c.usedPercent.map { ". Limit \(Int($0))% used" } ?? ""
    return n > 0 ? "\(n) free reset\(n == 1 ? "" : "s")\(used)." : "No free resets\(used)."
  }

  private func save(_ patch: [String: Any]) {
    Task { try? await API.send("/api/settings", patch, method: "PATCH") }
  }

  private func spend() async {
    do {
      let r = try await API.send("/api/limits/reset", ["agent": "codex", "key": UUID().uuidString.lowercased()])
      let o = r["outcome"] as? String ?? ""
      msg = o == "reset" ? "Codex is reset." : o == "nothingToReset" ? "Codex has room left, so nothing was spent." : o == "noCredit" ? "No free resets are left." : "That reset was already used."
      resets = try? await API.get("/api/limits/reset", as: ResetsResp.self)
    } catch { msg = error.localizedDescription }
  }

  private func claudeUse() async {
    msg = "Opening Claude Code's reset screen…"
    do {
      let r = try await API.send("/api/limits/reset", ["agent": "claude-code", "use": true], timeout: 90)
      let n = r["started"] as? Int ?? 0
      msg = (r["text"] as? String ?? "Done.") + (n > 0 ? " \(n) waiting step\(n == 1 ? "" : "s") started." : "")
    } catch { msg = error.localizedDescription }
  }

  private func claudeContinue() async {
    do {
      let r = try await API.send("/api/limits/reset", ["agent": "claude-code"])
      let n = r["started"] as? Int ?? 0
      msg = n > 0 ? "\(n) waiting Claude step\(n == 1 ? "" : "s") started." : "No Claude steps were waiting."
    } catch { msg = error.localizedDescription }
  }
}

// MARK: Phone

struct PhonesResp: Decodable {
  struct Phone: Decodable, Identifiable { let id: String; let name: String; let lastSeen: String? }
  struct Gateway: Decodable { let error: String? }
  struct Tailscale: Decodable { let installed: Bool; let ip: String? }
  let phones: [Phone]
  let gateway: Gateway
  let tailscale: Tailscale
}
struct PairResp: Decodable { let link: String }

/// Pairs an iPhone: a QR code (drawn here with Core Image) holds a fresh key for that phone.
struct PhonePairing: View {
  @State private var data: PhonesResp?
  @State private var link: String?
  @State private var error: String?

  var body: some View {
    ForEach(data?.phones ?? []) { p in
      LabeledContent(p.name) {
        HStack {
          Text(p.lastSeen.map { "Last seen \(relative($0))" } ?? "Not connected yet").foregroundStyle(.secondary)
          Button("Remove") { Task { try? await API.send("/api/phone", ["action": "unpair", "id": p.id]); await load() } }
        }
      }
    }
    HStack {
      Button("Pair a Phone…") { Task { await pair() } }
      if let e = error ?? data?.gateway.error { Text(e).foregroundStyle(.red).font(.callout) }
    }
    .task { await load() }
    .sheet(isPresented: Binding(get: { link != nil }, set: { if !$0 { link = nil; Task { await load() } } })) {
      VStack(spacing: 16) {
        Text("Scan with Nexus on your iPhone").font(.title2.bold())
        if let l = link, let img = qr(l) {
          Image(nsImage: img).interpolation(.none).resizable().frame(width: 240, height: 240).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 12))
        }
        Text("Open Nexus on your iPhone and tap Scan. The code holds a secret key for this phone only, so don't share a photo of it.").multilineTextAlignment(.center).foregroundStyle(.secondary).frame(width: 320)
        HStack {
          Button("Copy Link (Simulator)") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link ?? "", forType: .string) }
          Spacer()
          Button("Done") { link = nil }.keyboardShortcut(.defaultAction)
        }
        .frame(width: 320)
      }
      .padding(28)
    }
  }

  private func load() async { data = try? await API.get("/api/phone", as: PhonesResp.self) }

  private func pair() async {
    error = nil
    do {
      link = try await API.post("/api/phone", ["action": "pair", "name": "iPhone"], as: PairResp.self).link
    } catch { self.error = error.localizedDescription }
  }

  private func qr(_ s: String) -> NSImage? {
    guard let f = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    f.setValue(Data(s.utf8), forKey: "inputMessage")
    f.setValue("M", forKey: "inputCorrectionLevel")
    guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
    let rep = NSCIImageRep(ciImage: out)
    let img = NSImage(size: rep.size)
    img.addRepresentation(rep)
    return img
  }
}

// MARK: Classic view

/// The full web interface, for the screens not yet native (Advanced terminals, Hackathon, Skills).
struct ClassicView: View {
  var body: some View {
    if let base = Engine.shared.base {
      WebView(url: base)
    } else {
      ProgressView()
    }
  }
}

/// One web view for the whole app, so menu commands can move it to a screen.
@MainActor
final class Web {
  static let shared = Web()
  let view: WKWebView
  let coordinator = WebView.Coordinator()

  private init() {
    let conf = WKWebViewConfiguration()
    conf.websiteDataStore = .default()
    view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800), configuration: conf)
    view.navigationDelegate = coordinator
    view.uiDelegate = coordinator
    view.allowsMagnification = true
    view.allowsBackForwardNavigationGestures = true
    view.setValue(false, forKey: "drawsBackground")
  }

  /// Opens a Nexus screen, such as "/" or "/settings".
  func go(_ path: String) {
    guard let base = Engine.shared.base, let u = URL(string: path, relativeTo: base) else { return }
    if view.url == nil || view.url?.host != u.host { view.load(URLRequest(url: u)) } else {
      view.evaluateJavaScript("window.location.assign(\(String(reflecting: u.absoluteString)))")
    }
  }

  func reload() { view.reload() }
}

/// Our own Nexus interface, filling the window: the same screens as the web app.
struct NexusWeb: NSViewRepresentable {
  func makeNSView(context: Context) -> WKWebView {
    let w = Web.shared.view
    if w.url == nil { Web.shared.go("/") }
    return w
  }
  func updateNSView(_ v: WKWebView, context: Context) {}
}

struct WebView: NSViewRepresentable {
  let url: URL
  func makeCoordinator() -> Coordinator { Coordinator() }
  func makeNSView(context: Context) -> WKWebView {
    let conf = WKWebViewConfiguration()
    conf.websiteDataStore = .default()
    let w = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: conf)
    w.navigationDelegate = context.coordinator
    w.uiDelegate = context.coordinator
    w.allowsMagnification = true
    w.autoresizingMask = [.width, .height]
    w.load(URLRequest(url: url))
    return w
  }
  func updateNSView(_ v: WKWebView, context: Context) {}

  final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    // Files the page offers (the help file, exports) are saved where the person picks.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
      if a.shouldPerformDownload { return decisionHandler(.download, preferences) }
      if let u = a.request.url, a.navigationType == .linkActivated, u.host != w.url?.host, u.scheme != "blob" { NSWorkspace.shared.open(u); return decisionHandler(.cancel, preferences) }
      decisionHandler(.allow, preferences)
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
      decisionHandler(r.canShowMIMEType ? .allow : .download)
    }
    func webView(_ w: WKWebView, navigationAction a: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ w: WKWebView, navigationResponse r: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String, completionHandler: @escaping (URL?) -> Void) {
      let p = NSSavePanel()
      p.nameFieldStringValue = name
      completionHandler(p.runModal() == .OK ? p.url : nil)
    }
    // <input type=file>: screenshots for a task, a friend's reply file.
    func webView(_ w: WKWebView, runOpenPanelWith o: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
      let p = NSOpenPanel()
      p.allowsMultipleSelection = o.allowsMultipleSelection
      p.canChooseDirectories = o.allowsDirectories
      completionHandler(p.runModal() == .OK ? p.urls : nil)
    }
    func webView(_ w: WKWebView, didFail n: WKNavigation!, withError e: Error) { FileHandle.standardError.write("web fail: \(e)\n".data(using: .utf8)!) }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { FileHandle.standardError.write("web provisional fail: \(e)\n".data(using: .utf8)!) }
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
      // target=_blank: our own screens stay in the window, other sites open in the browser.
      if let u = a.request.url {
        if u.host == w.url?.host { w.load(URLRequest(url: u)) } else { NSWorkspace.shared.open(u) }
      }
      return nil
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
      let a = NSAlert(); a.messageText = m; a.runModal(); completionHandler()
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
      let a = NSAlert(); a.messageText = m; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel"); completionHandler(a.runModal() == .alertFirstButtonReturn)
    }
  }
}
