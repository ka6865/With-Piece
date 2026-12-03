import assert from 'node:assert/strict';
import test from 'node:test';
import { exportPKCS8, generateKeyPair, jwtVerify } from 'npm:jose@6.2.3';
import { apnsJwt, pushMessage, sendApns } from './_shared/push.ts';

test('문구에는 닉네임과 장수만 들어가고 이름이 없으면 상대로 부른다', () => {
  assert.equal(pushMessage('photos', '하나', 12), '하나님이 사진 12장을 올렸어요');
  assert.equal(pushMessage('comments', null, 1), '상대님이 글을 남겼어요');
  assert.equal(pushMessage('comments', '하나', 3), '하나님이 글 3개를 남겼어요');
  assert.equal(pushMessage('trips', '하나', 4), '함께 간 곳이 새로 확인됐어요');
});

test('APNs 토큰은 팀과 키 ID로 ES256 서명된다', async () => {
  const { privateKey, publicKey } = await generateKeyPair('ES256', { extractable: true });
  const jwt = await apnsJwt('TEAM', 'KEY', await exportPKCS8(privateKey));
  const { payload, protectedHeader } = await jwtVerify(jwt, publicKey);
  assert.equal(payload.iss, 'TEAM');
  assert.equal(protectedHeader.kid, 'KEY');
});

test('환경별 호스트로 보내고 만료 토큰은 gone으로 돌려준다', async () => {
  const calls = [];
  const fake = (status, body = {}) => async (url, init) => {
    calls.push({ url, init });
    return new Response(JSON.stringify(body), { status });
  };
  assert.equal(await sendApns('j', 'topic', { token: 't1', environment: 'sandbox' }, 'hi', fake(200)), 'sent');
  assert.equal(calls[0].url, 'https://api.sandbox.push.apple.com/3/device/t1');
  assert.equal(calls[0].init.headers['apns-topic'], 'topic');
  assert.equal(await sendApns('j', 'topic', { token: 't2', environment: 'production' }, 'hi', fake(410)), 'gone');
  assert.equal(calls[1].url, 'https://api.push.apple.com/3/device/t2');
  assert.equal(await sendApns('j', 'topic', { token: 't3', environment: 'production' }, 'hi',
    fake(400, { reason: 'BadDeviceToken' })), 'gone');
  assert.equal(await sendApns('j', 'topic', { token: 't4', environment: 'production' }, 'hi',
    fake(429, { reason: 'TooManyRequests' })), 'failed');
});
