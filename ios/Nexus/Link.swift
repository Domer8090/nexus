import CryptoKit
import Foundation
import Security

/// The pairing this phone has with one Mac. The key came from the Mac's QR code and lives in the Keychain.
struct Pairing: Codable, Equatable {
  let id: String
  let key: String
  let port: Int
  var hosts: [String]
  let mac: String
  var lastHost: String?
  /// The Mac also listens on the relay, so the phone works away from its Wi-Fi.
  var relay: Bool?

  /// Reads `nexus://pair?id=…&key=…&port=…&hosts=a,b&mac=…&relay=1`.
  init?(link: String) {
    guard let c = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), c.scheme == "nexus", c.host == "pair" else { return nil }
    let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
    guard let id = q["id"], id.hasPrefix("phn_"), let key = q["key"], key.count == 64, Data(hex: key) != nil,
          let port = Int(q["port"] ?? "")
    else { return nil }
    let hosts = (q["hosts"] ?? "").split(separator: ",").map(String.init)
    let relay = q["relay"] == "1"
    guard !hosts.isEmpty || relay else { return nil }
    self.relay = relay
    self.id = id
    self.key = key
    self.port = port
    self.hosts = hosts
    self.mac = q["mac"].flatMap { $0.isEmpty ? nil : $0 } ?? "your Mac"
  }
}

extension Data {
  init?(hex: String) {
    var d = Data(capacity: hex.count / 2)
    var i = hex.startIndex
    while i < hex.endIndex {
      let j = hex.index(i, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
      guard let b = UInt8(hex[i..<j], radix: 16) else { return nil }
      d.append(b)
      i = j
    }
    self = d
  }
  var hex: String { map { String(format: "%02x", $0) }.joined() }
}

/// Keychain storage for the one pairing. Only this app on this device can read it.
enum Vault {
  private static let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "nexus.pairing", kSecAttrAccount as String: "mac"]

  static func load() -> Pairing? {
    var q = item
    q[kSecReturnData as String] = true
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
    return try? JSONDecoder().decode(Pairing.self, from: d)
  }

  static func save(_ p: Pairing) {
    SecItemDelete(item as CFDictionary)
    var q = item
    q[kSecValueData as String] = try? JSONEncoder().encode(p)
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(q as CFDictionary, nil)
  }

  static func clear() { SecItemDelete(item as CFDictionary) }
}

struct LinkError: LocalizedError {
  let message: String
  var errorDescription: String? { message }
}

/// Signed calls to the Mac. Each request carries HMAC-SHA256(key, method, path, time, body hash),
/// the same text the Mac builds in src/runtime/phone.ts. The key itself never goes over the network.
@MainActor
final class Link {
  static let shared = Link()
  var pairing: Pairing? = Vault.load() {
    didSet {
      if oldValue?.key != pairing?.key {
        directOKAt = nil
        directDownAt = nil
      }
    }
  }

  /// The Mac's Wi-Fi address can change; it tells the phone its current ones, learned over the relay.
  func updateHosts(_ hosts: [String]) {
    guard var p = pairing, !hosts.isEmpty, hosts != p.hosts else { return }
    p.hosts = hosts
    p.lastHost = nil
    pairing = p
    directDownAt = nil
    Vault.save(p)
  }
  private let session: URLSession = {
    let c = URLSessionConfiguration.ephemeral
    c.timeoutIntervalForRequest = 20
    c.waitsForConnectivity = false
    return URLSession(configuration: c)
  }()

  /// AES-256-GCM key for bodies, derived from the pairing key (same as encKey in phone.ts).
  private var cipherKey: SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(hex: pairing?.key ?? "") ?? Data()), salt: Data(), info: Data("nexus-phone-enc".utf8), outputByteCount: 32)
  }

  func sign(method: String, path: String, ts: String, body: Data) -> String {
    let text = "\(method)\n\(path)\n\(ts)\n\(SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined())"
    let key = SymmetricKey(data: Data(hex: pairing?.key ?? "") ?? Data())
    return Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: key)).hex
  }

  private let relay = Relay()
  private var directOKAt: Date?
  private var directDownAt: Date?
  /// How the last request went: "Wi-Fi" or "Relay". Shown on the home screen.
  private(set) var route = ""

  /// "relay" forces the relay (Settings in the app); anything else picks by itself.
  var mode: String {
    get { UserDefaults.standard.string(forKey: "nexus.link.mode") ?? "auto" }
    set { UserDefaults.standard.set(newValue, forKey: "nexus.link.mode") }
  }

  /// Whether the Mac answers directly right now. Remembered for 30 seconds, so polling doesn't probe each time.
  private func directLikely(_ p: Pairing) async -> Bool {
    if mode == "relay" || p.hosts.isEmpty { return false }
    if p.relay != true { return true }
    if let t = directOKAt, Date().timeIntervalSince(t) < 30 { return true }
    if let t = directDownAt, Date().timeIntervalSince(t) < 30 { return false }
    do {
      _ = try await direct(p, path: "/phone/hello", method: "GET", data: Data(), hasBody: false, timeout: 2.5)
      return true
    } catch {
      directDownAt = Date()
      return false
    }
  }

  /// One request: straight to the Mac on the same network, else through the relay.
  func request(_ path: String, method: String = "GET", body: [String: Any]? = nil, timeout: TimeInterval = 20) async throws -> Data {
    guard let p = pairing else { throw LinkError(message: "Pair with your Mac first.") }
    let plain = try body.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
    let m = body == nil ? method : (method == "GET" ? "POST" : method)
    if await directLikely(p) {
      // Sealed, so nobody else on the Wi-Fi can read it. The signature covers the sealed bytes.
      let data = plain.isEmpty ? plain : (try AES.GCM.seal(plain, using: cipherKey).combined ?? Data())
      do {
        let (code, d) = try await direct(p, path: path, method: m, data: data, hasBody: body != nil, timeout: m == "GET" ? 6 : timeout)
        route = "Wi-Fi"
        return try check(code, d)
      } catch let e as LinkError {
        throw e
      } catch {
        directDownAt = Date()
        directOKAt = nil
        // A change that may have reached the Mac is never sent twice.
        if m != "GET" || p.relay != true {
          throw LinkError(message: "Can't reach \(p.mac). Check that Nexus is open on it. (\(error.localizedDescription))")
        }
      }
    }
    guard p.relay == true else { throw LinkError(message: "Can't reach \(p.mac). Join the same Wi-Fi as your Mac, or pair again to use the relay.") }
    let (code, d) = try await relay.send(pairing: p, cipher: cipherKey, method: m, path: path, body: plain, timeout: 25)
    route = "Relay"
    return try check(code, d)
  }

  private func check(_ code: Int, _ d: Data) throws -> Data {
    if !(200..<300).contains(code) {
      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
      throw LinkError(message: ((j?["error"] as? [String: Any])?["message"] as? String) ?? (j?["error"] as? String) ?? "The Mac said \(code).")
    }
    return d
  }

  /// Straight to the Mac. Tries the address that worked last, then the others (Wi-Fi, then Tailscale).
  private func direct(_ p0: Pairing, path: String, method: String, data: Data, hasBody: Bool, timeout: TimeInterval) async throws -> (Int, Data) {
    var p = p0
    let order = ([p.lastHost].compactMap { $0 } + p.hosts).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    var last: Error = URLError(.cannotConnectToHost)
    for host in order {
      guard let url = URL(string: "http://\(host):\(p.port)\(path)") else { continue }
      var r = URLRequest(url: url, timeoutInterval: timeout)
      r.httpMethod = method
      r.cachePolicy = .reloadIgnoringLocalCacheData
      let ts = String(Int(Date().timeIntervalSince1970 * 1000))
      r.setValue(p.id, forHTTPHeaderField: "x-nexus-phone")
      r.setValue(ts, forHTTPHeaderField: "x-nexus-ts")
      r.setValue(sign(method: method, path: path, ts: ts, body: data), forHTTPHeaderField: "x-nexus-sig")
      if hasBody {
        r.setValue("application/octet-stream", forHTTPHeaderField: "content-type")
        r.httpBody = data
      }
      do {
        let (sealed, resp) = try await session.data(for: r)
        let d = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-nexus-sealed") == "1"
          ? try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: cipherKey)
          : sealed
        directOKAt = Date()
        if p.lastHost != host {
          p.lastHost = host
          pairing = p
          Vault.save(p)
        }
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
      } catch {
        last = error
        let unreached: Set<URLError.Code> = [.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .notConnectedToInternet]
        if method != "GET", let u = error as? URLError, !unreached.contains(u.code) { break }
        if method != "GET", !(error is URLError) { break }
      }
    }
    throw last
  }

  func get<T: Decodable>(_ path: String, as: T.Type = T.self) async throws -> T {
    try JSONDecoder().decode(T.self, from: try await request(path))
  }

  func post<T: Decodable>(_ path: String, _ body: [String: Any], as: T.Type = T.self) async throws -> T {
    try JSONDecoder().decode(T.self, from: try await request(path, body: body))
  }

  @discardableResult func send(_ path: String, _ body: [String: Any]) async throws -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: try await request(path, body: body)) as? [String: Any]) ?? [:]
  }
}
