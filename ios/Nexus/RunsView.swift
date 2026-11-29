import PhotosUI
import SwiftUI

/// Home: every run on the Mac, newest first, and one button to start a task.
struct RunsView: View {
  @Environment(PhoneStore.self) private var store
  @State private var composing = false
  @State private var settings = false

  var body: some View {
    NavigationStack {
      List {
        if let e = store.error {
          Label(e, systemImage: "wifi.exclamationmark").font(.callout).foregroundStyle(.orange)
        }
        if store.loaded && store.runs.isEmpty {
          ContentUnavailableView("No runs yet", systemImage: "sparkles", description: Text("Start a task and your Mac's agents get to work."))
        }
        ForEach(store.runs) { w in
          NavigationLink(value: w.id) { RunRow(w: w) }
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle(store.macName.isEmpty ? "Nexus" : store.macName)
      .navigationDestination(for: String.self) { RunDetail(id: $0) }
      .refreshable { await store.refresh() }
      .overlay { if !store.loaded { ProgressView("Connecting to your Mac…") } }
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button { settings = true } label: { Image(systemName: "gearshape") }.accessibilityLabel("Pairing")
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button { composing = true } label: { Label("New task", systemImage: "square.and.pencil") }
        }
      }
      .sheet(isPresented: $composing) { NewTaskSheet() }
      .confirmationDialog("Paired with \(store.macName)", isPresented: $settings, titleVisibility: .visible) {
        Button("Unpair this phone", role: .destructive) { store.unpair() }
      } message: {
        Text("Unpairing removes the key from this phone. Remove it on the Mac too, in Settings, Phone.")
      }
    }
  }
}

struct RunRow: View {
  let w: Workflow
  var body: some View {
    let st = w.state
    HStack(spacing: 12) {
      Image(systemName: st.icon).foregroundStyle(st.color).symbolEffect(.pulse, isActive: st == .working).font(.title3).frame(width: 26)
      VStack(alignment: .leading, spacing: 2) {
        Text(w.name).lineLimit(2)
        Text("\(st.rawValue) · \(ago(w.createdAt))").font(.caption).foregroundStyle(.secondary)
      }
    }
    .padding(.vertical, 2)
  }
}

func ago(_ iso: String) -> String {
  guard let d = iso.isoDate else { return "" }
  if abs(d.timeIntervalSinceNow) < 60 { return "just now" }
  let f = RelativeDateTimeFormatter()
  f.unitsStyle = .abbreviated
  return f.localizedString(for: d, relativeTo: Date())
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
      Form {
        Section {
          TextField("What should change?", text: $text, axis: .vertical).lineLimit(4...10).focused($typing)
        }
        Section {
          Picker("Project", selection: $projectId) {
            ForEach(store.projects) { Text($0.name).tag($0.id) }
          }
          Toggle("Plan only, don't edit files", isOn: $plan)
          PhotosPicker(selection: $picks, maxSelectionCount: 4, matching: .images) {
            Label(images.isEmpty ? "Add screenshots" : "\(images.count) screenshot\(images.count == 1 ? "" : "s") added", systemImage: "photo.on.rectangle")
          }
        }
        if let error { Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red) } }
      }
      .navigationTitle("New task")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) {
          Button(busy ? "Sending…" : "Start") { Task { await send() } }.disabled(busy || text.trimmingCharacters(in: .whitespaces).isEmpty || projectId.isEmpty)
        }
      }
      .onAppear {
        if projectId.isEmpty { projectId = store.projects.first?.id ?? "" }
        typing = true
      }
      .onChange(of: picks) { _, items in
        Task {
          var out: [String] = []
          for i in items {
            if let d = try? await i.loadTransferable(type: Data.self), let img = UIImage(data: d), let j = img.jpegData(compressionQuality: 0.7) {
              out.append("data:image/jpeg;base64,\(j.base64EncodedString())")
            }
          }
          images = out
        }
      }
    }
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
