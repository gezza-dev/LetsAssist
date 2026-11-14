import { SELF } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import { canonicalStatement, type SignedStatement } from "../src/identity";
import type { ServerMessage } from "../src/protocol";

const BASE = "https://rendezvous.letsassist.net";

function toBase64(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary);
}

/** A device, as the Pascal client will be: a key pair and nothing else. */
class Device {
  private constructor(
    readonly deviceKey: string,
    private readonly privateKey: CryptoKey,
  ) {}

  static async create(): Promise<Device> {
    const pair = (await crypto.subtle.generateKey({ name: "Ed25519" }, true, [
      "sign",
      "verify",
    ])) as CryptoKeyPair;
    const raw = (await crypto.subtle.exportKey(
      "raw",
      pair.publicKey,
    )) as ArrayBuffer;
    return new Device(toBase64(new Uint8Array(raw)), pair.privateKey);
  }

  async sign(
    purpose: "identity" | "session",
    subject: string,
    issuedAt = Date.now(),
  ): Promise<SignedStatement> {
    const nonce = toBase64(crypto.getRandomValues(new Uint8Array(16)));
    const partial = {
      deviceKey: this.deviceKey,
      issuedAt,
      nonce,
      signature: "",
    };
    const text = new TextEncoder().encode(
      canonicalStatement(purpose, partial, subject),
    );
    const signature = await crypto.subtle.sign(
      "Ed25519",
      this.privateKey,
      text,
    );
    return { ...partial, signature: toBase64(new Uint8Array(signature)) };
  }
}

function query(statement: SignedStatement, id?: string): string {
  const parameters = new URLSearchParams({
    deviceKey: statement.deviceKey,
    issuedAt: String(statement.issuedAt),
    nonce: statement.nonce,
    signature: statement.signature,
  });
  if (id !== undefined) {
    parameters.set("id", id);
  }
  return parameters.toString();
}

/**
 * Asks for an identity. A first request signs for "new" because the machine
 * does not yet know what it will be given; a machine that already holds one
 * signs for that identity, which is what binds the signature to it.
 */
let callerCounter = 0;

/** A distinct caller address per test, so one test cannot spend another's
 *  allowance. The test that is about the allowance passes a fixed one. */
function nextCaller(): string {
  callerCounter += 1;
  return `203.0.113.${callerCounter % 250}-${callerCounter}`;
}

async function assign(device: Device, id?: string, caller = nextCaller()) {
  const statement = await device.sign("identity", id ?? "new");
  const response = await SELF.fetch(
    `${BASE}/identity?${query(statement, id)}`,
    { method: "POST", headers: { "CF-Connecting-IP": caller } },
  );
  return {
    status: response.status,
    body: await response.json<{ id?: string; error?: string }>(),
  };
}

async function openSocket(id: string): Promise<WebSocket> {
  const response = await SELF.fetch(`${BASE}/session?id=${id}`, {
    headers: { Upgrade: "websocket", "CF-Connecting-IP": nextCaller() },
  });
  expect(response.status).toBe(101);
  const socket = response.webSocket;
  if (socket === null) {
    throw new Error("the rendezvous did not return a socket");
  }
  socket.accept();
  return socket;
}

/** The next message this socket receives, or a failure if none arrives. */
function nextMessage(socket: WebSocket): Promise<ServerMessage> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(
      () => reject(new Error("no message arrived")),
      2000,
    );
    socket.addEventListener(
      "message",
      (event) => {
        clearTimeout(timer);
        resolve(JSON.parse(event.data as string) as ServerMessage);
      },
      { once: true },
    );
  });
}

function say(socket: WebSocket, message: unknown): void {
  socket.send(JSON.stringify(message));
}

async function introduce(
  socket: WebSocket,
  device: Device,
  id: string,
  role: "receiver" | "assistant",
  capabilities?: string,
): Promise<void> {
  const statement = await device.sign("session", `${id}:${role}`);
  say(socket, { type: "hello", role, statement, capabilities });
}

/** An identity with its assisted machine already attached. */
async function readyIdentity(capabilities?: string) {
  const device = await Device.create();
  const { body } = await assign(device);
  const id = body.id!;
  const socket = await openSocket(id);
  await introduce(socket, device, id, "receiver", capabilities);
  return { device, id, socket };
}

describe("identity assignment", () => {
  it("gives a device nine digits that never start with a zero", async () => {
    const { status, body } = await assign(await Device.create());
    expect(status).toBe(200);
    expect(body.id).toMatch(/^[1-9][0-9]{8}$/);
  });

  it("gives the same device the same identity again", async () => {
    const device = await Device.create();
    const first = await assign(device);
    const again = await assign(device, first.body.id);
    expect(again.body.id).toBe(first.body.id);
  });

  it("refuses another device holding only the number", async () => {
    // The whole point of an identity read out over the telephone is that it
    // reaches the machine the person is sitting at. Knowing the digits must
    // not be enough to become that machine.
    const owner = await Device.create();
    const first = await assign(owner);
    const stranger = await assign(await Device.create(), first.body.id);
    expect(stranger.status).toBe(403);
  });

  it("refuses a statement signed for a different identity", async () => {
    const device = await Device.create();
    const mine = await assign(device);
    const other = await assign(await Device.create());
    // Signed for one identity, presented for another.
    const statement = await device.sign("identity", mine.body.id!);
    const response = await SELF.fetch(
      `${BASE}/identity?${query(statement, other.body.id!)}`,
      { method: "POST", headers: { "CF-Connecting-IP": nextCaller() } },
    );
    expect(response.status).toBe(403);
  });

  it("refuses a statement that is too old", async () => {
    const device = await Device.create();
    const statement = await device.sign(
      "identity",
      "new",
      Date.now() - 10 * 60 * 1000,
    );
    const response = await SELF.fetch(`${BASE}/identity?${query(statement)}`, {
      method: "POST",
      headers: { "CF-Connecting-IP": nextCaller() },
    });
    expect(response.status).toBe(403);
  });

  it("refuses a statement with no signature at all", async () => {
    const response = await SELF.fetch(`${BASE}/identity`, {
      method: "POST",
      headers: { "CF-Connecting-IP": nextCaller() },
    });
    expect(response.status).toBe(403);
  });

  it("refuses to reuse a signature", async () => {
    // A signature is a bearer token for as long as it is fresh, so it has to
    // work exactly once.
    const device = await Device.create();
    const first = await assign(device);
    const statement = await device.sign("identity", first.body.id!);
    const once = await SELF.fetch(
      `${BASE}/identity?${query(statement, first.body.id!)}`,
      { method: "POST", headers: { "CF-Connecting-IP": nextCaller() } },
    );
    expect(once.status).toBe(200);
    const twice = await SELF.fetch(
      `${BASE}/identity?${query(statement, first.body.id!)}`,
      { method: "POST", headers: { "CF-Connecting-IP": nextCaller() } },
    );
    expect(twice.status).toBe(403);
  });
});

describe("sessions", () => {
  it("refuses a socket without a well-formed identity", async () => {
    const response = await SELF.fetch(`${BASE}/session?id=12345`, {
      headers: { Upgrade: "websocket", "CF-Connecting-IP": nextCaller() },
    });
    expect(response.status).toBe(400);
  });

  it("refuses to seat a stranger as the assisted machine", async () => {
    // Anyone can open a socket to an identity - the digits are meant to be
    // told to people. Being handed the sessions meant for that machine is
    // what has to require the key.
    const { id } = await readyIdentity();
    const stranger = await Device.create();
    const socket = await openSocket(id);
    const refusal = nextMessage(socket);
    await introduce(socket, stranger, id, "receiver");
    expect(await refusal).toEqual({
      type: "error",
      reason: "not this identity",
    });
  });

  it("refuses a signature made for the other role", async () => {
    const { device, id } = await readyIdentity();
    const socket = await openSocket(id);
    const refusal = nextMessage(socket);
    // Signed to attach as an assistant, presented to attach as the machine.
    const statement = await device.sign("session", `${id}:assistant`);
    say(socket, { type: "hello", role: "receiver", statement });
    expect(await refusal).toEqual({
      type: "error",
      reason: "signature bad-signature",
    });
  });

  it("introduces an assistant to a waiting assisted machine", async () => {
    const { id, socket: receiver } = await readyIdentity("screen,input");
    const assistant = await openSocket(id);
    const requested = nextMessage(receiver);
    const ready = nextMessage(assistant);
    await introduce(assistant, await Device.create(), id, "assistant", "view");

    expect(await requested).toEqual({
      type: "session-request",
      capabilities: "view",
    });
    expect(await ready).toEqual({
      type: "peer-ready",
      capabilities: "screen,input",
    });
  });

  it("carries envelopes between the peers without reading them", async () => {
    // Everything that decides whether the session may happen - the password,
    // the keys, the consent - travels inside these, and the rendezvous must
    // carry them while understanding none of it.
    const { id, socket: receiver } = await readyIdentity();
    const assistant = await openSocket(id);
    await introduce(assistant, await Device.create(), id, "assistant");
    await nextMessage(receiver);

    const arriving = nextMessage(receiver);
    say(assistant, { type: "relay", payload: "opaque-credential-request" });
    expect(await arriving).toEqual({
      type: "relay",
      payload: "opaque-credential-request",
    });

    const returning = nextMessage(assistant);
    say(receiver, { type: "relay", payload: "opaque-credential-response" });
    expect(await returning).toEqual({
      type: "relay",
      payload: "opaque-credential-response",
    });
  });

  it("refuses to relay before a peer has introduced itself", async () => {
    const { id } = await readyIdentity();
    const socket = await openSocket(id);
    const answer = nextMessage(socket);
    say(socket, { type: "relay", payload: "too early" });
    expect(await answer).toEqual({
      type: "error",
      reason: "introduce yourself first",
    });
  });

  it("replaces an obsolete receiver only after fresh owner authentication", async () => {
    const { device, id, socket: oldReceiver } = await readyIdentity();
    const assistant = await openSocket(id);
    const firstRequest = nextMessage(oldReceiver);
    const firstReady = nextMessage(assistant);
    await introduce(assistant, await Device.create(), id, "assistant");
    await firstRequest;
    await firstReady;
    const second = await openSocket(id);
    const messages: ServerMessage[] = [];
    assistant.addEventListener("message", e => { messages.push(JSON.parse(e.data as string)); });
    const registered = nextMessage(second);
    const ready = nextMessage(assistant);
    const statement = await device.sign("session", `${id}:receiver`);
    say(second, { type: "hello", role: "receiver", statement, registrationAck: true });
    expect(await registered).toEqual({ type: "registered", id });
    expect((await ready).type).toBe("peer-ready");
    await new Promise(resolve => setTimeout(resolve, 50));
    const delivered = nextMessage(second);
    say(assistant, { type: "relay", payload: "after network change" });
    expect(await delivered).toEqual({ type: "relay", payload: "after network change" });
    expect(messages.some(m => m.type === "peer-gone")).toBe(false);

    const impostor = await openSocket(id);
    const refused = nextMessage(impostor);
    await introduce(impostor, await Device.create(), id, "receiver");
    expect(await refused).toEqual({ type: "error", reason: "not this identity" });
    const replay = await openSocket(id);
    const replayRefused = nextMessage(replay);
    say(replay, { type: "hello", role: "receiver", statement });
    expect(await replayRefused).toEqual({ type: "error", reason: "signature already used" });
    const stillDelivered = nextMessage(second);
    say(assistant, { type: "relay", payload: "owner still reachable" });
    expect(await stillDelivered).toEqual({ type: "relay", payload: "owner still reachable" });
  });

  it("tells a peer when the other one goes", async () => {
    const { id, socket: receiver } = await readyIdentity();
    const assistant = await openSocket(id);
    await introduce(assistant, await Device.create(), id, "assistant");
    await nextMessage(receiver);

    const gone = nextMessage(receiver);
    assistant.close(1000, "done");
    expect(await gone).toEqual({ type: "peer-gone" });
  });

  it("answers a malformed message instead of dropping the socket", async () => {
    const { id } = await readyIdentity();
    const socket = await openSocket(id);
    const answer = nextMessage(socket);
    socket.send("not json");
    expect(await answer).toEqual({
      type: "error",
      reason: "malformed message",
    });
  });
});

describe("rate limiting", () => {
  it("stops one caller drawing identities out of the pool", async () => {
    // Identities are a finite pool and assignment needs no prior standing, so
    // the only thing between an attacker and squatting a large part of it is
    // this. Counted globally, in one object per caller, because a per-location
    // count gives whoever spreads out the allowance many times over.
    let refused = 0;
    for (let attempt = 0; attempt < 14; attempt += 1) {
      const outcome = await assign(await Device.create(), undefined, "198.51.100.7");
      if (outcome.status === 429) {
        refused += 1;
      }
    }
    expect(refused).toBeGreaterThan(0);
  });
});
