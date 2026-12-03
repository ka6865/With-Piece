import {
  createRemoteJWKSet,
  customFetch,
  importPKCS8,
  jwtVerify,
  SignJWT,
} from "npm:jose@6.2.3";
import type { JWTPayload, JWTVerifyOptions } from "npm:jose@6.2.3";

const issuer = "https://appleid.apple.com";
export class AppleKeysUnavailable extends Error {}

const appleKeys = createRemoteJWKSet(new URL(issuer + "/auth/keys"), {
  [customFetch]: async (url, options) => {
    try {
      const response = await fetch(url, options);
      if (response.ok) return response;
    } catch {
      // 공개 키 요청의 네트워크 실패는 Apple의 재전송으로 복구한다.
    }
    throw new AppleKeysUnavailable();
  },
});
const encoder = new TextEncoder();
const decoder = new TextDecoder();
const verifyApple = (token: string, options: JWTVerifyOptions) =>
  jwtVerify(token, appleKeys, options);

export async function readAppleNotification(
  token: string,
  audiences: string[],
  verify: (
    token: string,
    options: JWTVerifyOptions,
  ) => Promise<{ payload: JWTPayload }> = verifyApple,
) {
  const { payload } = await verify(token, {
    issuer,
    audience: audiences,
    algorithms: ["RS256"],
    requiredClaims: ["iat", "jti"],
    maxTokenAge: "7 days",
    clockTolerance: 60,
  });
  const event = typeof payload.events === "string"
    ? JSON.parse(payload.events)
    : payload.events;
  if (
    !event || typeof event.sub !== "string" || !event.sub ||
    event.sub.length > 255 ||
    ![
      "email-disabled",
      "email-enabled",
      "consent-revoked",
      "account-deleted",
      "account-delete",
    ].includes(event.type) ||
    !Number.isSafeInteger(event.event_time) || event.event_time <= 0
  ) {
    throw new Error("invalid_apple_event");
  }
  // Apple의 샘플은 초를, 실제 일부 알림은 밀리초를 사용한다.
  const eventMs = event.event_time < 10_000_000_000
    ? event.event_time * 1000
    : event.event_time;
  if (
    eventMs > Date.now() + 60_000 || typeof payload.jti !== "string" ||
    !payload.jti || payload.jti.length > 255
  ) throw new Error("invalid_apple_event");
  return {
    id: payload.jti,
    subject: event.sub as string,
    type: event.type === "account-delete"
      ? "account-deleted"
      : event.type as string,
    occurredAt: new Date(eventMs).toISOString(),
  };
}

function decodeBase64(value: string) {
  return Uint8Array.from(atob(value), (char) => char.charCodeAt(0));
}

async function tokenKey(value: string) {
  const bytes = decodeBase64(value);
  if (bytes.length !== 32) throw new Error("invalid_apple_token_key");
  return await crypto.subtle.importKey("raw", bytes, "AES-GCM", false, [
    "encrypt",
    "decrypt",
  ]);
}

export async function encryptRefreshToken(
  token: string,
  userId: string,
  subject: string,
  secret: string,
) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt(
    {
      name: "AES-GCM",
      iv,
      additionalData: encoder.encode(JSON.stringify([userId, subject])),
    },
    await tokenKey(secret),
    encoder.encode(token),
  );
  return btoa(String.fromCharCode(...iv, ...new Uint8Array(encrypted)));
}

export async function decryptRefreshToken(
  encrypted: string,
  userId: string,
  subject: string,
  secret: string,
) {
  const data = decodeBase64(encrypted);
  const plaintext = await crypto.subtle.decrypt(
    {
      name: "AES-GCM",
      iv: data.slice(0, 12),
      additionalData: encoder.encode(JSON.stringify([userId, subject])),
    },
    await tokenKey(secret),
    data.slice(12),
  );
  return decoder.decode(plaintext);
}

export async function appleClientSecret(
  clientId: string,
  teamId: string,
  keyId: string,
  pem: string,
) {
  const key = await importPKCS8(pem, "ES256");
  return await new SignJWT()
    .setProtectedHeader({ alg: "ES256", kid: keyId })
    .setIssuer(teamId)
    .setSubject(clientId)
    .setAudience(issuer)
    .setIssuedAt()
    .setExpirationTime("5 minutes")
    .sign(key);
}

export function configuredAppleClientSecret(clientId: string) {
  return appleClientSecret(
    clientId,
    Deno.env.get("APPLE_TEAM_ID")!,
    Deno.env.get("APPLE_KEY_ID")!,
    atob(Deno.env.get("APPLE_PRIVATE_KEY_BASE64")!),
  );
}

export async function exchangeAppleCode(
  code: string,
  clientId: string,
  clientSecret: string,
) {
  const response = await fetch(issuer + "/auth/token", {
    method: "POST",
    body: new URLSearchParams({
      code,
      client_id: clientId,
      client_secret: clientSecret,
      grant_type: "authorization_code",
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error(`apple_exchange_failed_${response.status}`);
  const { refresh_token, id_token } = await response.json();
  if (
    typeof refresh_token !== "string" || !refresh_token ||
    refresh_token.length > 4096 ||
    typeof id_token !== "string"
  ) throw new Error("invalid_apple_token_response");
  const { payload } = await verifyApple(id_token, {
    issuer,
    audience: clientId,
    algorithms: ["RS256"],
    requiredClaims: ["exp", "iat", "sub"],
    clockTolerance: 60,
  });
  if (
    !payload.sub || payload.sub.length > 255 ||
    !Number.isSafeInteger(payload.iat)
  ) {
    throw new Error("invalid_apple_identity");
  }
  return {
    token: refresh_token,
    subject: payload.sub,
    authorizedAt: new Date(payload.iat! * 1000).toISOString(),
  };
}

export async function revokeAppleToken(
  token: string,
  clientId: string,
  clientSecret: string,
  request = fetch,
) {
  const response = await request(issuer + "/auth/revoke", {
    method: "POST",
    body: new URLSearchParams({
      client_id: clientId,
      client_secret: clientSecret,
      token,
      token_type_hint: "refresh_token",
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error(`apple_revoke_failed_${response.status}`);
}
