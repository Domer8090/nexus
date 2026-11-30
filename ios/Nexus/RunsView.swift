import PhotosUI
import SwiftUI

/// Home: where the Mac's agents stand, one button to start a task, and every run, newest first.
struct RunsView: View {
  @Environment(PhoneStore.self) private var store
  @State private var composing = false
  @State private var settings = false

  private func count(_ s: RunState...) -> Int { store.runs.filter { s.contains($0.state) }.count }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          header
          HStack(spacing: 8) {
            Stat(n: count(.working, .waiting), label: "Working", tint: NX.accent)
            Stat(n: count(.failed), label: "Needs you", tint: NX.bad)
            Stat(n: count(.done), label: "To review", tint: NX.ok)
          }
          Button { composing = true } label: { Label("New task", systemImage: "plus") }.buttonStyle(PrimaryButton())
          if let e = store.error {
            Panel {
              VStack(alignment: .leading, spacing: 10) {
                Label(e, systemImage: "wifi.exclamationmark").font(.footnote).foregroundStyle(NX.warn)
                Button("Pair again") { store.unpair() }.font(.system(.footnote, design: .monospaced).weight(.semibold)).tint(NX.accent)
              }
            }
          }
          VStack(alignment: .leading, spacing: 8) {
            Label2("Runs")
            if store.loaded && store.runs.isEmpty {
              Panel {
                VStack(alignment: .leading, spacing: 6) {
                  Text("No runs yet").font(.headline).foregroundStyle(NX.ink)
                  Text("Start a task and your Mac's agents get to work. You can talk to them here while they do.").font(.footnote).foregroundStyle(NX.ink2)
                }
              }
            } else if !store.loaded {
              Panel { HStack { ProgressView().tint(NX.ink2); Text("Connecting to your Mac…").font(.footnote).foregroundStyle(NX.ink2) } }
            }
            ForEach(store.runs) { w in
              NavigationLink(value: w.id) { RunCard(w: w) }.buttonStyle(.plain)
            }
          }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 30)
      }
      .refreshable { await store.refresh() }
      .background(NX.canvas.ignoresSafeArea())
      .navigationDestination(for: String.self) { RunDetail(id: $0) }
      .toolbar(.hidden, for: .navigationBar)
      .sheet(isPresented: $composing) { NewTaskSheet() }
      .sheet(isPresented: $settings) { LinkSettings().presentationDetents([.medium]) }
    }
  }

  private var header: some View {
    HStack(alignment: .center) {
      VStack(alignment: .leading, spacing: 6) {
        Wordmark()
        HStack(spacing: 8) {
          Text(store.macName.isEmpty ? "Your Mac" : store.macName).font(.system(size: 12, design: .monospaced)).foregroundStyle(NX.ink2)
          if !store.route.isEmpty { Chip(text: store.route, tint: store.route == "Relay" ? NX.accent : NX.ok) }
        }
      }
      Spacer()
      Button { settings = true } label: {
        Image(systemName: "slider.horizontal.3").font(.system(size: 16, weight: .medium)).foregroundStyle(NX.ink)
          .frame(width: 40, height: 40).background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
          .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
      }
      .accessibilityLabel("Connection")
    }
    .padding(.top, 10)
  }
}

private struct Stat: View {
  let n: Int
  let label: String
  let tint: Color
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text("\(n)").font(.system(size: 24, weight: .semibold, design: .monospaced)).foregroundStyle(n > 0 ? tint : NX.ink3)
      Text(label.uppercased()).font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(0.6).foregroundStyle(NX.ink3)
    }
    .padding(12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
    .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
  }
}

struct RunCard: View {
  let w: Workflow
  var body: some View {
    let st = w.state
    let steps = w.sessions ?? []
    let agent = steps.first.map { agentName($0.agentId) } ?? ""
    HStack(spacing: 12) {
      Rectangle().fill(st.tint).frame(width: 3).clipShape(RoundedRectangle(cornerRadius: 1))
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Chip(text: st.rawValue, tint: st.tint, pulse: st == .working)
          Spacer()
          Text(ago(w.createdAt)).font(.system(size: 11, design: .monospaced)).foregroundStyle(NX.ink3)
        }
        Text(w.name).font(.system(size: 16, weight: .semibold)).foregroundStyle(NX.ink).lineLimit(2).multilineTextAlignment(.leading)
        Text([agent, steps.count > 1 ? "\(steps.count) steps" : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
          .font(.system(size: 11.5, design: .monospaced)).foregroundStyle(NX.ink2)
      }
      Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(NX.ink3)
    }
    .padding(12)
    .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
    .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
  }
}

func agentName(_ id: String) -> String {
  switch id {
  case "claude-code": return "Claude Code"
  case "codex": return "Codex"
  case "ollama": return "Ollama"
  default: return id
  }
}

func ago(_ iso: String) -> String {
  guard let d = iso.isoDate else { return "" }
  if abs(d.timeIntervalSinceNow) < 60 { return "just now" }
  let f = RelativeDateTimeFormatter()
  f.unitsStyle = .abbreviated
  return f.localizedString(for: d, relativeTo: Date())
}

/// How the phone reaches the Mac, and unpairing.
struct LinkSettings: View {
  @Environment(PhoneStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var mode = Link.shared.mode
  @State private var confirm = false

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Label2("Connection")
      Picker("Connection", selection: $mode) {
        Text("Automatic").tag("auto")
        Text("Relay only").tag("relay")
      }
      .pickerStyle(.segmented)
      .onChange(of: mode) { _, m in Link.shared.mode = m }
      Text(mode == "relay"
        ? "Always through the encrypted relay. Works on any network."
        : "Straight to your Mac on the same Wi-Fi, and through the encrypted relay anywhere else. The relay sees only scrambled bytes.")
        .font(.footnote).foregroundStyle(NX.ink2)
      Panel {
        HStack {
          VStack(alignment: .leading, spacing: 3) {
            Text(store.macName.isEmpty ? "Your Mac" : store.macName).font(.subheadline.weight(.semibold)).foregroundStyle(NX.ink)
            Text(store.route.isEmpty ? "Not connected yet" : "Connected · \(store.route)").font(.system(size: 12, design: .monospaced)).foregroundStyle(NX.ink2)
          }
          Spacer()
          Button("Unpair", role: .destructive) { confirm = true }.font(.system(.callout, design: .monospaced))
        }
      }
      Spacer()
    }
    .padding(22)
    .background(NX.canvas.ignoresSafeArea())
    .confirmationDialog("Unpair this phone?", isPresented: $confirm, titleVisibility: .visible) {
      Button("Unpair", role: .destructive) {
        store.unpair()
        dismiss()
      }
    } message: {
      Text("This removes the key from this phone. Remove it on the Mac too, in Settings, Phone.")
    }
  }
}

/// A new task for the Mac's agents: words, a project, optional screenshots.
struct NewTaskSheet: View {
  @Environment(PhoneStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var text = ""
  @State private var projectId = ""
  @State private var plan = false
  @State private var picks: [PhotosPickerItem] = []
  @State private var images: [String] = []
  @State private var busy = false
  @State private var error: String?
  @FocusState private var typing: Bool

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 8) {
            Label2("What should change?")
            TextField("", text: $text, prompt: Text("Add a dark mode toggle to settings").foregroundStyle(NX.ink3), axis: .vertical)
              .lineLimit(4...10).focused($typing).foregroundStyle(NX.ink)
              .padding(12).background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
              .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(typing ? NX.accent : NX.lineStrong))
          }
          VStack(alignment: .leading, spacing: 8) {
            Label2("Project")
            Menu {
              ForEach(store.projects) { p in Button(p.name) { projectId = p.id } }
            } label: {
              HStack {
                Image(systemName: "folder").foregroundStyle(NX.ink2)
                Text(store.projects.first { $0.id == projectId }?.name ?? "Choose a project").foregroundStyle(NX.ink)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(NX.ink3)
              }
              .font(.system(.callout, design: .monospaced))
              .padding(12).background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
              .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
            }
          }
          VStack(alignment: .leading, spacing: 8) {
            Label2("Mode")
            Picker("Mode", selection: $plan) {
              Text("Build").tag(false)
              Text("Plan only").tag(true)
            }
            .pickerStyle(.segmented)
          }
          PhotosPicker(selection: $picks, maxSelectionCount: 4, matching: .images) {
            Label(images.isEmpty ? "Add screenshots" : "\(images.count) screenshot\(images.count == 1 ? "" : "s") added", systemImage: "photo.on.rectangle")
          }
          .buttonStyle(SecondaryButton())
          if let error { Label(error, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(NX.bad) }
          Button(busy ? "Sending…" : "Start") { Task { await send() } }
            .buttonStyle(PrimaryButton())
            .disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty || projectId.isEmpty)
            .opacity(busy || text.trimmingCharacters(in: .whitespaces).isEmpty || projectId.isEmpty ? 0.5 : 1)
        }
        .padding(20)
      }
      .background(NX.canvas.ignoresSafeArea())
      .navigationTitle("New task")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(NX.ink) } }
      .onAppear {
        if projectId.isEmpty { projectId = store.projects.first?.id ?? "" }
        typing = true
      }
      .onChange(of: picks) { _, items in
        Task {
          var out: [String] = []
          for i in items {
            if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d), let j = shrink(img).jpegData(compressionQuality: 0.7) {
              out.append("data:image/jpeg;base64,\(j.base64EncodedString())")
            }
          }
          images = out
        }
      }
    }
  }

  /// Phone photos are 12 MP; 1600 px wide is plenty for an agent and keeps four under the Mac's 12 MB limit.
  private func shrink(_ img: UIImage, maxSide: CGFloat = 1600) -> UIImage {
    let side = max(img.size.width, img.size.height)
    guard side > maxSide else { return img }
    let k = maxSide / side
    let size = CGSize(width: (img.size.width * k).rounded(), height: (img.size.height * k).rounded())
    let f = UIGraphicsImageRendererFormat.default()
    f.scale = 1
    return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
  }

  private func send() async {
    busy = true
    error = nil
    defer { busy = false }
    do {
      _ = try await Link.shared.post("/api/advanced/ask", ["projectId": projectId, "request": text, "mode": plan ? "plan" : "build", "images": images], as: AskResp.self)
      await store.refresh()
      dismiss()
    } catch {
      self.error = error.localizedDescription
    }
  }
}
