const test = require("node:test");
const assert = require("node:assert/strict");

const api = require("../api/[...route].js");
const { isValidDeviceID, isValidOpenTunesUserID, isValidSessionID } = require("../api/_lib/util");
const { normalizeAuth0Sub } = require("../api/_lib/auth0");

test("the Vercel function exports a Node request handler", () => {
  assert.equal(typeof api, "function");
  assert.equal(api.length, 2);
});

test("route segments come from the catch-all query", () => {
  const req = { query: { route: ["devices", "dev_abc", "revoke"] }, url: "/api/devices/dev_abc/revoke" };
  assert.deepEqual(api.routeSegments(req), ["devices", "dev_abc", "revoke"]);
});

test("route segments fall back to the URL and ignore the api prefix", () => {
  const req = { query: {}, url: "/api/sync/changes?limit=20" };
  assert.deepEqual(api.routeSegments(req), ["sync", "changes"]);
});

test("every synchronized category the app uses is accepted by the backend", () => {
  for (const category of [
    "settings",
    "playlist",
    "library",
    "listeningEvents",
    "intelligenceSnapshot",
    "musicMemory",
    "downloadRegistry",
    "lyricsPreferences",
    "openShareActivity",
    "playbackSession",
  ]) {
    assert.ok(api.ACCOUNT_RECORD_CATEGORIES.includes(category), category);
  }
});

test("identifiers accept the formats the Swift package generates", () => {
  assert.ok(isValidOpenTunesUserID("otu_6f1c2b7e-2f4c-4a6b-9c1d-3d9b0f0a1b2c"));
  assert.ok(isValidDeviceID("dev_6f1c2b7e-2f4c-4a6b-9c1d-3d9b0f0a1b2c"));
  assert.ok(isValidSessionID("ses_6f1c2b7e-2f4c-4a6b-9c1d-3d9b0f0a1b2c"));
  assert.equal(isValidOpenTunesUserID("someone@example.com"), false);
  assert.equal(isValidDeviceID(""), false);
});

test("the Firebase UID stays the normalized Auth0 subject", () => {
  assert.equal(normalizeAuth0Sub("auth0|abc123"), "auth0_abc123");
  assert.equal(normalizeAuth0Sub("google-oauth2|42"), "google-oauth2_42");
  assert.throws(() => normalizeAuth0Sub("  "));
});
