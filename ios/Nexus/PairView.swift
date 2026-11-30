import AVFoundation
import SwiftUI

/// First screen: scan the QR code Nexus shows on the Mac, or paste its link.
struct PairView: View {
  @Environment(PhoneStore.self) private var store
  @State private var scanning = false
  @State private var pasting = false
  @State private var link = ""
  @State private var busy = false
  @State private var error: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 28) {
        Wordmark().padding(.top, 8)
        VStack(alignment: .leading, spacing: 10) {
          Text("Your agents,\nin your pocket.").font(.system(size: 34, weight: .bold)).foregroundStyle(NX.ink)
          Text("Nexus on your Mac does the work. From here you watch it, talk to the agents and apply their changes, from anywhere.")
            .font(.callout).foregroundStyle(NX.ink2)
        }
        VStack(spacing: 0) {
          Step(n: 1, title: "Open Nexus on your Mac", text: "Settings, then Phone, then Pair a phone.")
          Divider().overlay(NX.line)
          Step(n: 2, title: "Scan the code", text: "It holds a key for this phone only. It never goes over the network.")
          Divider().overlay(NX.line)
          Step(n: 3, title: "Talk to your agents", text: "On your Wi-Fi it connects straight to the Mac. Away from it, through an encrypted relay.")
        }
        .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
        .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
        VStack(spacing: 10) {
          Button { scanning = true } label: { Label(busy ? "Connecting…" : "Scan the code", systemImage: "qrcode.viewfinder") }
            .buttonStyle(PrimaryButton()).disabled(busy)
          Button { pasting.toggle() } label: { Text("Paste a pairing link instead") }.buttonStyle(SecondaryButton())
        }
        if pasting {
          VStack(alignment: .leading, spacing: 8) {
            Label2("Pairing link")
            HStack {
              TextField("", text: $link, prompt: Text("nexus://pair?…").foregroundStyle(NX.ink3))
                .font(.system(.callout, design: .monospaced)).foregroundStyle(NX.ink)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .padding(10).background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
                .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.lineStrong))
              Button("Paste") { link = UIPasteboard.general.string ?? "" }.font(.system(.callout, design: .monospaced)).tint(NX.accent)
            }
            Button(busy ? "Connecting…" : "Connect") { connect(link) }.buttonStyle(PrimaryButton()).disabled(busy || link.isEmpty)
          }
        }
        if let error {
          Label(error, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(NX.bad)
        }
      }
      .padding(22)
    }
    .scrollDismissesKeyboard(.interactively)
    .background(NX.canvas.ignoresSafeArea())
    .sheet(isPresented: $scanning) {
      Scanner { code in
        scanning = false
        connect(code)
      }
      .ignoresSafeArea()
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

private struct Step: View {
  let n: Int
  let title: String
  let text: String
  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Text("0\(n)").font(.system(size: 13, weight: .semibold, design: .monospaced)).foregroundStyle(NX.accent).frame(width: 24, alignment: .leading)
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(NX.ink)
        Text(text).font(.footnote).foregroundStyle(NX.ink2)
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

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
