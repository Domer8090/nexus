/**
 * A very small MQTT 3.1.1 client over WebSocket (Node's built-in WebSocket), for the phone relay.
 * QoS 0 only: connect, subscribe, publish, ping. The iPhone app has the same client (Relay.swift).
 * Payloads are already sealed with AES-256-GCM before they get here, so the broker only sees
 * random topic names and ciphertext.
 */

export const BROKERS = ["wss://broker.emqx.io:8084/mqtt", "wss://broker.hivemq.com:8884/mqtt"];

const enc = new TextEncoder();

function varint(n: number): number[] {
  const out: number[] = [];
  do {
    let b = n % 128;
    n = Math.floor(n / 128);
    if (n > 0) b |= 128;
    out.push(b);
  } while (n > 0);
  return out;
}
const str = (s: string) => {
  const b = enc.encode(s);
  return [b.length >> 8, b.length & 255, ...b];
};
const packet = (head: number, body: number[] | Uint8Array) => new Uint8Array([head, ...varint(body.length), ...body]);

/** Exported for tests. */
export const mqttPackets = {
  connect: (clientId: string, keepAlive = 30) => packet(0x10, [...str("MQTT"), 4, 0x02, keepAlive >> 8, keepAlive & 255, ...str(clientId)]),
  subscribe: (id: number, topics: string[]) => packet(0x82, [id >> 8, id & 255, ...topics.flatMap((t) => [...str(t), 0])]),
  publish: (topic: string, payload: Uint8Array) => {
    const t = str(topic);
    const body = new Uint8Array(t.length + payload.length);
    body.set(t, 0);
    body.set(payload, t.length);
    return packet(0x30, body);
  },
  ping: () => new Uint8Array([0xc0, 0]),
};

/** Splits a byte stream into whole MQTT packets. Exported for tests. */
export function readPackets(buf: Uint8Array): { packets: { type: number; body: Uint8Array }[]; rest: Uint8Array } {
  const packets: { type: number; body: Uint8Array }[] = [];
  let i = 0;
  for (;;) {
    if (buf.length - i < 2) break;
    let len = 0;
    let mul = 1;
    let j = i + 1;
    let ok = false;
    for (let k = 0; k < 4 && j < buf.length; k++, j++) {
      len += (buf[j] & 127) * mul;
      mul *= 128;
      if (!(buf[j] & 128)) {
        ok = true;
        j++;
        break;
      }
    }
    if (!ok || buf.length - j < len) break;
    packets.push({ type: buf[i] >> 4, body: buf.slice(j, j + len) });
    i = j + len;
  }
  return { packets, rest: buf.slice(i) };
}

export type Message = { topic: string; payload: Uint8Array };

/**
 * Stays connected: reconnects with backoff, moving to the next broker after a failure, and
 * subscribes again each time. `topics()` is read on every connect, so new phones are picked up.
 */
export class MqttLink {
  private ws: WebSocket | null = null;
  private buf: Uint8Array = new Uint8Array(0);
  private ping: NodeJS.Timeout | null = null;
  private broker = 0;
  private tries = 0;
  private stopped = false;
  private subId = 1;
  connected = false;
  lastError: string | null = null;

  constructor(
    private topics: () => string[],
    private onMessage: (m: Message) => void,
  ) {}

  start() {
    this.stopped = false;
    this.open();
  }

  stop() {
    this.stopped = true;
    if (this.ping) clearInterval(this.ping);
    try {
      this.ws?.close();
    } catch {}
    this.ws = null;
    this.connected = false;
  }

  /** Subscribes now to topics added after connecting. */
  resubscribe() {
    const t = this.topics();
    if (this.connected && t.length) this.send(mqttPackets.subscribe(++this.subId & 0xffff || 1, t));
  }

  publish(topic: string, payload: Uint8Array): boolean {
    if (!this.connected) return false;
    this.send(mqttPackets.publish(topic, payload));
    return true;
  }

  private send(p: Uint8Array) {
    try {
      this.ws?.send(p);
    } catch {}
  }

  private open() {
    if (this.stopped) return;
    const url = BROKERS[this.broker % BROKERS.length];
    let ws: WebSocket;
    try {
      ws = new WebSocket(url, ["mqtt"]);
    } catch (e) {
      this.lastError = (e as Error).message;
      return this.retry();
    }
    ws.binaryType = "arraybuffer";
    this.ws = ws;
    ws.onopen = () => ws.send(mqttPackets.connect(`nexus-mac-${Math.random().toString(36).slice(2, 12)}`));
    ws.onmessage = (ev) => {
      const d = new Uint8Array(ev.data as ArrayBuffer);
      const all = new Uint8Array(this.buf.length + d.length);
      all.set(this.buf, 0);
      all.set(d, this.buf.length);
      const { packets, rest } = readPackets(all);
      this.buf = rest;
      for (const p of packets) this.handle(p);
    };
    ws.onerror = () => (this.lastError = `Couldn't reach ${new URL(url).hostname}.`);
    ws.onclose = () => {
      const was = this.connected;
      this.connected = false;
      if (this.ping) clearInterval(this.ping);
      if (this.ws === ws) this.ws = null;
      if (!was) this.broker++;
      this.retry();
    };
  }

  private retry() {
    if (this.stopped) return;
    const wait = Math.min(30_000, 1000 * 2 ** Math.min(this.tries++, 5));
    setTimeout(() => this.open(), wait);
  }

  private handle(p: { type: number; body: Uint8Array }) {
    if (p.type === 2) {
      // CONNACK
      if (p.body[1] !== 0) {
        this.lastError = `The relay refused the connection (${p.body[1]}).`;
        return this.ws?.close();
      }
      this.connected = true;
      this.tries = 0;
      this.lastError = null;
      this.resubscribe();
      this.ping = setInterval(() => this.send(mqttPackets.ping()), 20_000);
    } else if (p.type === 3) {
      // PUBLISH, QoS 0: topic, then payload.
      const n = (p.body[0] << 8) | p.body[1];
      const topic = new TextDecoder().decode(p.body.slice(2, 2 + n));
      this.onMessage({ topic, payload: p.body.slice(2 + n) });
    }
  }
}
