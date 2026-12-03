import assert from 'node:assert/strict';
import test from 'node:test';
import { exportPKCS8, jwtVerify, SignJWT, generateKeyPair } from 'npm:jose@6.2.3';
import {
  appleClientSecret, decryptRefreshToken, encryptRefreshToken,
  readAppleNotification, revokeAppleToken,
} from './_shared/apple-lifecycle.ts';

const storageKey = Buffer.alloc(32, 42).toString('base64');
const audience = 'kr.wooripiece.wooriPiece';
const { privateKey, publicKey } = await generateKeyPair('RS256');
const verify = (token, options) => jwtVerify(token, publicKey, options);
const createNotice = (events, aud = audience) => new SignJWT({ events })
  .setProtectedHeader({ alg: 'RS256' })
  .setIssuer('https://appleid.apple.com')
  .setAudience(aud)
  .setIssuedAt()
  .setJti('apple-event')
  .sign(privateKey);

test('토큰은 같은 계정과 Apple 신원에서만 복원된다', async () => {
  const encrypted = await encryptRefreshToken('apple-token', 'u1', 'sub1', storageKey);
  assert.doesNotMatch(encrypted, /apple-token/);
  assert.equal(await decryptRefreshToken(encrypted, 'u1', 'sub1', storageKey), 'apple-token');
  await assert.rejects(decryptRefreshToken(encrypted, 'u2', 'sub1', storageKey));
  await assert.rejects(decryptRefreshToken(encrypted, 'u1', 'sub2', storageKey));
});

test('서명과 대상 앱을 검증하고 Apple 식별자와 시각만 돌려준다', async () => {
  const events = { type: 'email-disabled', sub: 'sub1', event_time: 1780000000, email: 'hidden@example.com' };
  assert.deepEqual(await readAppleNotification(await createNotice(events), [audience], verify), {
    id: 'apple-event', type: 'email-disabled', subject: 'sub1', occurredAt: '2026-05-28T20:26:40.000Z',
  });
  await assert.rejects(readAppleNotification(await createNotice(events, 'different-app'), [audience], verify));
  const signed = await createNotice(events);
  const [header, payload, signature] = signed.split('.');
  const changed = (signature[0] === 'A' ? 'B' : 'A') + signature.slice(1);
  await assert.rejects(readAppleNotification(`${header}.${payload}.${changed}`, [audience], verify));
});

test('철회 성공만 정리를 진행시키고 서버 장애는 토큰을 드러내지 않는다', async () => {
  await revokeAppleToken('private-token', audience, 'private-secret', async (url, options) => {
    assert.equal(url, 'https://appleid.apple.com/auth/revoke');
    assert.equal(options.body.get('token_type_hint'), 'refresh_token');
    assert.equal(options.body.get('token'), 'private-token');
    return new Response(null, { status: 200 });
  });
  await assert.rejects(
    revokeAppleToken('private-token', audience, 'private-secret',
      async () => new Response('private-token', { status: 503 })),
    { message: 'apple_revoke_failed_503' },
  );
});

test('서버가 만든 Apple Client Secret은 네이티브 Bundle ID를 대상으로 한다', async () => {
  const { privateKey, publicKey } = await generateKeyPair('ES256', { extractable: true });
  const secret = await appleClientSecret(audience, 'team-id', 'key-id', await exportPKCS8(privateKey));
  const { payload, protectedHeader } = await jwtVerify(secret, publicKey, {
    algorithms: ['ES256'], audience: 'https://appleid.apple.com',
    issuer: 'team-id', subject: audience, requiredClaims: ['iat', 'exp'],
  });
  assert.equal(protectedHeader.kid, 'key-id');
  assert.equal(payload.exp - payload.iat, 300);
});
