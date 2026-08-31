import { SELF } from "cloudflare:test";
import { describe, expect, it } from "vitest";
import type { ServerMessage } from "../src/protocol";

const BASE = "https://rendezvous.letsassist.net";

async function assignIdentity(deviceKey: string, preferred?: string) {
  const query = new URLSearchParams({ deviceKey });
  if (preferred !== undefined) {
    query.set("id", preferred);
  }
  const response = await SELF.fetch(`${BASE}/identity?${query}`, {
    method: "POST",
  });
  return { status: response.status, body: await response.json<{ id?: string; error?: string }>() };
}

async function openSocket(id: string): Promise<WebSocket> {
  const response = await SELF.fetch(`${BASE}/session?id=${id}`, {
    headers: { Upgrade: "websocket" },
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
    const timer = setTimeout(() => reject(new Error("no message arrived")), 2000);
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

describe("identity assignment", () => {
  it("gives a device nine digits that never start with a zero", async () => {
    const { status, body } = await assignIdentity("device-a");
    expect(status).toBe(200);
    expect(body.id).toMatch(/^[1-9][0-9]{8}$/);
  });

  it("gives the same device the same identity again", async () => {
    const first = await assignIdentity("device-b");
    const again = await assignIdentity("device-b", first.body.id);
    expect(again.body.id).toBe(first.body.id);
  });

  it("refuses to hand a claimed identity to another device", async () => {
    // The whole point of an identity read out over the telephone is that it
    // reaches the machine the person is sitting at. A second device taking it
    // would make that a matter of who asked last.
    const first = await assignIdentity("device-c");
    const stolen = await assignIdentity("device-d", first.body.id);
    expect(stolen.body.id).not.toBe(first.body.id);
    expect(stolen.body.id).toMatch(/^[1-9][0-9]{8}$/);
  });

  it("requires a device key", async () => {
    const response = await SELF.fetch(`${BASE}/identity`, { method: "POST" });
    expect(response.status).toBe(400);
  });
});

describe("sessions", () => {
  it("refuses a socket without a well-formed identity", async () => {
    const response = await SELF.fetch(`${BASE}/session?id=12345`, {
      headers: { Upgrade: "websocket" },
    });
    expect(response.status).toBe(400);
  });

  it("introduces an assistant to a waiting assisted machine", async () => {
    const { body } = await assignIdentity("device-e");
    const id = body.id!;

    const receiver = await openSocket(id);
    say(receiver, {
      type: "hello",
      role: "receiver",
      deviceKey: "device-e",
      capabilities: "screen,input",
    });

    const assistant = await openSocket(id);
    const requested = nextMessage(receiver);
    const ready = nextMessage(assistant);
    say(assistant, {
      type: "hello",
      role: "assistant",
      deviceKey: "device-f",
      capabilities: "view",
    });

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
    // the keys, the consent - travels inside these, and the rendezvous must be
    // able to carry them while understanding none of it.
    const { body } = await assignIdentity("device-g");
    const id = body.id!;
    const receiver = await openSocket(id);
    say(receiver, { type: "hello", role: "receiver", deviceKey: "device-g" });
    const assistant = await openSocket(id);
    say(assistant, { type: "hello", role: "assistant", deviceKey: "device-h" });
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
    const { body } = await assignIdentity("device-i");
    const socket = await openSocket(body.id!);
    const answer = nextMessage(socket);
    say(socket, { type: "relay", payload: "too early" });
    expect(await answer).toEqual({
      type: "error",
      reason: "introduce yourself first",
    });
  });

  it("refuses a second machine in the same role", async () => {
    // Two assisted machines answering to one identity would make which one an
    // operator reaches a matter of timing.
    const { body } = await assignIdentity("device-j");
    const id = body.id!;
    const first = await openSocket(id);
    say(first, { type: "hello", role: "receiver", deviceKey: "device-j" });
    const second = await openSocket(id);
    const refusal = nextMessage(second);
    say(second, { type: "hello", role: "receiver", deviceKey: "device-k" });
    expect(await refusal).toEqual({
      type: "error",
      reason: "receiver already present",
    });
  });

  it("tells a peer when the other one goes", async () => {
    const { body } = await assignIdentity("device-l");
    const id = body.id!;
    const receiver = await openSocket(id);
    say(receiver, { type: "hello", role: "receiver", deviceKey: "device-l" });
    const assistant = await openSocket(id);
    say(assistant, { type: "hello", role: "assistant", deviceKey: "device-m" });
    await nextMessage(receiver);

    const gone = nextMessage(receiver);
    assistant.close(1000, "done");
    expect(await gone).toEqual({ type: "peer-gone" });
  });

  it("answers a malformed message instead of dropping the socket", async () => {
    const { body } = await assignIdentity("device-n");
    const socket = await openSocket(body.id!);
    const answer = nextMessage(socket);
    socket.send("not json");
    expect(await answer).toEqual({
      type: "error",
      reason: "malformed message",
    });
  });
});
