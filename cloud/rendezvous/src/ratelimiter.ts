import { DurableObject } from "cloudflare:workers";

/** How long a window lasts, and how much is allowed inside one. */
export interface Allowance {
  limit: number;
  windowMs: number;
}

/**
 * A fixed window per caller, counted in one place.
 *
 * Cloudflare's rate limiting binding is cheaper, but its counters are local to
 * the location the Worker runs in: an attacker spread across locations gets
 * the allowance many times over, which is the wrong property for the endpoint
 * that hands out identities. A Durable Object counts globally because there is
 * only one of it per caller, and it can be tested in the runtime it will run
 * in. Identity assignment happens once in a machine's life, so the cost of
 * being correct here is negligible.
 */
export class RateLimiter extends DurableObject<Env> {
  private readonly storage: SqlStorage;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.storage = ctx.storage.sql;
    this.storage.exec(
      `CREATE TABLE IF NOT EXISTS window (
         name TEXT PRIMARY KEY,
         started_at INTEGER NOT NULL,
         used INTEGER NOT NULL
       )`,
    );
  }

  /** Takes one from the allowance, and says whether there was one to take. */
  async take(name: string, allowance: Allowance): Promise<boolean> {
    const now = Date.now();
    const rows = this.storage
      .exec<{ started_at: number; used: number }>(
        "SELECT started_at, used FROM window WHERE name = ?",
        name,
      )
      .toArray();
    const current = rows[0];
    if (current === undefined || now - current.started_at >= allowance.windowMs) {
      this.storage.exec(
        `INSERT INTO window (name, started_at, used) VALUES (?, ?, 1)
         ON CONFLICT(name) DO UPDATE SET started_at = excluded.started_at,
                                         used = 1`,
        name,
        now,
      );
      return true;
    }
    if (current.used >= allowance.limit) {
      return false;
    }
    this.storage.exec(
      "UPDATE window SET used = used + 1 WHERE name = ?",
      name,
    );
    return true;
  }
}
