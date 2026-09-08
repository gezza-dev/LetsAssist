import type { SignedStatement } from "./identity";

// The messages that cross the rendezvous, and nothing more.
//
// The rendezvous introduces two peers and carries opaque envelopes between
// them. It deliberately cannot read what it carries: the authentication and
// the key exchange happen end to end, so a compromised rendezvous can watch
// who talks to whom and when, and can refuse to introduce them, but cannot
// impersonate either side or learn a temporary password.

/** What a peer says when its socket opens. */
export interface HelloMessage {
  type: "hello";
  /** An assisted machine waits to be reached; an assistant reaches for one. */
  role: "receiver" | "assistant";
  /**
   * Proof that this peer holds the private key it claims to. An assisted
   * machine must be the one that claimed the identity, or anyone who learned
   * nine digits could sit in its place and be handed the sessions meant for
   * it.
   */
  statement: SignedStatement;
  /** Opaque to the rendezvous; forwarded to the other peer untouched. */
  capabilities?: string;
  registrationAck?: boolean;
}

/** An assistant asking to be put through to an assisted machine. */
export interface ConnectMessage {
  type: "connect";
  id: string;
}

/** Anything the two peers say to each other. Never interpreted here. */
export interface RelayMessage {
  type: "relay";
  payload: string;
}

export type ClientMessage = HelloMessage | ConnectMessage | RelayMessage;

export interface RegisteredMessage {
  type: "registered";
  id: string;
}

/** Delivered to the assisted machine when an assistant asks for it. */
export interface SessionRequestMessage {
  type: "session-request";
  capabilities?: string;
}

/** Told to the assistant once the assisted machine's socket is attached. */
export interface PeerReadyMessage {
  type: "peer-ready";
  capabilities?: string;
}

export interface PeerGoneMessage {
  type: "peer-gone";
}

export interface ErrorMessage {
  type: "error";
  reason: string;
}

export type ServerMessage =
  | RegisteredMessage
  | SessionRequestMessage
  | PeerReadyMessage
  | PeerGoneMessage
  | RelayMessage
  | ErrorMessage;

/** Nine digits, the shape an operator reads out over the telephone. */
export const ID_LENGTH = 9;

export function isLetsAssistId(value: string): boolean {
  if (value.length !== ID_LENGTH) {
    return false;
  }
  for (const character of value) {
    if (character < "0" || character > "9") {
      return false;
    }
  }
  return true;
}

/**
 * A random nine-digit identity, never starting with a zero so that it survives
 * being written down, read aloud, and typed back in as a number.
 */
export function generateLetsAssistId(): string {
  const digits = new Uint8Array(ID_LENGTH);
  crypto.getRandomValues(digits);
  let result = String(1 + (digits[0]! % 9));
  for (let index = 1; index < ID_LENGTH; index += 1) {
    result += String(digits[index]! % 10);
  }
  return result;
}
