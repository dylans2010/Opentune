import { getApps, initializeApp } from "firebase-admin/app";
import { getAuth } from "firebase-admin/auth";
import { getDatabase } from "firebase-admin/database";
import { getFirestore } from "firebase-admin/firestore";
import { getMessaging } from "firebase-admin/messaging";
import { getStorage } from "firebase-admin/storage";
import { CallableRequest, HttpsError } from "firebase-functions/v2/https";

export function ensureInitialized(): void {
  if (getApps().length === 0) {
    initializeApp();
  }
}

export function db() {
  ensureInitialized();
  return getFirestore();
}

export function rtdb() {
  ensureInitialized();
  return getDatabase();
}

export function authAdmin() {
  ensureInitialized();
  return getAuth();
}

export function storageAdmin() {
  ensureInitialized();
  return getStorage();
}

export function messagingAdmin() {
  ensureInitialized();
  return getMessaging();
}

export function requireAuth(request: CallableRequest<unknown>): string {
  if (!request.auth || !request.auth.uid) {
    throw new HttpsError("unauthenticated", "Authentication is required.");
  }
  return request.auth.uid;
}

export function requireNonAnonymousAuth(request: CallableRequest<unknown>): string {
  const uid = requireAuth(request);
  const provider = request.auth?.token?.firebase?.sign_in_provider;
  if (provider === "anonymous") {
    throw new HttpsError(
      "permission-denied",
      "A non-anonymous account is required for this action."
    );
  }
  return uid;
}

export function requireNonEmptyString(
  value: unknown,
  fieldName: string,
  maxLength = 256
): string {
  if (typeof value !== "string") {
    throw new HttpsError("invalid-argument", `${fieldName} must be a string.`);
  }
  const trimmed = value.trim();
  if (trimmed.length === 0 || trimmed.length > maxLength) {
    throw new HttpsError(
      "invalid-argument",
      `${fieldName} must be between 1 and ${maxLength} characters.`
    );
  }
  return trimmed;
}

export function canonicalPairId(uidA: string, uidB: string): string {
  return uidA < uidB ? `${uidA}_${uidB}` : `${uidB}_${uidA}`;
}
