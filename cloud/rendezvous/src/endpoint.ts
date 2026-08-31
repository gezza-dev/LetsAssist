import { DurableObject } from "cloudflare:workers";
import type {
  ClientMessage,
  ServerMessage,
} from "./protocol";

/** What a socket is, remembered across a hibernation. */
interface SocketRole {
  role: "receiver" | "assistant";
  deviceKey: string;
  capabilities?: string;
}

/**
 * One LetsAssist identity, and the two sockets that meet at it.
 *
 * There is one of these per nine-digit ID, which is what makes the identity
 * the address: an assistant given 366193035 reaches the same object the
 * assisted machine registered with, wherever either of them is.
 *
 * Sockets are accepted through the hibernation API rather than held in
 * memory. An assisted machine keeps its socket open from the moment the
 * application starts until it is closed, which is almost always idle time; a
 * hibernating object costs nothing for it, while an object kept resident
 * would be billed for every waiting machine.
 */
export class Endpoint extends DurableObject<Env> {
  private readonly storage: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.storage = ctx.storage.sql;
    this.storage.exec(
      `CREATE TABLE IF NOT EXISTS claim (
         id TEXT PRIMARY KEY,
         device_key TEXT NOT NULL,
         claimed_at INTEGER NOT NULL
       )`,
    );
  }

  /**
   * Claims this identity for a device, or confirms a device already holds it.
   *
   * An identity belongs to the machine that first took it and to no other, so
   * that an ID read out over the telephone reaches the machine the person is
   * sitting at rather than whoever asked for it most recently.
   */
  async claim(id: string, deviceKey: string): Promise<boolean> {
    const existing = this.storage
      .exec<{ device_key: string }>("SELECT device_key FROM claim LIMIT 1")
      .toArray();
    if (existing.length > 0) {
      return existing[0]!.device_key === deviceKey;
    }
    this.storage.exec(
      "INSERT INTO claim (id, device_key, claimed_at) VALUES (?, ?, ?)",
      id,
      deviceKey,
      Date.now(),
    );
    return true;
  }

  async isClaimed(): Promise<boolean> {
    return (
      this.storage.exec("SELECT 1 FROM claim LIMIT 1").toArray().length > 0
    );
  }

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected a WebSocket upgrade", { status: 426 });
    }

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];

    // Accepted for hibernation rather than with server.accept(): the object is
    // evicted from memory while nothing is being said, and no duration is
    // billed for a machine that is merely reachable.
    this.ctx.acceptWebSocket(server);

    return new Response(null, { status: 101, webSocket: client });
  }

  private send(socket: WebSocket, message: ServerMessage): void {
    try {
      socket.send(JSON.stringify(message));
    } catch {
      // A socket that has already gone is not a failure worth propagating: the
      // close handler will deal with it.
    }
  }

  private roleOf(socket: WebSocket): SocketRole | null {
    const attached = socket.deserializeAttachment() as SocketRole | null;
    return attached ?? null;
  }

  private counterpart(
    socket: WebSocket,
    role: "receiver" | "assistant",
  ): WebSocket | null {
    for (const other of this.ctx.getWebSockets()) {
      if (other === socket) {
        continue;
      }
      if (this.roleOf(other)?.role === role) {
        return other;
      }
    }
    return null;
  }

  async webSocketMessage(
    socket: WebSocket,
    received: string | ArrayBuffer,
  ): Promise<void> {
    if (typeof received !== "string") {
      this.send(socket, { type: "error", reason: "expected text" });
      return;
    }
    let message: ClientMessage;
    try {
      message = JSON.parse(received) as ClientMessage;
    } catch {
      this.send(socket, { type: "error", reason: "malformed message" });
      return;
    }

    switch (message.type) {
      case "hello":
        await this.handleHello(socket, message.role, message.deviceKey,
          message.capabilities);
        return;
      case "relay":
        this.handleRelay(socket, message.payload);
        return;
      case "connect":
        // The identity is chosen by which object the socket reached, so an
        // assistant that is already here has nothing left to ask for.
        this.send(socket, { type: "error", reason: "already connected" });
        return;
      default:
        this.send(socket, { type: "error", reason: "unknown message" });
    }
  }

  private async handleHello(
    socket: WebSocket,
    role: "receiver" | "assistant",
    deviceKey: string,
    capabilities?: string,
  ): Promise<void> {
    if (this.roleOf(socket) !== null) {
      this.send(socket, { type: "error", reason: "already introduced" });
      return;
    }
    if (deviceKey === "") {
      this.send(socket, { type: "error", reason: "device key is required" });
      return;
    }

    // Only one machine of each role at a time. A second assisted machine
    // answering to the same identity would make which one an operator reaches
    // a matter of timing.
    if (this.counterpart(socket, role) !== null) {
      this.send(socket, { type: "error", reason: `${role} already present` });
      socket.close(1008, `${role} already present`);
      return;
    }

    socket.serializeAttachment({ role, deviceKey, capabilities });

    const other = this.counterpart(
      socket,
      role === "receiver" ? "assistant" : "receiver",
    );
    if (other === null) {
      return;
    }
    const otherRole = this.roleOf(other);
    if (role === "assistant") {
      this.send(other, { type: "session-request", capabilities });
      this.send(socket, {
        type: "peer-ready",
        capabilities: otherRole?.capabilities,
      });
    } else {
      this.send(other, { type: "peer-ready", capabilities });
      this.send(socket, {
        type: "session-request",
        capabilities: otherRole?.capabilities,
      });
    }
  }

  /**
   * Carries an envelope to the other peer without opening it. Everything that
   * decides whether the session may happen - the password, the keys, the
   * consent - is inside, and stays inside.
   */
  private handleRelay(socket: WebSocket, payload: string): void {
    const own = this.roleOf(socket);
    if (own === null) {
      this.send(socket, { type: "error", reason: "introduce yourself first" });
      return;
    }
    const other = this.counterpart(
      socket,
      own.role === "receiver" ? "assistant" : "receiver",
    );
    if (other === null) {
      this.send(socket, { type: "error", reason: "no peer" });
      return;
    }
    this.send(other, { type: "relay", payload });
  }

  async webSocketClose(socket: WebSocket): Promise<void> {
    const own = this.roleOf(socket);
    if (own === null) {
      return;
    }
    const other = this.counterpart(
      socket,
      own.role === "receiver" ? "assistant" : "receiver",
    );
    if (other !== null) {
      this.send(other, { type: "peer-gone" });
    }
  }
}
