import { readFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, it, before, after, beforeEach } from "node:test";
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import { ref, uploadBytes, getBytes } from "firebase/storage";

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = "opentune-opensocialkit-test";

let testEnv;

function authedStorage(uid, signInProvider = "apple.com") {
  return testEnv
    .authenticatedContext(uid, {
      firebase: { sign_in_provider: signInProvider },
    })
    .storage();
}

function anonymousStorage(uid) {
  return testEnv
    .authenticatedContext(uid, {
      firebase: { sign_in_provider: "anonymous" },
    })
    .storage();
}

function unauthedStorage() {
  return testEnv.unauthenticatedContext().storage();
}

const smallPng = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
const fakeAudio = new Uint8Array([0x49, 0x44, 0x33, 0x03, 0x00, 0x00]);

describe("Cloud Storage Security Rules", () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      storage: {
        rules: readFileSync(resolve(__dirname, "../storage.rules"), "utf8"),
        host: "127.0.0.1",
        port: 9199,
      },
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  beforeEach(async () => {
    await testEnv.clearStorage();
  });

  it("allows owner avatar image upload <= 5 MB and blocks cross-user or unauthenticated access", async () => {
    const alice = authedStorage("alice");
    const bob = authedStorage("bob");

    await assertSucceeds(
      uploadBytes(ref(alice, "avatars/alice/profile.png"), smallPng, {
        contentType: "image/png",
      })
    );

    await assertSucceeds(getBytes(ref(bob, "avatars/alice/profile.png")));
    await assertFails(getBytes(ref(unauthedStorage(), "avatars/alice/profile.png")));

    // Cross-user overwrite denied
    await assertFails(
      uploadBytes(ref(bob, "avatars/alice/profile.png"), smallPng, {
        contentType: "image/png",
      })
    );

    // Oversized (> 5 MB) denied
    const oversized = new Uint8Array(5 * 1024 * 1024 + 1);
    await assertFails(
      uploadBytes(ref(alice, "avatars/alice/huge.png"), oversized, {
        contentType: "image/png",
      })
    );
  });

  it("allows non-anonymous image uploads for playlist/room artwork and conversation attachments, denies anonymous", async () => {
    const alice = authedStorage("alice");
    const anon = anonymousStorage("anon_1");

    await assertSucceeds(
      uploadBytes(ref(alice, "playlistArtwork/pl_1/cover.jpg"), smallPng, {
        contentType: "image/jpeg",
      })
    );
    await assertSucceeds(
      uploadBytes(ref(alice, "roomArtwork/room_1/banner.webp"), smallPng, {
        contentType: "image/webp",
      })
    );
    await assertSucceeds(
      uploadBytes(
        ref(alice, "conversationAttachments/conv_1/msg_1/photo.png"),
        smallPng,
        { contentType: "image/png" }
      )
    );

    await assertFails(
      uploadBytes(ref(anon, "playlistArtwork/pl_1/cover.jpg"), smallPng, {
        contentType: "image/jpeg",
      })
    );
    await assertFails(
      uploadBytes(ref(anon, "roomArtwork/room_1/banner.webp"), smallPng, {
        contentType: "image/webp",
      })
    );
    await assertFails(
      uploadBytes(
        ref(anon, "conversationAttachments/conv_1/msg_1/photo.png"),
        smallPng,
        { contentType: "image/png" }
      )
    );
  });

  it("explicitly rejects all audio/* MIME types on every allowed path", async () => {
    const alice = authedStorage("alice");

    await assertFails(
      uploadBytes(ref(alice, "avatars/alice/track.mp3"), fakeAudio, {
        contentType: "audio/mpeg",
      })
    );
    await assertFails(
      uploadBytes(ref(alice, "playlistArtwork/pl_1/track.m4a"), fakeAudio, {
        contentType: "audio/mp4",
      })
    );
    await assertFails(
      uploadBytes(ref(alice, "roomArtwork/room_1/track.flac"), fakeAudio, {
        contentType: "audio/flac",
      })
    );
    await assertFails(
      uploadBytes(
        ref(alice, "conversationAttachments/conv_1/msg_1/clip.wav"),
        fakeAudio,
        { contentType: "audio/wav" }
      )
    );
  });

  it("denies reads and writes to arbitrary paths by default", async () => {
    const alice = authedStorage("alice");

    await assertFails(
      uploadBytes(ref(alice, "misc/anything.png"), smallPng, {
        contentType: "image/png",
      })
    );
    await assertFails(
      uploadBytes(ref(alice, "tracks/song.mp3"), fakeAudio, {
        contentType: "audio/mpeg",
      })
    );
  });
});
