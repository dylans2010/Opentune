import Foundation
import Testing
@testable import OpenSocialKit

#if canImport(CoreGraphics)
import CoreGraphics
#endif

@Suite("OpenSocialKit Domain Logic & Ecosystem Tests")
struct SocialDomainTests {

    // MARK: - 1. PermissionEvaluator RBAC

    @Test("PermissionEvaluator enforces 5-tier Collaborative Playlist RBAC and hierarchy")
    func collaborativePlaylistRBAC() {
        // Viewer: read-only
        #expect(PermissionEvaluator.canPerform(.viewPlaylist, as: CollaborativePlaylistRole.viewer))
        #expect(PermissionEvaluator.canPerform(.viewRevisions, as: CollaborativePlaylistRole.viewer))
        #expect(!PermissionEvaluator.canPerform(.addTrack, as: CollaborativePlaylistRole.viewer))
        #expect(!PermissionEvaluator.canPerform(.removeOwnTrack, as: CollaborativePlaylistRole.viewer))
        #expect(!PermissionEvaluator.canPerform(.reorderTracks, as: CollaborativePlaylistRole.viewer))

        // Contributor: add/remove own track, cannot reorder or remove others' tracks
        #expect(PermissionEvaluator.canPerform(.addTrack, as: CollaborativePlaylistRole.contributor))
        #expect(PermissionEvaluator.canPerform(.removeOwnTrack, as: CollaborativePlaylistRole.contributor))
        #expect(!PermissionEvaluator.canPerform(.removeAnyTrack, as: CollaborativePlaylistRole.contributor))
        #expect(!PermissionEvaluator.canPerform(.reorderTracks, as: CollaborativePlaylistRole.contributor))
        #expect(!PermissionEvaluator.canPerform(.editMetadata, as: CollaborativePlaylistRole.contributor))

        // Editor: remove any track, reorder, edit metadata; cannot invite or revert revisions
        #expect(PermissionEvaluator.canPerform(.removeAnyTrack, as: CollaborativePlaylistRole.editor))
        #expect(PermissionEvaluator.canPerform(.reorderTracks, as: CollaborativePlaylistRole.editor))
        #expect(PermissionEvaluator.canPerform(.editMetadata, as: CollaborativePlaylistRole.editor))
        #expect(!PermissionEvaluator.canPerform(.inviteCollaborator, as: CollaborativePlaylistRole.editor))
        #expect(!PermissionEvaluator.canPerform(.revertRevision, as: CollaborativePlaylistRole.editor))

        // Administrator: invite, revert revisions, remove/change roles strictly below admin
        #expect(PermissionEvaluator.canPerform(.inviteCollaborator, as: CollaborativePlaylistRole.administrator))
        #expect(PermissionEvaluator.canPerform(.revertRevision, as: CollaborativePlaylistRole.administrator))
        #expect(PermissionEvaluator.canPerform(.removeCollaborator, as: CollaborativePlaylistRole.administrator, targetRole: .editor))
        #expect(!PermissionEvaluator.canPerform(.removeCollaborator, as: CollaborativePlaylistRole.administrator, targetRole: .administrator))
        #expect(!PermissionEvaluator.canPerform(.removeCollaborator, as: CollaborativePlaylistRole.administrator, targetRole: .owner))
        #expect(PermissionEvaluator.canPerform(.changeCollaboratorRole, as: CollaborativePlaylistRole.administrator, targetRole: .contributor))
        #expect(!PermissionEvaluator.canPerform(.changeCollaboratorRole, as: CollaborativePlaylistRole.administrator, targetRole: .owner))
        #expect(!PermissionEvaluator.canPerform(.deletePlaylist, as: CollaborativePlaylistRole.administrator))
        #expect(!PermissionEvaluator.canPerform(.transferOwnership, as: CollaborativePlaylistRole.administrator))

        // Owner: full authority including delete and transfer ownership
        #expect(PermissionEvaluator.canPerform(.deletePlaylist, as: CollaborativePlaylistRole.owner))
        #expect(PermissionEvaluator.canPerform(.transferOwnership, as: CollaborativePlaylistRole.owner))
        #expect(PermissionEvaluator.canPerform(.removeCollaborator, as: CollaborativePlaylistRole.owner, targetRole: .administrator))

        // Model-based overload
        let playlist = CollaborativePlaylist(
            id: "pl-1",
            title: "Road Trip",
            ownerUserId: "owner1",
            collaborators: [
                CollaboratorRecord(userId: "ed1", role: .editor, addedByUserId: "owner1"),
                CollaboratorRecord(userId: "vw1", role: .viewer, addedByUserId: "owner1"),
            ]
        )
        #expect(PermissionEvaluator.canPerform(.deletePlaylist, userId: "owner1", in: playlist))
        #expect(PermissionEvaluator.canPerform(.reorderTracks, userId: "ed1", in: playlist))
        #expect(!PermissionEvaluator.canPerform(.addTrack, userId: "vw1", in: playlist))
        #expect(!PermissionEvaluator.canPerform(.viewPlaylist, userId: "stranger", in: playlist))
    }

    @Test("PermissionEvaluator enforces Music Room RBAC and moderation hierarchy")
    func musicRoomRBAC() {
        // Member
        #expect(PermissionEvaluator.canPerform(.viewRoom, as: MusicRoomPermissionRole.member))
        #expect(PermissionEvaluator.canPerform(.sendMessage, as: MusicRoomPermissionRole.member))
        #expect(PermissionEvaluator.canPerform(.deleteOwnMessage, as: MusicRoomPermissionRole.member))
        #expect(!PermissionEvaluator.canPerform(.deleteAnyMessage, as: MusicRoomPermissionRole.member))
        #expect(!PermissionEvaluator.canPerform(.pinItem, as: MusicRoomPermissionRole.member))
        #expect(!PermissionEvaluator.canPerform(.kickMember, as: MusicRoomPermissionRole.member, targetRole: .member))

        // Moderator
        #expect(PermissionEvaluator.canPerform(.deleteAnyMessage, as: MusicRoomPermissionRole.moderator))
        #expect(PermissionEvaluator.canPerform(.pinItem, as: MusicRoomPermissionRole.moderator))
        #expect(PermissionEvaluator.canPerform(.unpinItem, as: MusicRoomPermissionRole.moderator))
        #expect(PermissionEvaluator.canPerform(.muteMember, as: MusicRoomPermissionRole.moderator))
        #expect(PermissionEvaluator.canPerform(.kickMember, as: MusicRoomPermissionRole.moderator, targetRole: .member))
        #expect(!PermissionEvaluator.canPerform(.kickMember, as: MusicRoomPermissionRole.moderator, targetRole: .moderator))
        #expect(!PermissionEvaluator.canPerform(.kickMember, as: MusicRoomPermissionRole.moderator, targetRole: .owner))
        #expect(!PermissionEvaluator.canPerform(.editRoomSettings, as: MusicRoomPermissionRole.moderator))

        // Administrator
        #expect(PermissionEvaluator.canPerform(.linkPlaylist, as: MusicRoomPermissionRole.administrator))
        #expect(PermissionEvaluator.canPerform(.startListeningSession, as: MusicRoomPermissionRole.administrator))
        #expect(PermissionEvaluator.canPerform(.inviteMember, as: MusicRoomPermissionRole.administrator))
        #expect(PermissionEvaluator.canPerform(.manageModerators, as: MusicRoomPermissionRole.administrator))
        #expect(PermissionEvaluator.canPerform(.editRoomSettings, as: MusicRoomPermissionRole.administrator))
        #expect(PermissionEvaluator.canPerform(.kickMember, as: MusicRoomPermissionRole.administrator, targetRole: .moderator))
        #expect(!PermissionEvaluator.canPerform(.manageAdministrators, as: MusicRoomPermissionRole.administrator))
        #expect(!PermissionEvaluator.canPerform(.deleteRoom, as: MusicRoomPermissionRole.administrator))

        // Owner
        #expect(PermissionEvaluator.canPerform(.manageAdministrators, as: MusicRoomPermissionRole.owner))
        #expect(PermissionEvaluator.canPerform(.deleteRoom, as: MusicRoomPermissionRole.owner))
        #expect(PermissionEvaluator.canPerform(.transferOwnership, as: MusicRoomPermissionRole.owner))

        // Model-based overload
        let room = MusicRoom(
            id: "room-1",
            name: "Late Night Synth",
            ownerUserId: "u-owner",
            members: [
                MusicRoomMember(userId: "u-mod", role: .moderator),
                MusicRoomMember(userId: "u-mem", role: .member),
            ]
        )
        #expect(PermissionEvaluator.canPerform(.kickMember, userId: "u-mod", in: room, targetUserId: "u-mem"))
        #expect(!PermissionEvaluator.canPerform(.kickMember, userId: "u-mod", in: room, targetUserId: "u-owner"))
        #expect(!PermissionEvaluator.canPerform(.viewRoom, userId: "u-outsider", in: room))
    }

    @Test("PermissionEvaluator enforces Shared Playlist RBAC across playback modes")
    func sharedPlaylistRBAC() {
        // Host-controlled mode restricts queue & playback to coHost+
        #expect(!PermissionEvaluator.canPerform(.addToQueue, as: SharedPlaylistRole.participant, playbackMode: .hostControlled))
        #expect(!PermissionEvaluator.canPerform(.controlPlayback, as: SharedPlaylistRole.participant, playbackMode: .hostControlled))
        #expect(PermissionEvaluator.canPerform(.addToQueue, as: SharedPlaylistRole.coHost, playbackMode: .hostControlled))
        #expect(PermissionEvaluator.canPerform(.controlPlayback, as: SharedPlaylistRole.coHost, playbackMode: .hostControlled))

        // Collaborative mode permits participants to add & control playback
        #expect(PermissionEvaluator.canPerform(.addToQueue, as: SharedPlaylistRole.participant, playbackMode: .collaborative))
        #expect(PermissionEvaluator.canPerform(.controlPlayback, as: SharedPlaylistRole.participant, playbackMode: .collaborative))
        #expect(!PermissionEvaluator.canPerform(.removeAnyQueueItem, as: SharedPlaylistRole.participant, playbackMode: .collaborative))
        #expect(!PermissionEvaluator.canPerform(.voteQueue, as: SharedPlaylistRole.listener, playbackMode: .collaborative))

        // Democratic mode lets even listeners vote on queue, but restricts direct playback control to coHost+
        #expect(PermissionEvaluator.canPerform(.voteQueue, as: SharedPlaylistRole.listener, playbackMode: .democratic))
        #expect(PermissionEvaluator.canPerform(.addToQueue, as: SharedPlaylistRole.participant, playbackMode: .democratic))
        #expect(!PermissionEvaluator.canPerform(.controlPlayback, as: SharedPlaylistRole.participant, playbackMode: .democratic))
        #expect(PermissionEvaluator.canPerform(.controlPlayback, as: SharedPlaylistRole.coHost, playbackMode: .democratic))

        // Host-only & hierarchy checks
        #expect(PermissionEvaluator.canPerform(.removeParticipant, as: SharedPlaylistRole.coHost, targetRole: .participant))
        #expect(!PermissionEvaluator.canPerform(.removeParticipant, as: SharedPlaylistRole.coHost, targetRole: .coHost))
        #expect(!PermissionEvaluator.canPerform(.endSession, as: SharedPlaylistRole.coHost))
        #expect(PermissionEvaluator.canPerform(.endSession, as: SharedPlaylistRole.host))
        #expect(PermissionEvaluator.canPerform(.promoteCoHost, as: SharedPlaylistRole.host))
        #expect(PermissionEvaluator.canPerform(.transferHost, as: SharedPlaylistRole.host))

        // Model-based overload
        let session = SharedPlaylistSession(
            id: "sess-1",
            title: "Friday Listening",
            hostUserId: "host-1",
            joinCode: "FRI123",
            playbackMode: .hostControlled,
            participants: [
                SessionParticipant(userId: "co-1", displayName: "CoHost", role: .coHost),
                SessionParticipant(userId: "part-1", displayName: "Contrib", role: .contributor),
            ]
        )
        #expect(PermissionEvaluator.canPerform(.controlPlayback, userId: "host-1", in: session))
        #expect(PermissionEvaluator.canPerform(.controlPlayback, userId: "co-1", in: session))
        #expect(!PermissionEvaluator.canPerform(.controlPlayback, userId: "part-1", in: session))
        #expect(!PermissionEvaluator.canPerform(.listen, userId: "outsider", in: session))
    }

    // MARK: - 2. PlaybackSyncMath

    @Test("PlaybackSyncMath projects position accurately for playing, paused, and scheduled starts")
    func playbackSyncProjection() {
        let track = SocialTrackRef(id: "trk1", title: "Pulse", artist: "Synth", durationSeconds: 200.0)
        let playingState = AuthoritativePlaybackState(
            currentEntryId: "e1",
            currentTrack: track,
            isPlaying: true,
            positionSeconds: 30.0,
            playbackRate: 1.25,
            serverTimestampMs: 1_000_000,
            sequenceNumber: 5,
            updatedByUserId: "host1"
        )

        // 4 seconds elapsed at 1.25x = +5.0s -> 35.0s
        let projected = PlaybackSyncMath.projectedPositionSeconds(
            for: playingState,
            estimatedServerTimeMs: 1_004_000
        )
        #expect(abs(projected - 35.0) < 0.0001)

        // Clamps to track duration
        let clamped = PlaybackSyncMath.projectedPositionSeconds(
            for: playingState,
            estimatedServerTimeMs: 2_000_000
        )
        #expect(abs(clamped - 200.0) < 0.0001)

        // Paused state stays anchored at positionSeconds
        var pausedState = playingState
        pausedState.isPlaying = false
        let pausedPos = PlaybackSyncMath.projectedPositionSeconds(
            for: pausedState,
            estimatedServerTimeMs: 1_050_000
        )
        #expect(abs(pausedPos - 30.0) < 0.0001)

        // Scheduled future start holds at base position before start, then advances after start
        let scheduledStart: Int64 = 1_010_000
        let beforeStart = PlaybackSyncMath.projectedPositionSeconds(
            for: playingState,
            estimatedServerTimeMs: 1_005_000,
            scheduledStartServerMs: scheduledStart
        )
        #expect(abs(beforeStart - 30.0) < 0.0001)

        let afterStart = PlaybackSyncMath.projectedPositionSeconds(
            for: playingState,
            estimatedServerTimeMs: 1_014_000,
            scheduledStartServerMs: scheduledStart
        )
        #expect(abs(afterStart - 35.0) < 0.0001)
    }

    @Test("PlaybackSyncMath classifies drift thresholds into none, rateNudge, and seek")
    func playbackSyncDriftThresholds() {
        // |drift| < 0.15s -> .none
        let withinDeadband = PlaybackSyncMath.correctionAction(
            expectedPositionSeconds: 40.10,
            actualPositionSeconds: 40.00
        )
        #expect(withinDeadband == .none)

        // 0.15s <= drift < 0.80s (behind) -> .rateNudge > 1.0
        let behindNudge = PlaybackSyncMath.correctionAction(
            expectedPositionSeconds: 40.40,
            actualPositionSeconds: 40.00,
            basePlaybackRate: 1.0
        )
        if case .rateNudge(let rate) = behindNudge {
            #expect(rate > 1.0)
            #expect(rate <= Float(1.0 + PlaybackSyncMath.maxRateNudgeDelta + 0.001))
        } else {
            Issue.record("Expected .rateNudge for +0.40s drift, got \(behindNudge)")
        }

        // -0.80s < drift <= -0.15s (ahead) -> .rateNudge < 1.0
        let aheadNudge = PlaybackSyncMath.correctionAction(
            expectedPositionSeconds: 39.65,
            actualPositionSeconds: 40.00,
            basePlaybackRate: 1.0
        )
        if case .rateNudge(let rate) = aheadNudge {
            #expect(rate < 1.0)
            #expect(rate >= Float(1.0 - PlaybackSyncMath.maxRateNudgeDelta - 0.001))
        } else {
            Issue.record("Expected .rateNudge for -0.35s drift, got \(aheadNudge)")
        }

        // |drift| >= 0.80s -> .seek(expected)
        let hardSeek = PlaybackSyncMath.correctionAction(
            expectedPositionSeconds: 41.20,
            actualPositionSeconds: 40.00
        )
        #expect(hardSeek == .seek(41.20))
    }

    @Test("PlaybackSyncMath validates monotonic revisions and rejects stale/out-of-order updates")
    func playbackSyncRevisionValidation() {
        let base = AuthoritativePlaybackState(
            isPlaying: true,
            positionSeconds: 10,
            serverTimestampMs: 1_000_000,
            sequenceNumber: 10
        )

        // Initial state accepted
        #expect(PlaybackSyncMath.validateRevision(incoming: base, current: nil) == .accept)

        // Higher sequence accepted
        var newer = base
        newer.sequenceNumber = 11
        newer.serverTimestampMs = 1_000_500
        #expect(PlaybackSyncMath.validateRevision(incoming: newer, current: base) == .accept)

        // Lower sequence rejected out-of-order
        var outOfOrder = base
        outOfOrder.sequenceNumber = 9
        outOfOrder.serverTimestampMs = 1_001_000
        #expect(
            PlaybackSyncMath.validateRevision(incoming: outOfOrder, current: base)
                == .rejectedOutOfOrder(incomingSequence: 9, currentSequence: 10)
        )

        // Duplicate sequence with same or older timestamp rejected
        var duplicate = base
        duplicate.serverTimestampMs = 1_000_000
        #expect(
            PlaybackSyncMath.validateRevision(incoming: duplicate, current: base)
                == .rejectedDuplicateOrStale(sequence: 10, incomingTimestampMs: 1_000_000, currentTimestampMs: 1_000_000)
        )

        var stale = base
        stale.serverTimestampMs = 999_000
        #expect(!PlaybackSyncMath.validateRevision(incoming: stale, current: base).isAccepted)

        // Same sequence with strictly newer timestamp accepted (tie-break)
        var refreshed = base
        refreshed.serverTimestampMs = 1_000_250
        #expect(PlaybackSyncMath.validateRevision(incoming: refreshed, current: base) == .accept)
    }

    // MARK: - 3. CollaborativePlaylistMerger

    @Test("CollaborativePlaylistMerger converges concurrent adds, removes, and reorders deterministically")
    func collaborativePlaylistMergerConvergence() throws {
        let keys = try FractionalOrderIndex.generateKeys(count: 3, between: nil, and: nil)
        let t1 = SocialTrackRef(id: "t1", title: "One", artist: "Artist A")
        let t2 = SocialTrackRef(id: "t2", title: "Two", artist: "Artist B")
        let t3 = SocialTrackRef(id: "t3", title: "Three", artist: "Artist C")
        let t4 = SocialTrackRef(id: "t4", title: "Four", artist: "Artist D")

        let remote: [CollaborativeTrackEntry] = [
            CollaborativeTrackEntry(id: "e1", track: t1, orderKey: keys[0], addedByUserId: "u1"),
            CollaborativeTrackEntry(id: "e2", track: t2, orderKey: keys[1], addedByUserId: "u1"),
            // e3 was removed remotely (tombstone)
            CollaborativeTrackEntry(id: "e3", track: t3, orderKey: keys[2], addedByUserId: "u2", isRemoved: true),
        ]

        let beforeFirstKey = try FractionalOrderIndex.between(nil, keys[0])
        let now = Date()

        let pendingOps: [PendingPlaylistOperation] = [
            // Concurrent reorder of tombstoned e3 must NOT resurrect e3
            PendingPlaylistOperation(
                id: "op1",
                playlistId: "pl1",
                kind: .reorderTrack,
                entryId: "e3",
                newOrderKey: beforeFirstKey,
                createdAt: now
            ),
            // Move e2 before e1
            PendingPlaylistOperation(
                id: "op2",
                playlistId: "pl1",
                kind: .reorderTrack,
                entryId: "e2",
                newOrderKey: beforeFirstKey,
                createdAt: now.addingTimeInterval(1)
            ),
            // Concurrent add of e4 at the same orderKey as e1 (tie-break by entry id: "e1" < "e4")
            PendingPlaylistOperation(
                id: "op3",
                playlistId: "pl1",
                kind: .addTrack,
                entryId: "e4",
                track: t4,
                newOrderKey: keys[0],
                createdAt: now.addingTimeInterval(2)
            ),
        ]

        let merged = CollaborativePlaylistMerger.merge(
            remoteTracks: remote,
            pendingOperations: pendingOps,
            actorUserId: "u2"
        )

        #expect(merged.map(\.id) == ["e2", "e1", "e4"])
        #expect(!merged.contains(where: { $0.id == "e3" }))

        // Local removal wins over an earlier add/reorder of the same entry
        let removeOp = PendingPlaylistOperation(
            id: "op4",
            playlistId: "pl1",
            kind: .removeTrack,
            entryId: "e1",
            createdAt: now.addingTimeInterval(3)
        )
        let afterRemove = CollaborativePlaylistMerger.merge(
            remoteTracks: remote,
            pendingOperations: pendingOps + [removeOp],
            actorUserId: "u2"
        )
        #expect(afterRemove.map(\.id) == ["e2", "e4"])
    }

    // MARK: - 4. BlendCalculator

    @Test("BlendCalculator computes transparent compatibility scores grounded in real overlap")
    func blendCompatibilityScoring() {
        // Fewer than 2 participants yields 0
        let single = BlendCalculator.computeCompatibility(for: [
            SocialTasteSummary(userId: "u1", topGenres: ["Indie": 10], topArtists: ["Radiohead": 10])
        ])
        #expect(single.compatibilityScore == 0)

        let tasteA = SocialTasteSummary(
            userId: "u1",
            topGenres: ["Indie Rock": 100, "Electronic": 50],
            topArtists: ["Radiohead": 100, "Bonobo": 60],
            moodWeights: ["chill": 0.7, "focused": 0.3],
            topTrackIds: ["t-shared", "t-a1"],
            averageEnergy: 0.65,
            averageTempoBPM: 118
        )
        let tasteIdentical = SocialTasteSummary(
            userId: "u2",
            topGenres: ["Indie Rock": 10, "Electronic": 5], // 10x lower volume, same proportions
            topArtists: ["Radiohead": 10, "Bonobo": 6],
            moodWeights: ["chill": 0.7, "focused": 0.3],
            topTrackIds: ["t-shared", "t-b1"],
            averageEnergy: 0.65,
            averageTempoBPM: 118
        )
        let tasteDisjoint = SocialTasteSummary(
            userId: "u3",
            topGenres: ["Classical": 50],
            topArtists: ["Bach": 50],
            moodWeights: ["dramatic": 1.0],
            topTrackIds: ["t-c1"],
            averageEnergy: 0.10,
            averageTempoBPM: 60
        )

        let identicalBreakdown = BlendCalculator.computeCompatibility(for: [tasteA, tasteIdentical])
        #expect(identicalBreakdown.compatibilityScore > 99.0)
        #expect(identicalBreakdown.artistOverlapScore > 99.0)
        #expect(identicalBreakdown.genreOverlapScore > 99.0)
        #expect(identicalBreakdown.audioAffinityScore > 99.0)
        #expect(identicalBreakdown.sharedArtists.contains("Radiohead"))
        #expect(identicalBreakdown.sharedGenres.contains("Indie Rock"))
        #expect(identicalBreakdown.sharedTrackIds == ["t-shared"])
        #expect(!identicalBreakdown.summaryText.isEmpty)

        let disjointBreakdown = BlendCalculator.computeCompatibility(for: [tasteA, tasteDisjoint])
        #expect(disjointBreakdown.artistOverlapScore == 0)
        #expect(disjointBreakdown.genreOverlapScore == 0)
        #expect(disjointBreakdown.compatibilityScore < 20.0)
        #expect(disjointBreakdown.sharedArtists.isEmpty)
        #expect(disjointBreakdown.sharedGenres.isEmpty)
    }

    @Test("BlendCalculator fairly interleaves listeners, prevents volume dominance, enforces artist diversity, and attaches explanations")
    func blendFairSelectionAndDiversity() {
        // User A has 1000x higher raw play counts than User B
        let highVolumeUser = SocialTasteSummary(
            userId: "heavy",
            topGenres: ["Pop": 10_000],
            topArtists: ["Alpha1": 5_000, "Alpha2": 4_000, "Alpha3": 3_000, "Alpha4": 2_000]
        )
        let lightVolumeUser = SocialTasteSummary(
            userId: "light",
            topGenres: ["Jazz": 10],
            topArtists: ["Beta1": 5, "Beta2": 4, "Beta3": 3, "Beta4": 2]
        )

        var candidates: [SocialRecommendedTrack] = []
        // 4 artists for heavy user, 3 tracks per artist (12 tracks)
        for a in 1...4 {
            for t in 1...3 {
                candidates.append(
                    SocialRecommendedTrack(
                        track: SocialTrackRef(id: "h-\(a)-\(t)", title: "Heavy \(a)-\(t)", artist: "Alpha\(a)"),
                        score: 0.90 - Double(t) * 0.01,
                        contributorUserIds: ["heavy"]
                    )
                )
            }
        }
        // 4 artists for light user, 3 tracks per artist (12 tracks)
        for b in 1...4 {
            for t in 1...3 {
                candidates.append(
                    SocialRecommendedTrack(
                        track: SocialTrackRef(id: "l-\(b)-\(t)", title: "Light \(b)-\(t)", artist: "Beta\(b)"),
                        score: 0.85 - Double(t) * 0.01,
                        contributorUserIds: ["light"]
                    )
                )
            }
        }

        let options = BlendCalculator.SelectionOptions(
            targetCount: 10,
            discoveryIntensity: 0.2,
            familiarityBalance: 0.6,
            maxTracksPerArtist: 2
        )
        let selected = BlendCalculator.selectTracks(
            candidates: candidates,
            participants: [highVolumeUser, lightVolumeUser],
            options: options
        )

        #expect(selected.count == 10)

        // Fair representation: neither listener should dominate (expect near 50/50 split)
        let heavyCount = selected.filter { $0.contributorUserIds.contains("heavy") }.count
        let lightCount = selected.filter { $0.contributorUserIds.contains("light") }.count
        #expect(heavyCount >= 4 && heavyCount <= 6)
        #expect(lightCount >= 4 && lightCount <= 6)

        // Artist diversity cap respected (maxTracksPerArtist == 2)
        var perArtist: [String: Int] = [:]
        for item in selected {
            perArtist[item.track.artist, default: 0] += 1
        }
        #expect(perArtist.values.allSatisfy { $0 <= 2 })

        // Every track carries a non-empty grounded explanation
        #expect(selected.allSatisfy { !($0.reason ?? "").isEmpty })
    }

    // MARK: - 5. GroupDiscoveryRanker

    @Test("GroupDiscoveryRanker ranks by votes, skips, rejection, artist diversity, fairness, and generates recaps")
    func groupDiscoveryRankingAndRecap() {
        let trackSaved = GroupDiscoveryTrack(
            id: "gd-save",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-save", title: "Saved Hit", artist: "Artist One"),
                score: 0.5,
                contributorUserIds: ["u1"]
            ),
            votes: ["u1": .save, "u2": .like]
        )
        let trackPassed = GroupDiscoveryTrack(
            id: "gd-pass",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-pass", title: "Passed Song", artist: "Artist Two"),
                score: 0.9,
                contributorUserIds: ["u1"]
            ),
            votes: ["u1": .pass, "u2": .pass]
        )
        let trackSkipped = GroupDiscoveryTrack(
            id: "gd-skip",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-skip", title: "Skipped Song", artist: "Artist Three"),
                score: 0.8,
                contributorUserIds: ["u1"]
            ),
            votes: [:]
        )
        let trackRejected = GroupDiscoveryTrack(
            id: "gd-reject",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-reject", title: "Rejected Song", artist: "Artist Four"),
                score: 1.0,
                contributorUserIds: ["u2"]
            ),
            votes: ["u1": .like]
        )
        // Artist diversity & fairness: Artist One repeat vs Artist Five from under-exposed u2
        let trackSameArtist = GroupDiscoveryTrack(
            id: "gd-same-artist",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-same", title: "Artist One Encore", artist: "Artist One"),
                score: 0.75,
                contributorUserIds: ["u1"]
            ),
            votes: [:]
        )
        let trackFairnessBoost = GroupDiscoveryTrack(
            id: "gd-fair",
            recommendation: SocialRecommendedTrack(
                track: SocialTrackRef(id: "trk-fair", title: "Fresh Pick", artist: "Artist Five"),
                score: 0.70,
                contributorUserIds: ["u2"]
            ),
            votes: [:]
        )

        let ranked = GroupDiscoveryRanker.rank(
            tracks: [trackPassed, trackSkipped, trackRejected, trackSameArtist, trackFairnessBoost, trackSaved],
            skipCounts: ["trk-skip": 2],
            rejectedTrackIds: ["trk-reject"],
            participantIds: ["u1", "u2"]
        )

        // Rejected track excluded
        #expect(!ranked.contains(where: { $0.id == "gd-reject" }))
        // Highest voted track placed first
        #expect(ranked.first?.id == "gd-save")
        // Second slot favors u2's distinct artist over back-to-back Artist One from already-exposed u1
        #expect(ranked[1].id == "gd-fair")
        // Skipped and double-passed tracks sink to the bottom
        let passIndex = ranked.firstIndex(where: { $0.id == "gd-pass" })!
        let skipIndex = ranked.firstIndex(where: { $0.id == "gd-skip" })!
        #expect(passIndex > 1)
        #expect(skipIndex > 1)

        // Recap generation
        let session = GroupDiscoverySession(
            id: "disc-1",
            title: "Sunday Crate Digging",
            hostUserId: "u1",
            participantIds: ["u1", "u2"],
            tracks: [trackSaved, trackPassed]
        )
        let recap = GroupDiscoveryRanker.buildRecap(
            session: session,
            participantTastes: [
                "u1": SocialTasteSummary(userId: "u1", topGenres: ["Electronic": 10]),
                "u2": SocialTasteSummary(userId: "u2", topGenres: ["Electronic": 8, "Lo-Fi": 5]),
            ],
            seedGenres: ["Synthwave"]
        )

        #expect(recap.summary.sessionId == "disc-1")
        #expect(recap.approvedTracks.map(\.id) == ["trk-save"])
        #expect(recap.summary.totalSaves == 1)
        #expect(recap.topVoterMatches.count == 1)
        #expect(recap.topVoterMatches.first?.sharedLikedCount == 1)
        #expect(recap.genresExplored.contains("Electronic"))
        #expect(recap.genresExplored.contains("Synthwave"))
    }

    // MARK: - 6. SocialDeepLinkParser

    @Test("SocialDeepLinkParser round-trips Universal Links and custom scheme URLs for all destinations")
    func deepLinkRoundTripAllDestinations() throws {
        let parser = SocialDeepLinkParser()
        let destinations: [SocialDeepLink] = [
            .profile(identifier: "user_123", isUsername: false),
            .profile(identifier: "dylan.music", isUsername: true),
            .sharedPlaylist(playlistId: "pl-10", shareToken: nil),
            .sharedPlaylist(playlistId: "pl-11", shareToken: "tok_abc123"),
            .collaborativePlaylist(playlistId: "collab-42"),
            .sharedSession(sessionId: "sess-9", joinCode: nil),
            .sharedSession(sessionId: "sess-10", joinCode: "A1B2C3"),
            .invitation(token: "inv_xyz789"),
            .musicRoom(roomId: "room-7"),
            .blend(blendId: "blend-3"),
            .groupDiscovery(sessionId: "disc-8"),
            .conversation(conversationId: "conv-5", messageId: nil),
            .conversation(conversationId: "conv-6", messageId: "msg-99"),
            .friendRequests,
            .notifications,
        ]

        for destination in destinations {
            let universal = try #require(parser.universalLink(for: destination))
            #expect(universal.scheme == "https")
            #expect(universal.host == SocialDeepLinkParser.defaultUniversalLinkHost)
            #expect(parser.parse(universal) == destination)

            let custom = try #require(parser.customSchemeURL(for: destination))
            #expect(custom.scheme == SocialDeepLinkParser.defaultCustomScheme)
            #expect(parser.parse(custom) == destination)
        }

        // Foreign host and unknown route return nil
        let foreign = URL(string: "https://evil.example.com/social/u/dylan")!
        #expect(parser.parse(foreign) == nil)
        let unknown = URL(string: "opentune://social/nonexistent/123")!
        #expect(parser.parse(unknown) == nil)
    }

    // MARK: - 7. PrivacyService & ModerationService Helpers

    @Test("PrivacyService evaluates visibility scopes, self access, and block overrides")
    func privacyVisibilityEvaluation() {
        let friendsOnlyProfile = SocialUserProfile(
            id: "owner1",
            username: "owner1",
            displayName: "Owner",
            privacy: SocialPrivacySettings(
                profileVisibility: .friendsOnly,
                listeningActivityVisibility: .nobody,
                presenceVisibility: .everyone,
                allowFriendRequestsFrom: .everyone
            )
        )

        // Self always allowed (unless blocked flag is explicitly set)
        #expect(PrivacyService.canViewProfile(target: friendsOnlyProfile, viewerId: "owner1", isFriend: false))
        #expect(PrivacyService.canViewListeningActivity(target: friendsOnlyProfile, viewerId: "owner1", isFriend: false))

        // Friend vs stranger
        #expect(PrivacyService.canViewProfile(target: friendsOnlyProfile, viewerId: "friend1", isFriend: true))
        #expect(!PrivacyService.canViewProfile(target: friendsOnlyProfile, viewerId: "stranger1", isFriend: false))
        #expect(!PrivacyService.canViewListeningActivity(target: friendsOnlyProfile, viewerId: "friend1", isFriend: true))
        #expect(PrivacyService.canViewPresence(target: friendsOnlyProfile, viewerId: "stranger1", isFriend: false))

        // Block always denies access
        #expect(!PrivacyService.canViewProfile(target: friendsOnlyProfile, viewerId: "friend1", isFriend: true, isBlocked: true))
        #expect(!PrivacyService.canViewPresence(target: friendsOnlyProfile, viewerId: "stranger1", isFriend: false, isBlocked: true))

        // Friend request policy
        #expect(PrivacyService.canSendFriendRequest(to: friendsOnlyProfile, from: "stranger1", isFriend: false))
        #expect(!PrivacyService.canSendFriendRequest(to: friendsOnlyProfile, from: "friend1", isFriend: true))
        #expect(!PrivacyService.canSendFriendRequest(to: friendsOnlyProfile, from: "owner1", isFriend: false))
        #expect(!PrivacyService.canSendFriendRequest(to: friendsOnlyProfile, from: "stranger1", isFriend: false, isBlocked: true))
    }

    @Test("ModerationService filters blocked users across all social surfaces")
    @MainActor
    func moderationBlockFiltering() {
        let diagnostics = SocialDiagnostics()
        let registry = ListenerRegistry(diagnostics: diagnostics)
        let cache = SocialCacheManager()
        let auth = SocialAuthService(bootstrap: .shared)
        let moderation = ModerationService(
            bootstrap: .shared,
            authService: auth,
            listenerRegistry: registry,
            cacheManager: cache,
            diagnostics: diagnostics
        )

        moderation.applyBlockedRecords([BlockedUserRecord(blockedUserId: "bad-user")])

        #expect(moderation.isBlocked("bad-user"))
        #expect(!moderation.isBlocked("good-user"))
        #expect(throws: SocialError.self) {
            try moderation.assertNotBlocked("bad-user")
        }

        let profiles = [
            SocialUserProfile(id: "good-user", username: "good", displayName: "Good"),
            SocialUserProfile(id: "bad-user", username: "bad", displayName: "Bad"),
        ]
        #expect(moderation.filterProfiles(profiles).map(\.id) == ["good-user"])

        let messages = [
            SocialMessage(id: "m1", conversationId: "c1", senderId: "good-user", text: "Hi"),
            SocialMessage(id: "m2", conversationId: "c1", senderId: "bad-user", text: "Spam"),
        ]
        #expect(moderation.filterMessages(messages).map(\.id) == ["m1"])

        let participants = [
            SessionParticipant(userId: "good-user", displayName: "Good"),
            SessionParticipant(userId: "bad-user", displayName: "Bad"),
        ]
        #expect(moderation.filterSessionParticipants(participants).map(\.userId) == ["good-user"])

        let members = [
            MusicRoomMember(userId: "good-user", role: .member),
            MusicRoomMember(userId: "bad-user", role: .member),
        ]
        #expect(moderation.filterRoomMembers(members).map(\.userId) == ["good-user"])

        let peers = [
            NearbyPeer(id: "p1", displayName: "Good", userId: "good-user"),
            NearbyPeer(id: "p2", displayName: "Bad", userId: "bad-user"),
            NearbyPeer(id: "p3", displayName: "Anon", userId: nil),
        ]
        #expect(moderation.filterNearbyPeers(peers).map(\.id) == ["p1", "p3"])

        let invitations = [
            SocialInvitation(id: "i1", kind: .blend, targetId: "b1", targetTitle: "Blend 1", inviterUserId: "good-user"),
            SocialInvitation(id: "i2", kind: .blend, targetId: "b2", targetTitle: "Blend 2", inviterUserId: "bad-user"),
        ]
        #expect(moderation.filterInvitations(invitations).map(\.id) == ["i1"])
    }

    // MARK: - 8. Message Serialization & Idempotent Client Message ID Deduplication

    @Test("SocialMessage serializes rich attachments cleanly and outbox deduplicates by clientMessageId")
    func messageSerializationAndIdempotentOutbox() async throws {
        let track = SocialTrackRef(id: "vid99", title: "Midnight City", artist: "M83")
        let link = URL(string: "https://opentune.app/social/playlist/pl1")!
        let original = SocialMessage(
            id: "client-msg-uuid-1",
            conversationId: "conv-1",
            senderId: "u1",
            type: .trackShare,
            text: "Listen to this!",
            attachment: MessageAttachment(
                track: track,
                playlistId: "pl1",
                playlistTitle: "Night Drive",
                deepLinkURL: link
            ),
            replyToMessageId: "prev-msg",
            reactions: ["🔥": ["u2"]],
            deliveryState: .pending
        )

        let encoder = FirestoreCodableHelpers.makeJSONEncoder()
        let decoder = FirestoreCodableHelpers.makeJSONDecoder()
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(SocialMessage.self, from: data)
        #expect(decoded.id == original.id)
        #expect(decoded.type == .trackShare)
        #expect(decoded.attachment?.track?.id == "vid99")
        #expect(decoded.attachment?.deepLinkURL == link)
        #expect(decoded.reactions["🔥"] == ["u2"])
        #expect(decoded.deliveryState == .pending)

        // Idempotent client message ID deduplication in SocialLocalStore outbox
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSocialKitOutboxTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = SocialLocalStore(baseDirectory: tempDir)
        try await store.enqueueOutboxMessage(original, for: "u1")

        // Enqueue retry with the same clientMessageId ("client-msg-uuid-1") -> must replace, not duplicate
        var retried = original
        retried.deliveryState = .failed
        try await store.enqueueOutboxMessage(retried, for: "u1")

        let second = SocialMessage(
            id: "client-msg-uuid-2",
            conversationId: "conv-1",
            senderId: "u1",
            text: "Second message",
            deliveryState: .pending
        )
        try await store.enqueueOutboxMessage(second, for: "u1")

        let outbox = try await store.loadPendingOutboxMessages(for: "u1")
        #expect(outbox.count == 2)
        #expect(outbox.first(where: { $0.id == "client-msg-uuid-1" })?.deliveryState == .failed)

        try await store.removeOutboxMessage(id: "client-msg-uuid-1", for: "u1")
        let remaining = try await store.loadPendingOutboxMessages(for: "u1")
        #expect(remaining.map(\.id) == ["client-msg-uuid-2"])
    }

    // MARK: - 9. QRCodeGenerator

    @Test("QRCodeGenerator produces a valid CGImage for social links")
    func qrCodeGeneration() throws {
        #if canImport(CoreImage) && canImport(CoreGraphics)
        let sessionURL = QRCodeGenerator.sharedPlaylistURL(sessionId: "sess-123", joinCode: "XYZ789")
        #expect(sessionURL.absoluteString.contains("/social/session/sess-123"))
        #expect(sessionURL.absoluteString.contains("code=XYZ789"))

        let image = try #require(
            QRCodeGenerator.generate(
                from: sessionURL,
                options: QRCodeOptions(correctionLevel: .quartile, targetDimension: 256, quietZoneModules: 2)
            )
        )
        #expect(image.width >= 200)
        #expect(image.height >= 200)
        #expect(image.width == image.height)

        // Empty string returns nil safely
        #expect(QRCodeGenerator.generate(from: "") == nil)
        #endif
    }

    // MARK: - 10. SocialEcosystem Initialization & Lifecycle Transitions

    @Test("SocialEcosystem wires all domain services and handles start, background, foreground, logout, and stop cleanly")
    @MainActor
    func socialEcosystemLifecycle() async {
        let tempStoreDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSocialKitEcoStore-\(UUID().uuidString)", isDirectory: true)
        let tempCacheDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OpenSocialKitEcoCache-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tempStoreDir)
            try? FileManager.default.removeItem(at: tempCacheDir)
        }

        let ecosystem = SocialEcosystem(
            bootstrap: .shared,
            bridges: SocialHostBridges(),
            localStore: SocialLocalStore(baseDirectory: tempStoreDir),
            cacheManager: SocialCacheManager(cacheDirectory: tempCacheDir),
            diagnostics: SocialDiagnostics()
        )

        // Verify all wired services are accessible and SharePlay authority hook is connected
        #expect(ecosystem.lifecycleState == .idle)
        #expect(ecosystem.sharePlayService.onSharePlayAuthorityChanged != nil)
        #expect(ecosystem.deepLinkParser == SocialDeepLinkParser())

        // Start in unconfigured mode (missing plist must never crash)
        await ecosystem.start(
            options: FirebaseBootstrapOptions(environment: .production, plistName: "NonExistent-GoogleService-Info")
        )
        #expect(ecosystem.lifecycleState == .running)

        // Foreground listener registration cleared on background
        _ = await ecosystem.listenerRegistry.register(scope: "foreground:test") {}
        #expect(await ecosystem.listenerRegistry.activeCount() == 1)

        await ecosystem.handleBackground()
        #expect(ecosystem.lifecycleState == .backgrounded)
        #expect(await ecosystem.listenerRegistry.activeCount() == 0)

        await ecosystem.handleForeground()
        #expect(ecosystem.lifecycleState == .running)

        // SharePlay authority handoff yields SharedPlaylistService & PlaybackSyncEngine
        ecosystem.sharePlayService.onSharePlayAuthorityChanged?(true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        let yieldedState = await ecosystem.sharedPlaylistService.currentState()
        #expect(yieldedState.playbackAuthority == .sharePlay)

        ecosystem.sharePlayService.onSharePlayAuthorityChanged?(false)
        try? await Task.sleep(nanoseconds: 50_000_000)
        let reclaimedState = await ecosystem.sharedPlaylistService.currentState()
        #expect(reclaimedState.playbackAuthority == .sharedPlaylist)

        // Update bridges cleanly
        ecosystem.updateBridges(SocialHostBridges())

        // Logout cleans up listeners and caches
        _ = await ecosystem.listenerRegistry.register(scope: "session:test") {}
        await ecosystem.handleLogout(clearLocalData: true)
        #expect(await ecosystem.listenerRegistry.activeCount() == 0)
        #expect(ecosystem.activeUserId == nil)

        // Stop transitions to .stopped
        await ecosystem.stop()
        #expect(ecosystem.lifecycleState == .stopped)
    }
}
