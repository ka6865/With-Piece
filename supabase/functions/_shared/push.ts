// 푸시 알림 문구와 APNs 전송(설계 12.3). 문구에는 종류와 닉네임, 장수만 넣는다
import { importPKCS8, SignJWT } from "npm:jose@6.2.3";

export type PushKind = "joined" | "photos" | "comments" | "trips" | "deletion";

export function pushMessage(kind: PushKind, actorName: string | null, count: number) {
  const name = actorName?.trim() || "상대";
  switch (kind) {
    case "joined":
      return `${name}님과 연결됐어요. 함께 채울 조각을 찾아볼까요?`;
    case "photos":
      return `${name}님이 사진 ${count}장을 올렸어요`;
    case "comments":
      return count > 1 ? `${name}님이 글 ${count}개를 남겼어요` : `${name}님이 글을 남겼어요`;
    case "trips":
      return "함께 간 곳이 새로 확인됐어요";
    case "deletion":
      return `${name}님이 계정 삭제를 요청했어요. 함께한 기록은 지난 기록에서 30일 동안 볼 수 있어요`;
  }
}

export async function apnsJwt(teamId: string, keyId: string, pem: string) {
  const key = await importPKCS8(pem, "ES256");
  return await new SignJWT()
    .setProtectedHeader({ alg: "ES256", kid: keyId })
    .setIssuer(teamId)
    .setIssuedAt()
    .sign(key);
}

export type PushResult = "sent" | "gone" | "failed";

export async function sendApns(
  jwt: string,
  topic: string,
  device: { token: string; environment: "sandbox" | "production" },
  body: string,
  fetcher: typeof fetch = fetch,
): Promise<PushResult> {
  const host = device.environment === "production"
    ? "api.push.apple.com"
    : "api.sandbox.push.apple.com";
  const res = await fetcher(`https://${host}/3/device/${device.token}`, {
    method: "POST",
    headers: {
      authorization: `bearer ${jwt}`,
      "apns-topic": topic,
      "apns-push-type": "alert",
      "apns-priority": "10",
    },
    body: JSON.stringify({ aps: { alert: { title: "우리들의 조각", body }, sound: "default" } }),
  });
  if (res.ok) return "sent";
  const reason = (await res.json().catch(() => ({})))?.reason;
  // 앱 삭제나 다른 환경 토큰은 다시 보내도 실패하므로 지운다
  if (res.status === 410 || reason === "BadDeviceToken" || reason === "Unregistered") return "gone";
  console.error(JSON.stringify({ event: "apns_failed", status: res.status, reason }));
  return "failed";
}
