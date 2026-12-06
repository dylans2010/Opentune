// Firebase Admin initialisation for the trusted Vercel API.
//
// Credentials are read only from server-side environment variables:
//   FIREBASE_SERVICE_ACCOUNT  base64-encoded service account JSON (or raw JSON)
//   FIREBASE_PROJECT_ID       optional; defaults to the OpenTunes project

const admin = require("firebase-admin");

let app = null;

function serviceAccount() {
  const raw = String(process.env.FIREBASE_SERVICE_ACCOUNT || "").trim();
  if (raw.length === 0) {
    throw new Error("FIREBASE_SERVICE_ACCOUNT is not configured.");
  }
  const json = raw.startsWith("{") ? raw : Buffer.from(raw, "base64").toString("utf8");
  return JSON.parse(json);
}

function ensureAdmin() {
  if (app) return app;
  if (admin.apps.length > 0) {
    app = admin.app();
    return app;
  }
  app = admin.initializeApp({
    credential: admin.credential.cert(serviceAccount()),
    projectId: process.env.FIREBASE_PROJECT_ID || "opentune-social-app",
    databaseURL:
      process.env.FIREBASE_DATABASE_URL ||
      "https://opentune-social-app-default-rtdb.firebaseio.com",
  });
  return app;
}

function db() {
  ensureAdmin();
  return admin.firestore();
}

function rtdb() {
  ensureAdmin();
  return admin.database();
}

function auth() {
  ensureAdmin();
  return admin.auth();
}

function storage() {
  ensureAdmin();
  return admin.storage().bucket(process.env.FIREBASE_STORAGE_BUCKET || undefined);
}

function fieldValue() {
  ensureAdmin();
  return admin.firestore.FieldValue;
}

module.exports = { admin, auth, db, ensureAdmin, fieldValue, rtdb, storage };
