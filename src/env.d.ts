/// <reference types="astro/client" />

declare namespace App {
  interface Locals {
    authContext?: Promise<import("./lib/auth").AuthContext>;
  }
}

declare module "cloudflare:workers" {
  export const env: {
    SUPABASE_URL?: string;
    PUBLIC_SUPABASE_URL?: string;
    SUPABASE_ANON_KEY?: string;
    SUPABASE_PUBLISHABLE_KEY?: string;
    PUBLIC_SUPABASE_ANON_KEY?: string;
    PUBLIC_SUPABASE_PUBLISHABLE_KEY?: string;
    SUPABASE_SERVICE_ROLE_KEY?: string;
    SUPABASE_SECRET_KEY?: string;
  };
}
