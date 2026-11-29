import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Describe a change; Nexus sends it to the agent that fits (or the one you pick).
struct NewTaskView: View {
  @Environment(Store.self) private var store
  @State private var text = ""
  @State private var mode = "build"
  @State private var agentId = ""
  @State private var images: [NSImage] = []
  @State private var busy = false
  @State private var error: String?
  @FocusState private var focused: Bool

  private var builders: [Agent] { store.agents.filter(\.canBuild) }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 8) {
          Text("What should the agents build?")
            .font(.system(size: 34, weight: .semibold, design: .default))
          Text("Your coding agents work on this Mac with their own sign-in. When it's done, a friend, classmate or teacher can look it over from any phone.")
            .font(.title3)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }

        VStack(alignment: .leading, spacing: 0) {
          ZStack(alignment: .topLeading) {
            if text.isEmpty {
              Text("A dark mode toggle in the header. Paste or drop screenshots here.")
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .allowsHitTesting(false)
            }
            TextEditor(text: $text)
              .focused($focused)
              .scrollContentBackground(.hidden)
              .font(.system(size: 16))
              .frame(minHeight: 150)
          }
          .padding(14)

          if !images.isEmpty {
            ScrollView(.horizontal) {
              HStack(spacing: 10) {
                ForEach(Array(images.enumerated()), id: \.offset) { i, img in
                  Image(nsImage: img).resizable().scaledToFill().frame(width: 96, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(alignment: .topTrailing) {
                      Button { images.remove(at: i) } label: { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7)) }
                        .buttonStyle(.plain).padding(4).accessibilityLabel("Remove image \(i + 1)")
                    }
                }
              }
              .padding(.horizontal, 14)
            }
            .padding(.bottom, 10)
          }

          Divider()
          HStack(spacing: 12) {
            Picker("Mode", selection: $mode) {
              Text("Build").tag("build")
              Text("Plan").tag("plan")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 140)
            .help(mode == "build" ? "Edits files in its own branch" : "Reads the code and writes a plan. Changes nothing.")

            Picker("Agent", selection: $agentId) {
              Text("Auto: best ready agent").tag("")
              ForEach(builders) { a in Text(a.displayName).tag(a.id) }
            }
            .labelsHidden()
            .frame(width: 210)

            Button { pickImages() } label: { Label("Images", systemImage: "photo.on.rectangle") }
              .help("Attach screenshots")

            Spacer()
            Button {
              Task { await submit() }
            } label: {
              if busy { ProgressView().controlSize(.small).padding(.horizontal, 20) } else { Label(mode == "plan" ? "Ask for a Plan" : "Start", systemImage: "paperplane.fill") }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.project == nil)
          }
          .padding(12)
        }
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator))
        .onDrop(of: [.image, .fileURL], isTargeted: nil) { load($0) }
        .onPasteCommand(of: [.image, .png, .tiff]) { _ = load($0) }

        if let error {
          Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
        }

        HStack(spacing: 6) {
          Image(systemName: "folder").foregroundStyle(.secondary)
          Text(store.project.map { "Works in \($0.name) · \($0.path.tildePath)" } ?? "Choose a project in the toolbar first.")
            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
          Spacer()
          Text("⌘↩ to start").font(.callout.monospaced()).foregroundStyle(.tertiary)
        }
        .font(.callout)

        if let recent = store.runs.first {
          GroupBox {
            HStack {
              Image(systemName: recent.state.icon).foregroundStyle(recent.state.color)
              VStack(alignment: .leading) {
                Text("Continue").font(.caption).foregroundStyle(.secondary)
                Text(recent.name).lineLimit(1)
              }
              Spacer()
              Button("Open") { store.route = .run(recent.id) }
            }
            .padding(4)
          }
        }
      }
      .padding(36)
      .frame(maxWidth: 820, alignment: .leading)
      .frame(maxWidth: .infinity)
    }
    .navigationTitle("New Task")
    .onAppear { focused = true }
  }

  private func pickImages() {
    let p = NSOpenPanel()
    p.allowsMultipleSelection = true
    p.allowedContentTypes = [.png, .jpeg, .heic, .gif, .webP]
    guard p.runModal() == .OK else { return }
    images += p.urls.compactMap { NSImage(contentsOf: $0) }
    images = Array(images.prefix(6))
  }

  private func load(_ providers: [NSItemProvider]) -> Bool {
    for p in providers {
      if p.canLoadObject(ofClass: NSImage.self) {
        _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
          if let img = obj as? NSImage { Task { @MainActor in if images.count < 6 { images.append(img) } } }
        }
      }
    }
    return true
  }

  private func submit() async {
    guard let project = store.project else { return }
    busy = true
    error = nil
    defer { busy = false }
    var body: [String: Any] = ["projectId": project.id, "request": text, "mode": mode, "images": images.compactMap(dataURL)]
    if !agentId.isEmpty { body["agentId"] = agentId }
    do {
      let r = try await API.post("/api/advanced/ask", body, as: AskResp.self)
      text = ""
      images = []
      await store.refresh()
      store.route = .run(r.session.workflowId ?? "")
    } catch {
      self.error = error.localizedDescription
    }
  }
}

struct AskResp: Decodable { let session: Session }

/// Downscales to at most 1800 px and encodes as a JPEG data URL for the engine.
func dataURL(_ img: NSImage) -> String? {
  guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
  let w = CGFloat(rep.pixelsWide), h = CGFloat(rep.pixelsHigh)
  let k = min(1, 1800 / max(w, h, 1))
  let size = NSSize(width: (w * k).rounded(), height: (h * k).rounded())
  let out = NSImage(size: size)
  out.lockFocus()
  rep.draw(in: NSRect(origin: .zero, size: size))
  out.unlockFocus()
  guard let t2 = out.tiffRepresentation, let r2 = NSBitmapImageRep(data: t2), let jpg = r2.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else { return nil }
  return "data:image/jpeg;base64," + jpg.base64EncodedString()
}
