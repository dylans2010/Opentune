// Shared utilities: deterministic ids, timestamps and validation.

const crypto = require("node:crypto");

const UUID_V4 =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function isValidOpenTunesUserID(value) {
  return typeof value === "string" && value.startsWith("otu_") && UUID_V4.test(value.slice(4));
}

function isValidDeviceID(value) {
  return typeof value === "string" && value.startsWith("dev_") && UUID_V4.test(value.slice(4));
}

function isValidSessionID(value) {
  return typeof value === "string" && value.startsWith("ses_") && UUID_V4.test(value.slice(4));
}

function newOpenTunesUserID() {
  return `otu_${crypto.randomUUID()}`;
}

function newSessionID() {
  return `ses_${crypto.randomUUID()}`;
}

// Swift's `.iso8601` decoder rejects fractional seconds, so every timestamp the
// API emits is second-precision UTC.
function iso(value) {
  // Firestore returns Timestamp objects, which `new Date()` cannot parse.
  let date;
  if (value && typeof value.toDate === "function") {
    date = value.toDate();
  } else if (value instanceof Date) {
    date = value;
  } else {
    date = new Date(value == null ? Date.now() : value);
  }
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) {
    date = new Date();
  }
  return date.toISOString().replace(/\.\d{3}Z$/, "Z");
}

function epoch(value) {
  const date = value instanceof Date ? value : new Date(value || Date.now());
  return Math.floor(date.getTime() / 1000);
}

function decodeBase64Json(value, maxBytes = 1024 * 1024) {
  if (typeof value !== "string" || value.length === 0) {
    return { data: null, json: null };
  }
  const buffer = Buffer.from(value, "base64");
  if (buffer.length > maxBytes) {
    return { data: null, json: null };
  }
  try {
    return { data: buffer, json: JSON.parse(buffer.toString("utf8")) };
  } catch {
    return { data: buffer, json: null };
  }
}

function sha256(value) {
  return crypto.createHash("sha256").update(value).digest("hex");
}

function safeName(value, maxLength = 64) {
  if (typeof value !== "string") return "";
  return value.trim().slice(0, maxLength);
}

function normalizedEmail(value) {
  const email = safeName(value, 320).toLowerCase();
  return email.includes("@") ? email : "";
}

function clampInt(value, min, max, fallback) {
  const number = Number(value);
  if (!Number.isFinite(number)) return fallback;
  return Math.min(max, Math.max(min, Math.trunc(number)));
}

module.exports = {
  clampInt,
  decodeBase64Json,
  epoch,
  iso,
  isValidDeviceID,
  isValidOpenTunesUserID,
  isValidSessionID,
  newOpenTunesUserID,
  newSessionID,
  normalizedEmail,
  safeName,
  sha256,
};
