import { readFileSync } from "node:fs";
import { resolve, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, it, before, after, beforeEach } from "node:test";
import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import { ref, get, set, remove } from "firebase/database";

const __dirname = dirname(fileURLToPath(import.meta.url));
const PROJECT_ID = "opentune-opensocialkit-test";

let testEnv;

function authedRtdb(uid) {
  return testEnv.authenticatedContext(uid).database();
}

function unauthedRtdb() {
  return testEnv.unauthenticatedContext().database();
}

describe("Realtime Database Security Rules", () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      database: {
        rules: readFileSync(resolve(__dirname, "../database.rules.json"), "utf8"),
        host: "127.0.0.1",
        port: 9000,
      },
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  beforeEach(async () => {
    await testEnv.clearDatabase();
  });

  describe("presence/$uid", () => {
    it("allows owner write with valid schema and authenticated reads; denies invalid or cross-user writes", async () => {
      const alice = authedRtdb("alice");
      const bob = authedRtdb("bob");

      await assertSucceeds(
        set(ref(alice, "presence/alice"), {
          online: true,
          lastSeen: Date.now(),
          deviceId: "iphone-16-pro",
        })
      );

      await assertSucceeds(get(ref(bob, "presence/alice")));
      await assertFails(get(ref(unauthedRtdb(), "presence/alice")));

      // Cross-user write rejected
      await assertFails(
        set(ref(bob, "presence/alice"), {
          online: false,
          lastSeen: Date.now(),
          deviceId: "spoofed",
        })
      );

      // Missing required deviceId rejected
      await assertFails(
        set(ref(alice, "presence/alice"), {
          online: true,
          lastSeen: Date.now(),
        })
      );
    });
  });

  describe("listeningStatus/$uid", () => {
    it("enforces visibility modes (everyone, friendsOnly, selectedFriends, nobody)", async () => {
      const alice = authedRtdb("alice");
      const bob = authedRtdb("bob");
      const eve = authedRtdb("eve");

      await assertSucceeds(
        set(ref(alice, "listeningStatus/alice"), {
          visibility: "friendsOnly",
          updatedAt: Date.now(),
          isPlaying: true,
          title: "Midnight City",
          allowedReaders: { bob: true },
        })
      );

      await assertSucceeds(get(ref(alice, "listeningStatus/alice")));
      await assertSucceeds(get(ref(bob, "listeningStatus/alice")));
      await assertFails(get(ref(eve, "listeningStatus/alice")));

      // Switch to everyone
      await assertSucceeds(
        set(ref(alice, "listeningStatus/alice"), {
          visibility: "everyone",
          updatedAt: Date.now(),
          isPlaying: true,
          title: "Midnight City",
        })
      );
      await assertSucceeds(get(ref(eve, "listeningStatus/alice")));

      // Switch to nobody
      await assertSucceeds(
        set(ref(alice, "listeningStatus/alice"), {
          visibility: "nobody",
          updatedAt: Date.now(),
        })
      );
      await assertFails(get(ref(bob, "listeningStatus/alice")));
      await assertSucceeds(get(ref(alice, "listeningStatus/alice")));
    });
  });

  describe("sessions/$sessionID playback, monotonic revision, queue, votes, reactions", () => {
    beforeEach(async () => {
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.database();
        await set(ref(db, "sessions/s1"), {
          metadata: {
            hostID: "alice",
            visibility: "code",
            createdAt: Date.now(),
            allowCollaborativePlayback: false,
            allowParticipantQueue: true,
          },
          participants: {
            alice: { role: "host", joinedAt: 1, lastHeartbeat: 1 },
            bob: { role: "participant", joinedAt: 2, lastHeartbeat: 2 },
            carol: { role: "coHost", joinedAt: 3, lastHeartbeat: 3 },
          },
          playback: {
            revision: 5,
            isPlaying: true,
            positionSeconds: 42,
            updatedAt: Date.now(),
          },
        });
      });
    });

    it("enforces playback write permissions and monotonic revision", async () => {
      const alice = authedRtdb("alice");
      const bob = authedRtdb("bob");
      const carol = authedRtdb("carol");

      // Participant denied when allowCollaborativePlayback is false
      await assertFails(
        set(ref(bob, "sessions/s1/playback"), {
          revision: 6,
          isPlaying: false,
          updatedAt: Date.now(),
        })
      );

      // Host denied when revision goes backwards (4 < 5)
      await assertFails(
        set(ref(alice, "sessions/s1/playback"), {
          revision: 4,
          isPlaying: false,
          updatedAt: Date.now(),
        })
      );

      // Host & coHost succeed when revision >= current
      await assertSucceeds(
        set(ref(alice, "sessions/s1/playback"), {
          revision: 6,
          isPlaying: false,
          updatedAt: Date.now(),
        })
      );
      await assertSucceeds(
        set(ref(carol, "sessions/s1/playback"), {
          revision: 7,
          isPlaying: true,
          updatedAt: Date.now(),
        })
      );
    });

    it("enforces queue, vote range [-1, 1], and reaction senderID", async () => {
      const bob = authedRtdb("bob");
      const eve = authedRtdb("eve");

      // Participant can write queue because allowParticipantQueue is true
      await assertSucceeds(
        set(ref(bob, "sessions/s1/queue/entry1"), {
          trackID: "yt_abc",
          addedBy: "bob",
        })
      );
      await assertFails(
        set(ref(eve, "sessions/s1/queue/entry2"), {
          trackID: "yt_xyz",
          addedBy: "eve",
        })
      );

      // Votes must be -1 or 1 and owned by auth.uid
      await assertSucceeds(set(ref(bob, "sessions/s1/votes/entry1/bob"), 1));
      await assertSucceeds(set(ref(bob, "sessions/s1/votes/entry1/bob"), -1));
      await assertFails(set(ref(bob, "sessions/s1/votes/entry1/bob"), 2));
      await assertFails(set(ref(bob, "sessions/s1/votes/entry1/alice"), 1));

      // Reactions must match senderID === auth.uid
      await assertSucceeds(
        set(ref(bob, "sessions/s1/reactions/r1"), {
          senderID: "bob",
          emoji: "🔥",
          createdAt: Date.now(),
        })
      );
      await assertFails(
        set(ref(bob, "sessions/s1/reactions/r2"), {
          senderID: "alice",
          emoji: "🔥",
          createdAt: Date.now(),
        })
      );
    });

    it("allows coHost to remove a participant", async () => {
      const carol = authedRtdb("carol");
      await assertSucceeds(remove(ref(carol, "sessions/s1/participants/bob")));
    });
  });

  describe("activeRooms/$roomID and typingStatus/$conversationID/$uid", () => {
    it("scopes activeRooms to authenticated room members", async () => {
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.database();
        await set(ref(db, "activeRooms/r1/members/alice"), {
          online: true,
          lastSeen: Date.now(),
        });
      });

      const alice = authedRtdb("alice");
      const eve = authedRtdb("eve");

      await assertSucceeds(
        set(ref(alice, "activeRooms/r1/activity/alice"), {
          updatedAt: Date.now(),
          status: "listening",
        })
      );
      await assertFails(get(ref(eve, "activeRooms/r1/members/alice")));
      await assertFails(
        set(ref(eve, "activeRooms/r1/activity/eve"), {
          updatedAt: Date.now(),
        })
      );
    });

    it("isolates typingStatus via allowedReaders", async () => {
      await testEnv.withSecurityRulesDisabled(async (ctx) => {
        const db = ctx.database();
        await set(ref(db, "allowedReaders/conv_1"), {
          alice: true,
          bob: true,
        });
      });

      const alice = authedRtdb("alice");
      const bob = authedRtdb("bob");
      const eve = authedRtdb("eve");

      await assertSucceeds(
        set(ref(alice, "typingStatus/conv_1/alice"), {
          isTyping: true,
          updatedAt: Date.now(),
        })
      );
      await assertSucceeds(get(ref(bob, "typingStatus/conv_1/alice")));
      await assertFails(get(ref(eve, "typingStatus/conv_1/alice")));
      await assertFails(
        set(ref(bob, "typingStatus/conv_1/alice"), {
          isTyping: false,
          updatedAt: Date.now(),
        })
      );
    });
  });
});
