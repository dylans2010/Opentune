import XCTest
@testable import MusicIntelligenceKit

/// Behaviour tests for the newer ranking signals: exposure fatigue, exploration
/// slots, objective differences, DJ repeats and the evaluation report.
final class RecommendationQualityTests: XCTestCase {
    func testRepeatedExposureSinksAnIgnoredItem() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<12 {
            pool.append(makeItem("item-\(index)", artist: "Artist \(index % 6)", genre: "pop", energy: 0.5))
        }
        await intelligence.register(pool)
        let target = pool[3]

        let before = await intelligence.rank(MIRequest(objective: .forYou, limit: 12))
        let beforePosition = before.firstIndex { $0.item.id == target.id } ?? .max

        // The app path: a card became visible, nothing was played.
        for _ in 0..<10 {
            await intelligence.noteShown([target])
        }
        let status = await intelligence.status()
        XCTAssertEqual(status.eventCount, 0, "A visible card must not store a behavioural event")

        let after = await intelligence.rank(MIRequest(objective: .forYou, limit: 12))
        let afterPosition = after.firstIndex { $0.item.id == target.id } ?? .max
        XCTAssertGreaterThan(
            afterPosition, beforePosition,
            "An item shown ten times and never picked must sink"
        )
    }

    func testExplorationBudgetReservesUnseenItems() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<10 {
            pool.append(makeItem("known-\(index)", artist: "Known \(index)", genre: "pop", energy: 0.5))
        }
        for index in 0..<10 {
            pool.append(makeItem("unseen-\(index)", artist: "Unseen \(index)", genre: "ambient", energy: 0.4))
        }
        await intelligence.register(pool)

        var history: [MIEvent] = []
        for index in 0..<40 {
            history.append(.playback(
                .playbackCompleted, item: pool[index % 10],
                at: Date().addingTimeInterval(Double(index) - 7_200), listened: 1
            ))
        }
        await intelligence.record(history)

        let ranked = await intelligence.rank(
            MIRequest(objective: .forYou, limit: 10, explorationBudget: 0.3)
        )
        XCTAssertEqual(ranked.count, 10)
        let tail = ranked.suffix(3)
        XCTAssertTrue(
            tail.contains { ($0.components["familiarity"] ?? 1) < 0.08 },
            "The exploration share must keep at least one unseen item in the list"
        )
        XCTAssertTrue(tail.contains { $0.isExploration })
    }

    func testThrowbackAndEnergyObjectivesDiffer() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<8 {
            pool.append(makeItem("old-\(index)", artist: "Old \(index)", genre: "jazz", energy: 0.25, year: 1968))
        }
        for index in 0..<8 {
            pool.append(makeItem("new-\(index)", artist: "New \(index)", genre: "electronic", energy: 0.9, year: 2024))
        }
        await intelligence.register(pool)

        let throwback = await intelligence.rank(MIRequest(objective: .throwback, limit: 5))
        let energy = await intelligence.rank(MIRequest(objective: .energy, limit: 5))

        XCTAssertEqual(throwback.prefix(3).filter { $0.item.releaseYear == 1968 }.count, 3)
        XCTAssertEqual(energy.prefix(3).filter { ($0.item.energy ?? 0) > 0.8 }.count, 3)
    }

    func testDJSessionDoesNotRepeatSongs() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        var pool: [MIMusicItem] = []
        for index in 0..<20 {
            pool.append(makeItem("dj-\(index)", artist: "Artist \(index)", genre: "house", energy: 0.5))
        }
        await intelligence.register(pool)
        let ids = Set(pool.map(\.id))

        let first = await intelligence.rankDJ(mode: .forYou, pool: pool, libraryIDs: ids, limit: 5)
        let second = await intelligence.rankDJ(mode: .forYou, pool: pool, libraryIDs: ids, limit: 5)

        let firstIDs = Set(first.picks.map(\.item.id))
        let secondIDs = Set(second.picks.map(\.item.id))
        XCTAssertEqual(firstIDs.count, 5)
        XCTAssertEqual(secondIDs.count, 5)
        XCTAssertTrue(
            firstIDs.isDisjoint(with: secondIDs),
            "One DJ session must not play the same song twice"
        )
    }

    func testEvaluationReportComparesWithPopularity() async throws {
        let directory = freshDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let intelligence = await makeIntelligence(directory: directory)

        // Five distinct liked songs, each in its own genre, plus one filler genre.
        let genres = ["soul", "jazz", "house", "folk", "metal"]
        var pool: [MIMusicItem] = []
        for index in 0..<5 {
            pool.append(makeItem(
                "eval-\(index)", artist: "Liked \(index)",
                genre: genres[index], energy: 0.5
            ))
        }
        for index in 5..<20 {
            pool.append(makeItem("filler-\(index)", artist: "Filler \(index)", genre: "ambient", energy: 0.4))
        }
        await intelligence.register(pool)

        var history: [MIEvent] = []
        for index in 0..<60 {
            history.append(.playback(
                .playbackCompleted, item: pool[index % 5],
                at: Date().addingTimeInterval(Double(index) - 9_000), listened: 1
            ))
        }
        await intelligence.record(history)

        let report = await intelligence.evaluate(sampleLimit: 8, k: 10)
        let unwrapped = try XCTUnwrap(report)
        XCTAssertGreaterThanOrEqual(unwrapped.samples, 5)
        XCTAssertGreaterThanOrEqual(unwrapped.mrr, unwrapped.baselineMRR - 0.05)
        XCTAssertGreaterThanOrEqual(unwrapped.ndcgAtK, 0)
        XCTAssertLessThanOrEqual(unwrapped.ndcgAtK, 1)
    }

    func testExposurePenaltyDecaysAfterAPick() async throws {
        let engine = ExposureIntelligenceEngine()
        let now = Date()
        for _ in 0..<8 { engine.noteShown("a", at: now) }
        let ignored = engine.penalty(for: "a", now: now)
        XCTAssertGreaterThan(ignored, 0.1)
        for _ in 0..<4 { engine.noteSelected("a", at: now) }
        XCTAssertLessThan(engine.penalty(for: "a", now: now), ignored * 0.6)
        for _ in 0..<4 { engine.noteSelected("a", at: now) }
        XCTAssertEqual(engine.penalty(for: "a", now: now), 0, accuracy: 1e-9)
    }
}
