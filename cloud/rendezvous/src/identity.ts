/**
 * Proving that a peer holds an identity, rather than merely knowing its name.
 *
 * A device key used to be a string, so anyone who learned it could take over
 * the identity it had claimed - and an identity that can be taken over is one
 * that no longer means "the machine the person is sitting at". A peer now
 * presents an Ed25519 public key and a signature over a fresh statement, so
 * possession of the private key is what carries the claim.
 *
 * The rendezvous never sees a private key, and the public key it does see is
 * of no use to anyone else: it authorises nothing except being the same
 * machine as last time.
 */

/** How far a signed statement's clock may be from ours. */
export const FRESHNESS_WINDOW_MS = 120_000;

/** A statement a peer signs, and the rendezvous checks. */
export interface SignedStatement {
  /** Base64 raw Ed25519 public key, 32 bytes. */
  deviceKey: string;
  /** Milliseconds since the epoch, as the peer sees it. */
  issuedAt: number;
  /** Base64, at least 16 bytes, never reused for the same purpose. */
  nonce: string;
  /** Base64 Ed25519 signature over the canonical text. */
  signature: string;
}

export type StatementPurpose = "identity" | "session";

function decodeBase64(value: string): Uint8Array | null {
  try {
    const binary = atob(value);
    const bytes = new Uint8Array(binary.length);
    for (let index = 0; index < binary.length; index += 1) {
      bytes[index] = binary.charCodeAt(index);
    }
    return bytes;
  } catch {
    return null;
  }
}

/**
 * The exact bytes a peer signs.
 *
 * The purpose and the subject are inside, so a signature that authorises
 * claiming an identity cannot be replayed to attach a socket to it, and one
 * made for a given identity cannot be presented for another.
 */
export function canonicalStatement(
  purpose: StatementPurpose,
  statement: SignedStatement,
  subject: string,
): string {
  return [
    "letsassist",
    "v1",
    purpose,
    statement.deviceKey,
    subject,
    String(statement.issuedAt),
    statement.nonce,
  ].join("|");
}

export type VerificationFailure =
  | "malformed"
  | "stale"
  | "bad-signature";

/**
 * True when the signature is the holder of deviceKey speaking, recently,
 * about this subject.
 */
export async function verifyStatement(
  purpose: StatementPurpose,
  statement: SignedStatement,
  subject: string,
  now: number,
): Promise<VerificationFailure | null> {
  const publicKey = decodeBase64(statement.deviceKey);
  const signature = decodeBase64(statement.signature);
  const nonce = decodeBase64(statement.nonce);
  if (publicKey === null || publicKey.length !== 32) {
    return "malformed";
  }
  if (signature === null || signature.length !== 64) {
    return "malformed";
  }
  if (nonce === null || nonce.length < 16) {
    return "malformed";
  }
  if (!Number.isFinite(statement.issuedAt)) {
    return "malformed";
  }
  // Both directions: a peer whose clock runs fast is as much a problem as a
  // captured statement being presented later.
  if (Math.abs(now - statement.issuedAt) > FRESHNESS_WINDOW_MS) {
    return "stale";
  }

  let key: CryptoKey;
  try {
    key = await crypto.subtle.importKey(
      "raw",
      publicKey as BufferSource,
      { name: "Ed25519" },
      false,
      ["verify"],
    );
  } catch {
    return "malformed";
  }

  const text = new TextEncoder().encode(
    canonicalStatement(purpose, statement, subject),
  );
  const valid = await crypto.subtle.verify(
    "Ed25519",
    key,
    signature as BufferSource,
    text as BufferSource,
  );
  return valid ? null : "bad-signature";
}

/** Reads a statement out of a request's query string, if it is all there. */
export function statementFromQuery(
  query: URLSearchParams,
): SignedStatement | null {
  const deviceKey = query.get("deviceKey");
  const issuedAt = query.get("issuedAt");
  const nonce = query.get("nonce");
  const signature = query.get("signature");
  if (
    deviceKey === null ||
    issuedAt === null ||
    nonce === null ||
    signature === null
  ) {
    return null;
  }
  return {
    deviceKey,
    issuedAt: Number(issuedAt),
    nonce,
    signature,
  };
}
