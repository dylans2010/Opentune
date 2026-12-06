// Shared HTTP helpers for the OpenTunes account API.
//
// Every handler returns JSON, never a stack trace. Error messages are safe to
// display; internal errors are logged with the request id only.

class ApiError extends Error {
  constructor(status, code, message) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const MAX_BODY_BYTES = 1024 * 1024;

function send(res, status, body) {
  res.statusCode = status;
  res.setHeader("Content-Type", "application/json; charset=utf-8");
  res.setHeader("Cache-Control", "no-store");
  res.end(JSON.stringify(body));
}

function fail(res, status, code, message) {
  send(res, status, { error: { code, message } });
}

function requireMethod(req, ...allowed) {
  const method = (req.method || "GET").toUpperCase();
  if (!allowed.includes(method)) {
    throw new ApiError(405, "method-not-allowed", "That method is not supported here.");
  }
}

function bearerToken(req) {
  const header = String(req.headers.authorization || "");
  const match = /^Bearer\s+(.+)$/i.exec(header.trim());
  return match ? match[1].trim() : "";
}

function deviceHeader(req) {
  const raw = String(req.headers["x-opentunes-device"] || req.headers["x-opentunes-device"] || "");
  return raw.trim();
}

function idempotencyKey(req) {
  return String(req.headers["idempotency-key"] || "").trim().slice(0, 200);
}

async function readJson(req) {
  if (req.body && typeof req.body === "object" && !Buffer.isBuffer(req.body)) {
    return req.body;
  }
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY_BYTES) {
      throw new ApiError(413, "payload-too-large", "The request body is too large.");
    }
    chunks.push(chunk);
  }
  if (chunks.length === 0) return {};
  const raw = Buffer.concat(chunks).toString("utf8");
  if (!raw) return {};
  try {
    return JSON.parse(raw);
  } catch {
    throw new ApiError(400, "invalid-json", "The request body is not valid JSON.");
  }
}

// Per-instance sliding window. It complements, but never replaces, Firebase
// App Check and the rules; a global limiter is tracked in Firestore for the
// account creation path where duplicates matter most.
const buckets = new Map();

function rateLimit(key, limit, windowMs) {
  const now = Date.now();
  const bucket = buckets.get(key);
  if (!bucket || now - bucket.start >= windowMs) {
    buckets.set(key, { start: now, count: 1 });
    return;
  }
  bucket.count += 1;
  if (bucket.count > limit) {
    throw new ApiError(429, "rate-limited", "Too many requests. Try again shortly.");
  }
}

function handle(handler) {
  return async function wrapped(req, res) {
    const requestId = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
    try {
      await handler(req, res, requestId);
    } catch (error) {
      if (error instanceof ApiError) {
        fail(res, error.status, error.code, error.message);
        return;
      }
      console.error(`[opentune-api] ${requestId} unhandled`, error && error.message);
      fail(res, 500, "internal", "The server could not complete that request.");
    }
  };
}

module.exports = {
  ApiError,
  bearerToken,
  deviceHeader,
  fail,
  handle,
  idempotencyKey,
  rateLimit,
  readJson,
  requireMethod,
  send,
};
