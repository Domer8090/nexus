import SwiftUI

/// The desktop's design tokens (src/app/globals.css): true black canvas, grey surfaces, white ink,
/// one blue for the main action, near-square corners, mono for labels and machine output.
enum NX {
  static let canvas = Color(hex: 0x000000)
  static let surface = Color(hex: 0x0F1013)
  static let surface2 = Color(hex: 0x1A1C21)
  static let line = Color(hex: 0x26282E)
  static let lineStrong = Color(hex: 0x41444D)
  static let ink = Color.white
  static let ink2 = Color(hex: 0xA1A1A1)
  static let ink3 = Color(hex: 0x8F9198)
  static let accent = Color(hex: 0x4C8DFF)
  static let accentSoft = Color(hex: 0x0E1B33)
  static let accentInk = Color(hex: 0x00091C)
  static let ok = Color(hex: 0x3FB950)
  static let warn = Color(hex: 0xD29922)
  static let bad = Color(hex: 0xF85149)
  static let radius: CGFloat = 4
  static let mono = Font.system(.caption, design: .monospaced)
}

extension Color {
  init(hex: UInt32) {
    self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
  }
}

extension RunState {
  /// Status colours, as on the desktop: colour only for status.
  var tint: Color {
    switch self {
    case .working: return NX.accent
    case .waiting, .stopped: return NX.warn
    case .failed: return NX.bad
    case .done, .applied: return NX.ok
    }
  }
}

/// Uppercase mono label, like the desktop's section labels.
struct Label2: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View {
    Text(text.uppercased()).font(.system(size: 11, weight: .medium, design: .monospaced)).tracking(0.8).foregroundStyle(NX.ink3)
  }
}

/// A bordered surface panel.
struct Panel<Content: View>: View {
  var padding: CGFloat = 14
  @ViewBuilder var content: Content
  var body: some View {
    content
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
      .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.line))
  }
}

/// Status chip: a dot and a mono word.
struct Chip: View {
  let text: String
  let tint: Color
  var pulse = false
  var body: some View {
    HStack(spacing: 6) {
      Circle().fill(tint).frame(width: 7, height: 7).opacity(pulse ? 0.9 : 1).symbolEffect(.pulse, isActive: pulse)
      Text(text.uppercased()).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).tracking(0.6).foregroundStyle(tint)
    }
    .padding(.horizontal, 8).padding(.vertical, 4)
    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 2))
  }
}

struct PrimaryButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 15, weight: .semibold, design: .monospaced))
      .foregroundStyle(NX.accentInk)
      .frame(maxWidth: .infinity, minHeight: 48)
      .background(NX.accent.opacity(configuration.isPressed ? 0.8 : 1), in: RoundedRectangle(cornerRadius: NX.radius))
  }
}

struct SecondaryButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: 14, weight: .medium, design: .monospaced))
      .foregroundStyle(NX.ink)
      .frame(maxWidth: .infinity, minHeight: 44)
      .background(configuration.isPressed ? NX.surface2 : NX.surface, in: RoundedRectangle(cornerRadius: NX.radius))
      .overlay(RoundedRectangle(cornerRadius: NX.radius).strokeBorder(NX.lineStrong))
  }
}

/// The Nexus mark: one node routing to three lanes, as on the Mac icon.
struct Mark: View {
  var size: CGFloat = 22
  var body: some View {
    Canvas { ctx, s in
      let k = s.width / 1024
      var lanes = Path()
      for y in [314.0, 512.0, 710.0] {
        lanes.move(to: CGPoint(x: 320 * k, y: 512 * k))
        lanes.addCurve(to: CGPoint(x: 690 * k, y: y * k), control1: CGPoint(x: 490 * k, y: 512 * k), control2: CGPoint(x: 480 * k, y: y * k))
        ctx.fill(Path(ellipseIn: CGRect(x: 650 * k, y: (y - 52) * k, width: 104 * k, height: 104 * k)), with: .color(.white))
      }
      ctx.stroke(lanes, with: .color(.white), style: StrokeStyle(lineWidth: 46 * k, lineCap: .round))
      ctx.fill(Path(ellipseIn: CGRect(x: 248 * k, y: 440 * k, width: 144 * k, height: 144 * k)), with: .color(.white))
    }
    .frame(width: size, height: size)
  }
}

/// NEXUS wordmark with the mark.
struct Wordmark: View {
  var body: some View {
    HStack(spacing: 8) {
      Mark(size: 22)
      Text("NEXUS").font(.system(size: 15, weight: .bold, design: .monospaced)).tracking(2.5).foregroundStyle(NX.ink)
    }
  }
}
