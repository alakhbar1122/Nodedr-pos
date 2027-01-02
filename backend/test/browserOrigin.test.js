const test = require('node:test');
const assert = require('node:assert/strict');
const { createBrowserOriginGuard } = require('../src/middleware/browserOrigin');

function runGuard({ method = 'POST', cookie = 'session-token', origin, trustedOrigin, path = '/api/products' } = {}) {
  let nextCalled = false;
  let statusCode = 200;
  let responseBody;

  const req = {
    method,
    path,
    cookies: cookie ? { nodedr_session: cookie } : {},
    headers: {
      ...(origin !== undefined ? { origin } : {}),
      ...(trustedOrigin !== undefined ? { 'x-mech-gadgets-gateway-origin': trustedOrigin } : {}),
    },
  };
  const res = {
    status(code) { statusCode = code; return this; },
    json(body) { responseBody = body; return this; },
  };

  createBrowserOriginGuard({ frontendOrigin: 'http://127.0.0.1:19940' })(
    req, res, () => { nextCalled = true; }
  );

  return { nextCalled, statusCode, responseBody };
}

test('allows a same-origin cashier request using the validated LAN host', () => {
  const r = runGuard({
    origin: 'http://192.168.1.10:19940',
    trustedOrigin: 'http://192.168.1.10:19940',
  });
  assert.equal(r.nextCalled, true);
});

test('rejects a foreign browser origin carrying the session cookie', () => {
  const r = runGuard({
    origin: 'https://attacker.example',
    trustedOrigin: 'http://192.168.1.10:19940',
  });
  assert.equal(r.statusCode, 403);
  assert.equal(r.nextCalled, false);
});

test('rejects a missing Origin on a cookie-authenticated write', () => {
  const r = runGuard({ trustedOrigin: 'http://192.168.1.10:19940' });
  assert.equal(r.statusCode, 403);
});

test('does not block reads or requests without a session cookie', () => {
  assert.equal(runGuard({ method: 'GET' }).nextCalled, true);
  assert.equal(runGuard({ cookie: null }).nextCalled, true);
});

test('leaves Bearer API-key requests and signed webhooks to their own authentication', () => {
  const bearer = runGuard({
    origin: 'https://attacker.example',
    trustedOrigin: 'http://192.168.1.10:19940',
  });
  // The helper does not set Authorization; this test is covered below directly.
  const middleware = createBrowserOriginGuard({ frontendOrigin: 'http://127.0.0.1:19940' });
  let bearerNext = false;
  middleware({
    method: 'POST', path: '/api/products',
    cookies: {},
    headers: { authorization: 'Bearer api-key', origin: 'https://attacker.example' },
  }, {}, () => { bearerNext = true; });
  assert.equal(bearerNext, true);

  let cookieBearerStatus = 200;
  middleware({
    method: 'POST', path: '/api/products',
    cookies: { nodedr_session: 'session-token' },
    headers: { authorization: 'Bearer api-key', origin: 'https://attacker.example' },
  }, {
    status(code) { cookieBearerStatus = code; return this; },
    json() {},
  }, () => {});
  assert.equal(cookieBearerStatus, 403);

  let webhookNext = false;
  middleware({
    method: 'POST', path: '/api/webhooks/provider',
    cookies: { nodedr_session: 'session-token' },
    headers: {},
  }, {}, () => { webhookNext = true; });
  assert.equal(webhookNext, true);
});
