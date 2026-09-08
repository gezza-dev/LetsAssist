import { DurableObject } from "cloudflare:workers";
import { verifyStatement, type SignedStatement } from "./identity";
import type { ClientMessage, HelloMessage, ServerMessage } from "./protocol";

/**
 * How long a claimed identity survives without its owner being seen.
 *
 * Long enough that a machine switched off for a holiday keeps its number -
 * the number is written on a note beside the screen - and short enough that
 * an identity abandoned for good comes back into circulation rather than
 * shrinking the pool for ever.
 */
export const CLAIM_IDLE_EXPIRY_MS = 90 * 24 * 60 * 60 * 1000;

/** What a socket is, remembered across a hibernation. */
interface SocketRole {
  /** The identity this socket reached, which the object cannot infer. */
  id: string;
  role?: "receiver" | "assistant";
  deviceKey?: string;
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
         claimed_at INTEGER NOT NULL,
         last_seen_at INTEGER NOT NULL
       )`,
    );
    // Every nonce this identity has already answered to. A signature is a
    // bearer token for as long as it is fresh, so it must work exactly once.
    this.storage.exec(
      `CREATE TABLE IF NOT EXISTS spent_nonce (
         nonce TEXT PRIMARY KEY,
         seen_at INTEGER NOT NULL
       )`,
    );
  }

  /** True the first time this nonce is seen, false ever after. */
  private spend(nonce: string, now: number): boolean {
    this.storage.exec(
      "DELETE FROM spent_nonce WHERE seen_at < ?",
      now - CLAIM_IDLE_EXPIRY_MS,
    );
    const seen = this.storage
      .exec("SELECT 1 FROM spent_nonce WHERE nonce = ?", nonce)
      .toArray();
    if (seen.length > 0) {
      return false;
    }
    this.storage.exec(
      "INSERT INTO spent_nonce (nonce, seen_at) VALUES (?, ?)",
      nonce,
      now,
    );
    return true;
  }

  /**
   * Claims this identity for a device, or confirms a device already holds it.
   *
   * An identity belongs to the machine that first took it and to no other, so
   * that an ID read out over the telephone reaches the machine the person is
   * sitting at rather than whoever asked for it most recently.
   */
  async claim(
    id: string,
    statement: SignedStatement,
    subject: string,
  ): Promise<boolean> {
    const now = Date.now();
    // The subject is the identity when a machine is reclaiming one it already
    // holds, and "new" when it is asking for its first and cannot yet name
    // what it will be given. A "new" statement is therefore not bound to any
    // identity, and a captured one could be presented again within its two
    // minutes to draw another. That is squatting rather than impersonation -
    // the identities drawn belong to the same key - and the rate limit on
    // assignment is what bounds it.
    if (await verifyStatement("identity", statement, subject, now) !== null) {
      return false;
    }
    if (!this.spend(statement.nonce, now)) {
      return false;
    }
    const existing = this.storage
      .exec<{ device_key: string; last_seen_at: number }>(
        "SELECT device_key, last_seen_at FROM claim LIMIT 1",
      )
      .toArray();
    const current = existing[0];
    if (current !== undefined) {
      if (current.device_key === statement.deviceKey) {
        this.storage.exec("UPDATE claim SET last_seen_at = ?", now);
        return true;
      }
      // Someone else's, unless they have been gone long enough that the
      // identity counts as abandoned.
      if (now - current.last_seen_at < CLAIM_IDLE_EXPIRY_MS) {
        return false;
      }
      this.storage.exec("DELETE FROM claim");
    }
    this.storage.exec(
      `INSERT INTO claim (id, device_key, claimed_at, last_seen_at)
       VALUES (?, ?, ?, ?)`,
      id,
      statement.deviceKey,
      now,
      now,
    );
    return true;
  }

  async isClaimed(): Promise<boolean> {
    const rows = this.storage
      .exec<{ last_seen_at: number }>("SELECT last_seen_at FROM claim LIMIT 1")
      .toArray();
    const current = rows[0];
    if (current === undefined) {
      return false;
    }
    return Date.now() - current.last_seen_at < CLAIM_IDLE_EXPIRY_MS;
  }

  async fetch(request: Request): Promise<Response> {
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected a WebSocket upgrade", { status: 426 });
    }

    const id = new URL(request.url).searchParams.get("id") ?? "";

    const pair = new WebSocketPair();
    const client = pair[0];
    const server = pair[1];

    // Accepted for hibernation rather than with server.accept(): the object is
    // evicted from memory while nothing is being said, and no duration is
    // billed for a machine that is merely reachable.
    this.ctx.acceptWebSocket(server);
    // The object is addressed by a name derived from the identity but is never
    // told it, so the identity travels with the socket - and it must survive
    // hibernation, which is why it lives in the attachment and not a field.
    server.serializeAttachment({ id } satisfies SocketRole);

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
        await this.handleHello(socket, message);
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
    message: HelloMessage,
  ): Promise<void> {
    const attached = this.roleOf(socket);
    if (attached === null) {
      this.send(socket, { type: "error", reason: "unknown socket" });
      return;
    }
    if (attached.role !== undefined) {
      this.send(socket, { type: "error", reason: "already introduced" });
      return;
    }
    const { role, statement, capabilities } = message;
    if (role !== "receiver" && role !== "assistant") {
      this.send(socket, { type: "error", reason: "unknown role" });
      return;
    }

    const now = Date.now();
    // Bound to the identity and the role, so a signature made to attach as an
    // assistant cannot be replayed to attach as the assisted machine.
    const failure = await verifyStatement(
      "session",
      statement,
      `${attached.id}:${role}`,
      now,
    );
    if (failure !== null) {
      this.send(socket, { type: "error", reason: `signature ${failure}` });
      socket.close(1008, "signature rejected");
      return;
    }
    if (!this.spend(statement.nonce, now)) {
      this.send(socket, { type: "error", reason: "signature already used" });
      socket.close(1008, "signature already used");
      return;
    }

    // The assisted machine has to be the one that claimed the identity.
    // Without this, anyone who learned nine digits could sit in its place and
    // be handed the sessions meant for it.
    if (role === "receiver") {
      const owner = this.storage
        .exec<{ device_key: string }>("SELECT device_key FROM claim LIMIT 1")
        .toArray()[0];
      if (owner === undefined || owner.device_key !== statement.deviceKey) {
        this.send(socket, { type: "error", reason: "not this identity" });
        socket.close(1008, "not this identity");
        return;
      }
      this.storage.exec("UPDATE claim SET last_seen_at = ?", now);
    }

    // Only one machine of each role at a time. A second assisted machine
    // answering to the same identity would make which one an operator reaches
    // a matter of timing.
    const previous = this.counterpart(socket, role);
    if (previous !== null && role === "receiver") {
      // Ownership and a fresh signature were verified above. Withdraw the
      // old role before closing: its delayed close must not affect the new
      // presence, and queued messages must no longer be relayed from it.
      previous.serializeAttachment({ id: attached.id });
      previous.close(1000, "authenticated receiver reconnected");
    } else if (previous !== null) {
      this.send(socket, { type: "error", reason: `${role} already present` });
      socket.close(1008, `${role} already present`);
      return;
    }

    socket.serializeAttachment({
      id: attached.id,
      role,
      deviceKey: statement.deviceKey,
      capabilities,
    } satisfies SocketRole);

    // Opt-in keeps older clients, which do not know this message, compatible.
    if (message.registrationAck === true) {
      this.send(socket, { type: "registered", id: attached.id });
    }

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
    if (own === null || own.role === undefined) {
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
    if (own === null || own.role === undefined) {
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
