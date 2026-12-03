import { createClient } from "jsr:@supabase/supabase-js@2";
import {
  AppleKeysUnavailable,
  configuredAppleClientSecret,
  encryptRefreshToken,
  exchangeAppleCode,
  readAppleNotification,
} from "../_shared/apple-lifecycle.ts";

Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return new Response(null, { status: 405, headers: { Allow: "POST" } });
  }
  const clientId = Deno.env.get("APPLE_NATIVE_CLIENT_ID");
  if (!clientId) return new Response(null, { status: 503 });
  let body: Record<string, unknown>;
  try {
    const text = await req.text();
    if (text.length > 16_384) return new Response(null, { status: 413 });
    body = JSON.parse(text);
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      throw new Error();
    }
  } catch {
    return new Response(null, { status: 400 });
  }
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { autoRefreshToken: false, persistSession: false } },
  );

  if (typeof body.payload === "string") {
    let event;
    try {
      const webClientId = Deno.env.get("APPLE_WEB_CLIENT_ID");
      event = await readAppleNotification(
        body.payload,
        webClientId ? [clientId, webClientId] : [clientId],
      );
    } catch (error) {
      return new Response(null, {
        status: error instanceof AppleKeysUnavailable ? 503 : 400,
      });
    }
    const { error } = await supabase.rpc("apply_apple_account_event", {
      p_subject: event.subject,
      p_event_type: event.type,
      p_occurred_at: event.occurredAt,
    });
    return new Response(null, { status: error ? 503 : 200 });
  }

  const header = req.headers.get("Authorization");
  if (!header?.startsWith("Bearer ")) {
    return new Response(null, { status: 401 });
  }
  const { data: { user }, error: authError } = await supabase.auth.getUser(
    header.slice(7),
  );
  if (authError || !user) return new Response(null, { status: 401 });
  if (!user.identities?.some((identity) => identity.provider === "apple")) {
    return new Response(null, { status: 403 });
  }
  if (typeof body.code !== "string" || !body.code || body.code.length > 4096) {
    return new Response(null, { status: 400 });
  }

  try {
    const secret = await configuredAppleClientSecret(clientId);
    const apple = await exchangeAppleCode(body.code, clientId, secret);
    const encrypted = await encryptRefreshToken(
      apple.token,
      user.id,
      apple.subject,
      Deno.env.get("APPLE_TOKEN_ENCRYPTION_KEY")!,
    );
    const { data, error } = await supabase.rpc("store_apple_credential", {
      p_user_id: user.id,
      p_subject: apple.subject,
      p_ciphertext: encrypted,
      p_authorized_at: apple.authorizedAt,
    });
    if (error) return new Response(null, { status: 503 });
    return new Response(null, { status: data === true ? 204 : 403 });
  } catch {
    // Apple 응답에는 인증 코드나 토큰이 포함될 수 있다.
    return new Response(null, { status: 502 });
  }
});
