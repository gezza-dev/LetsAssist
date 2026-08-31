import { defineWorkersConfig } from "@cloudflare/vitest-pool-workers/config";

// Runs the tests inside workerd, the same runtime Cloudflare deploys, so a
// Durable Object under test is a real one rather than an imitation of one.
export default defineWorkersConfig({
  test: {
    poolOptions: {
      workers: {
        wrangler: { configPath: "./wrangler.jsonc" },
      },
    },
  },
});
