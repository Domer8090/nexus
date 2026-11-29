import AVFoundation
import SwiftUI

/// First screen: scan the QR code Nexus shows on the Mac, or paste its link.
struct PairView: View {
  @Environment(PhoneStore.self) private var store
  @State private var scanning = false
  @State private var link = ""
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    NavigationStack {
      ScrollView {
      VStack(alignment: .leading, spacing: 22) {
        VStack(alignment: .leading, spacing: 8) {
          Text("Your agents, in your pocket").font(.largeTitle.bold())
          Text("Nexus on your Mac does the work. Here you watch it, talk to the agents, and apply changes from anywhere.").foregroundStyle(.secondary)
        }
        Button { scanning = true } label: {
          Label("Scan the code on your Mac", systemImage: "qrcode.viewfinder").frame(maxWidth: .infinity).padding(.vertical, 6)
        }
        .buttonStyle(.borderedProminent).controlSize(.large).disabled(busy)
        VStack(alignment: .leading, spacing: 8) {
          Text("Or paste the pairing link").font(.headline)
          HStack {
            TextField("nexus://pair?…", text: $link).textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder).font(.callout.monospaced())
            Button("Paste") { link = UIPasteboard.general.string ?? "" }.buttonStyle(.bordered)
          }
          Button(busy ? "Connecting…" : "Connect") { connect(link) }.buttonStyle(.bordered).disabled(busy || link.isEmpty)
        }
        if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).font(.callout) }
        Text("On the Mac: Nexus, Settings, Phone, Pair a phone. Away from home, install Tailscale on both.").font(.footnote).foregroundStyle(.secondary).padding(.top, 20)
      }
      .padding(24)
      }
      .scrollDismissesKeyboard(.interactively)
      .sheet(isPresented: $scanning) {
        Scanner { code in
          scanning = false
          connect(code)
        }
        .ignoresSafeArea()
      }
    }
  }

  private func connect(_ s: String) {
    busy = true
    error = nil
    Task {
      error = await store.pair(s)
      busy = false
    }
  }
}

/// Camera QR reader. Calls back once with the first Nexus code it sees.
struct Scanner: UIViewControllerRepresentable {
  let found: (String) -> Void

  func makeUIViewController(context: Context) -> ScanController {
    let c = ScanController()
    c.found = found
    return c
  }
  func updateUIViewController(_ c: ScanController, context: Context) {}

  final class ScanController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var found: ((String) -> Void)?
    private let session = AVCaptureSession()
    private var done = false

    override func viewDidLoad() {
      super.viewDidLoad()
      view.backgroundColor = .black
      guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) else {
        let l = UILabel()
        l.text = "No camera here. Paste the link instead."
        l.textColor = .white
        l.textAlignment = .center
        l.frame = view.bounds
        l.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(l)
        return
      }
      session.addInput(input)
      let out = AVCaptureMetadataOutput()
      guard session.canAddOutput(out) else { return }
      session.addOutput(out)
      out.setMetadataObjectsDelegate(self, queue: .main)
      out.metadataObjectTypes = [.qr]
      let layer = AVCaptureVideoPreviewLayer(session: session)
      layer.videoGravity = .resizeAspectFill
      layer.frame = view.bounds
      view.layer.addSublayer(layer)
      DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
    }

    override func viewWillDisappear(_ animated: Bool) {
      super.viewWillDisappear(animated)
      session.stopRunning()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
      guard !done, let s = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue, s.hasPrefix("nexus://pair") else { return }
      done = true
      UINotificationFeedbackGenerator().notificationOccurred(.success)
      found?(s)
    }
  }
}
