// 대기열에서 조용해진 알림 묶음을 꺼내 APNs로 보낸다. pg_cron이 30초마다 Vault 토큰으로 부른다
import { createClient } from "jsr:@supabase/supabase-js@2";
import { apnsJwt, type PushKind, pushMessage, sendApns } from "../_shared/push.ts";

// 사진을 연달아 올리는 동안은 기다렸다가 한 번에 알린다
const QUIET = "20 seconds";

Deno.serve(async (req) => {
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey);
  const header = req.headers.get("Authorization") ?? "";
  const token = header.startsWith("Bearer ") ? header.slice(7) : "";
  const authorized = token !== "" && (token === serviceKey ||
    (await supabase.rpc("cleanup_token_valid", { p_token: token })).data === true);
  if (!authorized) return new Response("unauthorized", { status: 401 });

  const batch = await supabase.rpc("claim_push_batch", { p_quiet: QUIET });
  if (batch.error) {
    console.error(JSON.stringify({ event: "push_claim_failed", message: batch.error.message }));
    return new Response("claim_failed", { status: 500 });
  }
  const rows = batch.data as {
    kind: PushKind;
    event_count: number;
    actor_name: string | null;
    tokens: { token: string; environment: "sandbox" | "production" }[];
  }[];
  if (rows.length === 0) return Response.json({ sent: 0 });

  const jwt = await apnsJwt(
    Deno.env.get("APPLE_TEAM_ID")!,
    Deno.env.get("APNS_KEY_ID")!,
    atob(Deno.env.get("APNS_PRIVATE_KEY_BASE64")!),
  );
  const topic = Deno.env.get("APPLE_NATIVE_CLIENT_ID")!;
  const gone: string[] = [];
  let sent = 0;
  let failed = 0;
  for (const row of rows) {
    const body = pushMessage(row.kind, row.actor_name, row.event_count);
    for (const device of row.tokens) {
      const result = await sendApns(jwt, topic, device, body).catch(() => "failed" as const);
      if (result === "sent") sent++;
      else if (result === "gone") gone.push(device.token);
      else failed++;
    }
  }
  if (gone.length > 0) await supabase.rpc("forget_push_tokens", { p_tokens: gone });
  return Response.json({ sent, failed, forgotten: gone.length });
});
