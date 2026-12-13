import { bindings, defineConfig } from "cf/config";

export default defineConfig({
  worker: {
    name: "coda-partituras",
    compatibilityDate: "2026-12-12",
    env: {
      SUPABASE_URL: bindings.secret(),
      SUPABASE_ANON_KEY: bindings.secret(),
      SUPABASE_SERVICE_ROLE_KEY: bindings.secret(),
    },
    observability: {
      enabled: true,
    },
  },
});
