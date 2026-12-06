import { readFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, it, before, after, beforeEach } from "node:test";
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  collection,
  addDoc,
  Timestamp,
} from "firebase/firestore";

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = "opentune-opensocialkit-test";

let testEnv;

function authedDb(uid, signInProvider = "apple.com") {
  return testEnv
    .authenticatedContext(uid, {
      firebase: { sign_in_provider: signInProvider },
    })
    .firestore();
}

function anonymousDb(uid) {
  return testEnv
    .authenticatedContext(uid, {
      firebase: { sign_in_provider: "anonymous" },
    })
    .firestore();
}

function unauthedDb() {
  return testEnv.unauthenticatedContext().firestore();
}

describe("Firestore Security Rules", () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: {
        rules: readFileSync(resolve(__dirname, "../firestore.rules"), "utf8"),
        host: "127.0.0.1",
        port: 8080,
      },
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
  });

  describe("User profiles & cross-user isolation", () => {
    it("denies unauthenticated reads and writes", async () => {
      const now = Timestamp.now();
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, "users/alice"), {
          id: "alice",
          displayName: "Alice",
          profileVisibility: "everyone",
          listeningVisibility: "everyone",
          messagingPreference: "everyone",
          friendshipPreference: "everyone",
          accountStatus: "active",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        });
      });

      await assertFails(getDoc(doc(unauthedDb(), "users/alice")));
      await assertFails(
        setDoc(doc(unauthedDb(), "users/alice"), {
          id: "alice",
          displayName: "Hacked",
          profileVisibility: "everyone",
          listeningVisibility: "everyone",
          messagingPreference: "everyone",
          friendshipPreference: "everyone",
          accountStatus: "active",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );
    });

    it("allows a user to manage their own profile but denies cross-user writes", async () => {
      const alice = authedDb("alice");
      const bob = authedDb("bob");
      const now = Timestamp.now();

      await assertSucceeds(
        setDoc(doc(alice, "users/alice"), {
          id: "alice",
          displayName: "Alice",
          bio: "Listening to jazz",
          profileVisibility: "everyone",
          listeningVisibility: "friendsOnly",
          messagingPreference: "friendsOnly",
          friendshipPreference: "everyone",
          accountStatus: "active",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );
      await assertSucceeds(getDoc(doc(alice, "users/alice")));
      await assertFails(
        updateDoc(doc(bob, "users/alice"), { displayName: "Hijacked" })
      );
      await assertFails(deleteDoc(doc(bob, "users/alice")));
    });

    it("isolates private notifications and blocks per user", async () => {
      const now = Timestamp.now();
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, "notifications/alice/items/n1"), {
          type: "message",
          isRead: false,
          createdAt: now,
        });
        await setDoc(doc(db, "blocks/alice/users/eve"), {
          blockedUserID: "eve",
          createdAt: now,
        });
      });

      const alice = authedDb("alice");
      const bob = authedDb("bob");

      await assertSucceeds(getDoc(doc(alice, "notifications/alice/items/n1")));
      await assertFails(getDoc(doc(bob, "notifications/alice/items/n1")));
      await assertSucceeds(getDoc(doc(alice, "blocks/alice/users/eve")));
      await assertFails(getDoc(doc(bob, "blocks/alice/users/eve")));
    });
  });

  describe("Anonymous user restrictions", () => {
    it("denies anonymous users from creating playlists, rooms, or friend requests", async () => {
      const anon = anonymousDb("anon_1");
      const now = Timestamp.now();

      await assertFails(
        setDoc(doc(anon, "playlists/pl_anon"), {
          ownerID: "anon_1",
          title: "Anon Playlist",
          visibility: "private",
          isCollaborative: false,
          revision: 0,
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );

      await assertFails(
        setDoc(doc(anon, "rooms/room_anon"), {
          ownerID: "anon_1",
          name: "Anon Room",
          visibility: "public",
          moderationEnabled: true,
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );

      await assertFails(
        setDoc(doc(anon, "friendRequests/fr_anon"), {
          fromUserID: "anon_1",
          toUserID: "alice",
          status: "pending",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );
    });
  });

  describe("Blocking enforcement", () => {
    it("prevents blocked users from sending friend requests to the blocker", async () => {
      const now = Timestamp.now();
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, "blocks/alice/users/eve"), {
          blockedUserID: "eve",
          createdAt: now,
        });
      });

      const eve = authedDb("eve");
      await assertFails(
        setDoc(doc(eve, "friendRequests/eve_to_alice"), {
          fromUserID: "eve",
          toUserID: "alice",
          status: "pending",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        })
      );
    });
  });

  describe("RBAC playlist collaboration", () => {
    beforeEach(async () => {
      const now = Timestamp.now();
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, "playlists/pl_1"), {
          ownerID: "alice",
          title: "Road Trip",
          visibility: "private",
          isCollaborative: true,
          revision: 0,
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        });
        await setDoc(doc(db, "playlists/pl_1/collaborators/alice"), {
          userID: "alice",
          role: "owner",
          addedBy: "alice",
          addedAt: now,
        });
        await setDoc(doc(db, "playlists/pl_1/collaborators/bob"), {
          userID: "bob",
          role: "editor",
          addedBy: "alice",
          addedAt: now,
        });
        await setDoc(doc(db, "playlists/pl_1/collaborators/carol"), {
          userID: "carol",
          role: "viewer",
          addedBy: "alice",
          addedAt: now,
        });
      });
    });

    it("allows owner and editor to add tracks, denies viewer and outsiders", async () => {
      const alice = authedDb("alice");
      const bob = authedDb("bob");
      const carol = authedDb("carol");
      const dave = authedDb("dave");
      const now = Timestamp.now();

      await assertSucceeds(
        setDoc(doc(alice, "playlists/pl_1/tracks/t1"), {
          trackID: "yt_1",
          title: "Midnight City",
          position: 0,
          addedBy: "alice",
          addedAt: now,
        })
      );
      await assertSucceeds(
        setDoc(doc(bob, "playlists/pl_1/tracks/t2"), {
          trackID: "yt_2",
          title: "Resonance",
          position: 1,
          addedBy: "bob",
          addedAt: now,
        })
      );
      await assertFails(
        setDoc(doc(carol, "playlists/pl_1/tracks/t3"), {
          trackID: "yt_3",
          title: "Nightcall",
          position: 2,
          addedBy: "carol",
          addedAt: now,
        })
      );
      await assertFails(getDoc(doc(dave, "playlists/pl_1")));
      await assertFails(
        setDoc(doc(dave, "playlists/pl_1/tracks/t4"), {
          trackID: "yt_4",
          title: "Turbo Killer",
          position: 3,
          addedBy: "dave",
          addedAt: now,
        })
      );
    });
  });

  describe("Conversation isolation", () => {
    beforeEach(async () => {
      const now = Timestamp.now();
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.firestore();
        await setDoc(doc(db, "conversations/conv_1"), {
          type: "direct",
          memberIDs: ["alice", "bob"],
          adminIDs: [],
          createdBy: "alice",
          createdAt: now,
          updatedAt: now,
          schemaVersion: 1,
        });
        await setDoc(doc(db, "conversations/conv_1/messages/m1"), {
          senderID: "alice",
          type: "text",
          text: "Check out this track!",
          createdAt: now,
        });
      });
    });

    it("allows members to read and send messages, denies non-members", async () => {
      const alice = authedDb("alice");
      const bob = authedDb("bob");
      const eve = authedDb("eve");
      const now = Timestamp.now();

      await assertSucceeds(getDoc(doc(alice, "conversations/conv_1")));
      await assertSucceeds(
        getDoc(doc(bob, "conversations/conv_1/messages/m1"))
      );
      await assertSucceeds(
        addDoc(collection(bob, "conversations/conv_1/messages"), {
          senderID: "bob",
          type: "text",
          text: "Love it!",
          createdAt: now,
        })
      );

      await assertFails(getDoc(doc(eve, "conversations/conv_1")));
      await assertFails(getDoc(doc(eve, "conversations/conv_1/messages/m1")));
      await assertFails(
        addDoc(collection(eve, "conversations/conv_1/messages"), {
          senderID: "eve",
          type: "text",
          text: "Intruder",
          createdAt: now,
        })
      );
    });
  });
});
