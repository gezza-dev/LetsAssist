import { Endpoint } from "./endpoint";
import { generateLetsAssistId, isLetsAssistId } from "./protocol";

export { Endpoint };

/** How many identities to try before giving up on finding a free one. */
const CLAIM_ATTEMPTS = 8;

function endpointFor(env: Env, id: string): DurableObjectStub<Endpoint> {
  // The identity is the address. Deriving the object's name from it is what
  // lets an assistant given nine digits reach the machine that registered
  // them, without a lookup table anywhere.
  return env.ENDPOINT.get(env.ENDPOINT.idFromName(`endpoint-${id}`));
}

/**
 * Assigns an identity to a device, or gives back the one it already holds.
 *
 * Identities are assigned here rather than generated on the machine, because
 * two machines that chose the same nine digits would be indistinguishable to
 * anyone dialling them. A candidate is drawn at random and offered to its own
 * object, which accepts it only if unclaimed or already this device's, so
 * uniqueness needs no central register and no lock.
 */
async function assignIdentity(
  env: Env,
  deviceKey: string,
  preferred: string | null,
): Promise<string | null> {
  if (preferred !== null && isLetsAssistId(preferred)) {
    if (await endpointFor(env, preferred).claim(preferred, deviceKey)) {
      return preferred;
    }
  }
  for (let attempt = 0; attempt < CLAIM_ATTEMPTS; attempt += 1) {
    const candidate = generateLetsAssistId();
    if (await endpointFor(env, candidate).claim(candidate, deviceKey)) {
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
      const deviceKey = url.searchParams.get("deviceKey") ?? "";
      if (deviceKey === "") {
        return Response.json({ error: "deviceKey is required" }, { status: 400 });
      }
      const preferred = url.searchParams.get("id");
      const assigned = await assignIdentity(env, deviceKey, preferred);
      if (assigned === null) {
        return Response.json({ error: "no identity available" }, { status: 503 });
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
      return endpointFor(env, id).fetch(request);
    }

    return new Response("Not found", { status: 404 });
  },
} satisfies ExportedHandler<Env>;
