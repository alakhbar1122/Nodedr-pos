const UNSAFE_METHODS = new Set(['POST', 'PUT', 'PATCH', 'DELETE']);
const COOKIE_NAME = 'nodedr_session';
const INTERNAL_ORIGIN_HEADER = 'x-mech-gadgets-gateway-origin';

function createBrowserOriginGuard({ frontendOrigin, cookieName = COOKIE_NAME } = {}) {
  return function browserOriginGuard(req, res, next) {
    if (!UNSAFE_METHODS.has(String(req.method).toUpperCase())) return next();

    // Signed webhooks have their own signature verification.
    if (req.path.startsWith('/api/webhooks/')) return next();

    // Only protect requests carrying the browser session cookie.
    if (!req.cookies || !req.cookies[cookieName]) return next();

    const origin = req.headers.origin;
    const trustedOrigin = req.headers[INTERNAL_ORIGIN_HEADER] || frontendOrigin;

    if (!origin || !trustedOrigin) {
      return res.status(403).json({ error: 'Request origin could not be verified' });
    }

    try {
      if (new URL(origin).origin !== new URL(trustedOrigin).origin) {
        return res.status(403).json({ error: 'Request origin is not allowed' });
      }
    } catch {
      return res.status(403).json({ error: 'Request origin is not allowed' });
    }

    return next();
  };
}

module.exports = { createBrowserOriginGuard };
