import { Endpoint } from "./endpoint";
import { RateLimiter, type Allowance } from "./ratelimiter";
import { statementFromQuery } from "./identity";
import { generateLetsAssistId, isLetsAssistId } from "./protocol";

export { Endpoint, RateLimiter };

/** How many identities to try before giving up on finding a free one. */
const CLAIM_ATTEMPTS = 8;

/**
 * Assignment is once in a machine's life, so this is generous for anyone
 * honest and narrow for anyone drawing identities out of the pool to squat
 * them. The window is long because the cost of being wrong is a person unable
 * to install the application, not a lost packet.
 */
const IDENTITY_ALLOWANCE: Allowance = { limit: 10, windowMs: 60 * 60 * 1000 };

/** Opening sockets is cheap, but not free, and reconnection is normal. */
const SESSION_ALLOWANCE: Allowance = { limit: 120, windowMs: 60 * 1000 };

function endpointFor(env: Env, id: string): DurableObjectStub<Endpoint> {
  // The identity is the address. Deriving the object's name from it is what
  // lets an assistant given nine digits reach the machine that registered
  // them, without a lookup table anywhere.
  return env.ENDPOINT.get(env.ENDPOINT.idFromName(`endpoint-${id}`));
}

/**
 * Whether this caller may do this, counted globally.
 *
 * Keyed by the address Cloudflare saw the request come from. That is not an
 * identity - addresses are shared and are changed easily - so this bounds
 * abuse rather than preventing it, and is not the thing that keeps an
 * identity safe. The signature is.
 */
async function withinAllowance(
  env: Env,
  request: Request,
  name: string,
  allowance: Allowance,
): Promise<boolean> {
  const caller = request.headers.get("CF-Connecting-IP") ?? "unknown";
  const limiter = env.RATE_LIMITER.get(
    env.RATE_LIMITER.idFromName(`rate-${caller}`),
  );
  return limiter.take(name, allowance);
}

/**
 * Assigns an identity to a device, or gives back the one it already holds.
 *
 * Identities are assigned here rather than generated on the machine, because
 * two machines that chose the same nine digits would be indistinguishable to
 * anyone dialling them. A candidate is drawn at random and offered to its own
 * object, which accepts it only when unclaimed, already this device's, or
 * abandoned long enough to have come back into circulation - so uniqueness
 * needs no central register and no lock.
 */
async function assignIdentity(
  env: Env,
  request: Request,
  preferred: string | null,
): Promise<string | null> {
  const statement = statementFromQuery(new URL(request.url).searchParams);
  if (statement === null) {
    return null;
  }
  if (preferred !== null && isLetsAssistId(preferred)) {
    if (await endpointFor(env, preferred).claim(preferred, statement, preferred)) {
      return preferred;
    }
    // A signature for a known identity names it, so it cannot be carried to a
    // different one. There is nothing further to try.
    return null;
  }
  for (let attempt = 0; attempt < CLAIM_ATTEMPTS; attempt += 1) {
    const candidate = generateLetsAssistId();
    if (await endpointFor(env, candidate).claim(candidate, statement, "new")) {
      return candidate;
    }
  }
  return null;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    // Identity assignment is a plain request rather than part of the socket:
    // a machine asks once, in its life, and then holds what it was given.
    if (url.pathname === "/identity" && request.method === "POST") {
      if (!(await withinAllowance(env, request, "identity", IDENTITY_ALLOWANCE))) {
        return Response.json({ error: "too many requests" }, { status: 429 });
      }
      const preferred = url.searchParams.get("id");
      const assigned = await assignIdentity(env, request, preferred);
      if (assigned === null) {
        return Response.json(
          { error: "no identity available" },
          { status: 403 },
        );
      }
      return Response.json({ id: assigned });
    }

    if (url.pathname === "/session") {
      const id = url.searchParams.get("id") ?? "";
      if (!isLetsAssistId(id)) {
        return new Response("A nine-digit LetsAssist ID is required", {
          status: 400,
        });
      }
      if (!(await withinAllowance(env, request, "session", SESSION_ALLOWANCE))) {
        return new Response("Too many requests", { status: 429 });
      }
      return endpointFor(env, id).fetch(request);
    }

    return new Response("Not found", { status: 404 });
  },
} satisfies ExportedHandler<Env>;
