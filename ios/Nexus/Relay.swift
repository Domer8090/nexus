import CryptoKit
import Foundation

/// The relay, for when the phone can't reach the Mac directly (cellular, another Wi-Fi).
/// Both sides meet on a public MQTT broker over WebSocket. The topic comes from the pairing key,
/// and every message is sealed with AES-256-GCM, so the broker sees only ciphertext.
/// Same protocol as src/runtime/mqtt.ts and the relay part of src/runtime/phone.ts.
actor Relay {
  static let brokers = ["wss://broker.emqx.io:8084/mqtt", "wss://broker.hivemq.com:8884/mqtt"]

  private var task: URLSessionWebSocketTask?
  private var connected = false
  private var connecting: Task<Void, Error>?
  private var buffer = Data()
  private var waiting: [String: CheckedContinuation<(Int, Data), Error>] = [:]
  private var broker = 0
  private var topic = ""
  private var key = SymmetricKey(size: .bits256)
  private var pingTask: Task<Void, Never>?

  static func topic(for keyHex: String) -> String {
    let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(hex: keyHex) ?? Data()), salt: Data(), info: Data("nexus-relay-topic".utf8), outputByteCount: 16)
    return "nexus/" + k.withUnsafeBytes { Data($0) }.hex
  }

  /// One request through the relay. Returns the HTTP status and the body the Mac sent back.
  func send(pairing: Pairing, cipher: SymmetricKey, method: String, path: String, body: Data, timeout: TimeInterval) async throws -> (Int, Data) {
    let t = Relay.topic(for: pairing.key)
    if t != topic || !connected {
      if t != topic { close() }
      topic = t
      key = cipher
      try await connect()
    }
    let id = UUID().uuidString.lowercased()
    let env: [String: Any] = ["id": id, "ts": Int(Date().timeIntervalSince1970 * 1000), "method": method, "path": path, "body": String(decoding: body, as: UTF8.self)]
    let sealed = try AES.GCM.seal(try JSONSerialization.data(withJSONObject: env), using: key).combined ?? Data()
    return try await withCheckedThrowingContinuation { c in
      waiting[id] = c
      Task {
        do { try await self.write(Packet.publish(topic: "\(t)/up", payload: sealed)) } catch { self.finish(id, .failure(error)) }
        try? await Task.sleep(for: .seconds(timeout))
        self.finish(id, .failure(LinkError(message: "Your Mac didn't answer through the relay. Check that Nexus is open on it and the Mac is awake.")))
      }
    }
  }

  private func finish(_ id: String, _ r: Result<(Int, Data), Error>) {
    guard let c = waiting.removeValue(forKey: id) else { return }
    c.resume(with: r)
  }

  func close() {
    pingTask?.cancel()
    task?.cancel(with: .goingAway, reason: nil)
    task = nil
    connected = false
    connecting = nil
    buffer = Data()
  }

  private func connect() async throws {
    if connected { return }
    if let c = connecting { return try await c.value }
    let c = Task { try await self.open() }
    connecting = c
    defer { connecting = nil }
    try await c.value
  }

  private func open() async throws {
    var lastError: Error = LinkError(message: "Couldn't reach the relay.")
    for _ in 0..<Relay.brokers.count {
      let url = URL(string: Relay.brokers[broker % Relay.brokers.count])!
      let t = URLSession.shared.webSocketTask(with: url, protocols: ["mqtt"])
      task = t
      t.resume()
      do {
        try await write(Packet.connect(clientId: "nexus-phone-\(UUID().uuidString.prefix(10))"))
        // Wait for CONNACK, then subscribe to answers.
        let ack = try await withThrowingTaskGroup(of: Bool.self) { g in
          g.addTask { try await self.readUntilConnack() }
          g.addTask { try await Task.sleep(for: .seconds(8)); throw LinkError(message: "The relay didn't answer.") }
          let r = try await g.next()!
          g.cancelAll()
          return r
        }
        guard ack else { throw LinkError(message: "The relay refused the connection.") }
        connected = true
        try await write(Packet.subscribe(id: 1, topic: "\(topic)/dn"))
        Task { await self.readLoop(t) }
        pingTask = Task {
          while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(20))
            try? await self.write(Packet.ping)
          }
        }
        return
      } catch {
        lastError = error
        t.cancel()
        broker += 1
      }
    }
    throw lastError
  }

  private func write(_ d: Data) async throws {
    guard let t = task else { throw LinkError(message: "The relay isn't connected.") }
    try await t.send(.data(d))
  }

  private func receiveChunk(_ t: URLSessionWebSocketTask) async throws {
    switch try await t.receive() {
    case .data(let d): buffer.append(d)
    case .string(let s): buffer.append(Data(s.utf8))
    @unknown default: break
    }
  }

  private func readUntilConnack() async throws -> Bool {
    guard let t = task else { return false }
    while true {
      try await receiveChunk(t)
      for p in takePackets() where p.type == 2 { return p.body.count > 1 && p.body[p.body.startIndex + 1] == 0 }
    }
  }

  private func readLoop(_ t: URLSessionWebSocketTask) async {
    while task === t {
      do {
        try await receiveChunk(t)
        for p in takePackets() where p.type == 3 { handlePublish(p.body) }
      } catch {
        connected = false
        for (_, c) in waiting { c.resume(throwing: LinkError(message: "The relay connection dropped. Try again.")) }
        waiting = [:]
        return
      }
    }
  }

  private func handlePublish(_ body: Data) {
    let b = [UInt8](body)
    guard b.count > 2 else { return }
    let n = Int(b[0]) << 8 | Int(b[1])
    guard b.count >= 2 + n else { return }
    let payload = Data(b[(2 + n)...])
    guard let box = try? AES.GCM.SealedBox(combined: payload), let plain = try? AES.GCM.open(box, using: key),
          let j = try? JSONSerialization.jsonObject(with: plain) as? [String: Any], let id = j["id"] as? String
    else { return }
    let status = j["status"] as? Int ?? 500
    finish(id, .success((status, Data((j["body"] as? String ?? "").utf8))))
  }

  private func takePackets() -> [(type: UInt8, body: Data)] {
    var out: [(UInt8, Data)] = []
    let b = [UInt8](buffer)
    var i = 0
    while b.count - i >= 2 {
      var len = 0, mul = 1, j = i + 1, ok = false
      for _ in 0..<4 where j < b.count {
        len += Int(b[j] & 127) * mul
        mul *= 128
        j += 1
        if b[j - 1] & 128 == 0 { ok = true; break }
      }
      guard ok, b.count - j >= len else { break }
      out.append((b[i] >> 4, Data(b[j..<(j + len)])))
      i = j + len
    }
    buffer = Data(b[i...])
    return out
  }
}

/// MQTT 3.1.1 packets, QoS 0.
enum Packet {
  static func varint(_ n: Int) -> [UInt8] {
    var n = n, out: [UInt8] = []
    repeat {
      var b = UInt8(n % 128)
      n /= 128
      if n > 0 { b |= 128 }
      out.append(b)
    } while n > 0
    return out
  }
  static func str(_ s: String) -> [UInt8] {
    let b = [UInt8](s.utf8)
    return [UInt8(b.count >> 8), UInt8(b.count & 255)] + b
  }
  static func make(_ head: UInt8, _ body: [UInt8]) -> Data { Data([head] + varint(body.count) + body) }
  static func connect(clientId: String) -> Data { make(0x10, str("MQTT") + [4, 0x02, 0, 30] + str(clientId)) }
  static func subscribe(id: UInt16, topic: String) -> Data { make(0x82, [UInt8(id >> 8), UInt8(id & 255)] + str(topic) + [0]) }
  static func publish(topic: String, payload: Data) -> Data { make(0x30, str(topic) + [UInt8](payload)) }
  static let ping = Data([0xC0, 0])
}
