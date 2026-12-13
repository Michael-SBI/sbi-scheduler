// sched-signin: Google sign-in for the SBI Labour Scheduler.
// Google posts the signed ID token here (Sign in with Google, redirect mode). We check it was
// issued by Google for our client ID to a verified @spokebi.com.au account, start a 30-day
// session, and send the person back to the scheduler with the session token in the URL fragment.
import { createRemoteJWKSet, jwtVerify } from "npm:jose@5.9.6";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const GOOGLE_CLIENT_ID = "121882726405-n69mueebluqors4u98io0ohs682p83mn.apps.googleusercontent.com";
const DOMAIN = "spokebi.com.au";
const APP_URL = "https://michael-sbi.github.io/sbi-scheduler/";
const JWKS = createRemoteJWKSet(new URL("https://www.googleapis.com/oauth2/v3/certs"));

function back(fragment: string): Response {
  return new Response(null, { status: 303, headers: { Location: APP_URL + "#" + fragment, "Cache-Control": "no-store" } });
}
function fail(msg: string): Response {
  return back("signin_error=" + encodeURIComponent(msg));
}
function b64url(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}
async function sha256hex(text: string): Promise<string> {
  const d = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(d)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req) => {
  if (req.method !== "POST") return fail("Start from the scheduler page.");
  let credential = "";
  try {
    const form = await req.formData();
    credential = String(form.get("credential") ?? "");
  } catch {
    return fail("Sign-in didn't come through. Try again.");
  }
  if (!credential) return fail("Sign-in didn't come through. Try again.");

  let p: Record<string, unknown>;
  try {
    ({ payload: p } = await jwtVerify(credential, JWKS, {
      issuer: ["https://accounts.google.com", "accounts.google.com"],
      audience: GOOGLE_CLIENT_ID,
    }));
  } catch {
    return fail("Google sign-in couldn't be checked. Try again.");
  }

  const email = String(p.email ?? "").toLowerCase();
  if (p.hd !== DOMAIN || p.email_verified !== true || !email.endsWith("@" + DOMAIN)) {
    return fail("Use your Spoke Google account (@" + DOMAIN + ").");
  }

  const token = b64url(crypto.getRandomValues(new Uint8Array(32)));
  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
    auth: { persistSession: false },
  });
  const { error } = await sb.rpc("lab_session_create", {
    p_email: email,
    p_token_hash: await sha256hex(token),
    p_ua: (req.headers.get("user-agent") ?? "").slice(0, 300),
  });
  if (error) {
    console.error("lab_session_create failed", error.message);
    return fail("Couldn't start your session. Try again.");
  }
  return back("s=" + token);
});
