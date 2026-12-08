// Copyright (c) 2026 Jiaxu Li
// Licensed under the Apache License, Version 2.0
// See LICENSE for license information

import SwiftUI

nonisolated struct PhysicsReveal: Sendable {
    static let retractDuration = 0.5
    static let platformStart = 0.25
    static let platformDuration = 0.65
    static let release = 0.55
    static let simulatedDuration = 3.4
    static let textStart = 1.1
    static let end = release + simulatedDuration

    private static let gravity = 3000.0
    private static let stepRate = 240.0
    private static let sampleRate = 120.0

    private static let nudges: [(velocity: SIMD2<Double>, spin: Double)] = [
        (SIMD2(-6, -40), 0),
        (SIMD2(20, -70), -0.15),
        (SIMD2(-4, -30), 0.05),
    ]

    private struct Pose: Sendable {
        let position: SIMD2<Double>
        let angle: Double
    }

    private struct Node: Sendable {
        let symbol: String
        let size: CGSize
        let cornerRadius: CGFloat
        let symbolSize: CGFloat
    }

    private let wires: [Path]
    private let beads: [CGPoint]
    private let nodes: [Node]
    private let platformCenter: CGPoint
    private let platformWidth: CGFloat
    private let samples: [[Pose]]
    private let hanging: [SIMD2<Double>]
    private let impacts: [RigidBodies.Impact]

    init(canvasSize: CGSize, logic: GraphFrame, platformY: CGFloat) {
        wires = logic.wires
        beads = logic.beads
        nodes = logic.nodes.map {
            Node(
                symbol: $0.symbol,
                size: $0.rect.size,
                cornerRadius: $0.cornerRadius,
                symbolSize: $0.symbolSize
            )
        }
        hanging = logic.nodes.map { SIMD2(Double($0.rect.midX), Double($0.rect.midY)) }
        let centerX = logic.nodes.isEmpty
            ? canvasSize.width / 2
            : (logic.nodes.map(\.rect.minX).min()! + logic.nodes.map(\.rect.maxX).max()!) / 2
        platformCenter = CGPoint(x: centerX, y: platformY)
        let spread = logic.nodes.isEmpty
            ? 0
            : logic.nodes.map(\.rect.maxX).max()! - logic.nodes.map(\.rect.minX).min()!
        let sideBySide = logic.nodes.reduce(0) { $0 + $1.rect.width * 1.25 } + 40
        platformWidth = min(
            canvasSize.width - 48,
            max(min(max(canvasSize.width * 0.5, 300), 620), spread + 80, sideBySide)
        )

        var best: (samples: [[Pose]], impacts: [RigidBodies.Impact], settled: Int)?
        for release in Self.releases {
            let run = Self.simulate(
                nodes: logic.nodes,
                release: release,
                platformCenter: platformCenter,
                platformWidth: platformWidth
            )
            let settled = Self.settledCount(
                run.samples[run.samples.count - 1],
                before: run.samples[max(run.samples.count - 2, 0)],
                platformCenter: platformCenter,
                platformWidth: platformWidth
            )
            if best == nil || settled > best!.settled {
                best = (run.samples, run.impacts, settled)
            }
            if settled == logic.nodes.count {
                break
            }
        }
        samples = best?.samples ?? []
        impacts = best?.impacts ?? []
    }

    private static let releases: [Release] = [.nudged(1), .nudged(0.5), .nudged(0.2), .nudged(0), .spread]

    private enum Release {
        case nudged(Double)
        case spread
    }

    private static func simulate(
        nodes: [GraphNodeFrame],
        release: Release,
        platformCenter: CGPoint,
        platformWidth: CGFloat
    ) -> (samples: [[Pose]], impacts: [RigidBodies.Impact]) {
        let slabDepth = 400.0
        var bodies = [RigidBodies.Body(
            center: SIMD2(Double(platformCenter.x), Double(platformCenter.y) + slabDepth / 2),
            size: SIMD2(Double(platformWidth), slabDepth),
            radius: 0,
            isStatic: true,
            friction: 0.6,
            restitution: 0.15
        )]
        let order = nodes.indices.sorted {
            (nodes[$0].rect.midX, nodes[$0].rect.midY) < (nodes[$1].rect.midX, nodes[$1].rect.midY)
        }
        let span = Double(platformWidth) - 40
        var places = [Double](repeating: 0, count: nodes.count)
        for (slot, index) in order.enumerated() {
            places[index] = Double(platformCenter.x) - span / 2 + span * (Double(slot) + 0.5) / Double(nodes.count)
        }
        for (index, node) in nodes.enumerated() {
            var body = RigidBodies.Body(
                center: SIMD2(Double(node.rect.midX), Double(node.rect.midY)),
                size: SIMD2(Double(node.rect.width), Double(node.rect.height)),
                radius: Double(node.cornerRadius)
            )
            switch release {
            case .nudged(let share):
                let nudge = nudges[index % nudges.count]
                body.velocity = nudge.velocity * share
                body.angularVelocity = nudge.spin * share
            case .spread:
                body.position.x = places[index]
            }
            bodies.append(body)
        }

        var world = RigidBodies(bodies: bodies, gravity: SIMD2(0, gravity))
        let stepsPerSample = Int(stepRate / sampleRate)
        let sampleCount = Int(simulatedDuration * sampleRate) + 1
        var samples: [[Pose]] = []
        samples.reserveCapacity(sampleCount)
        for sample in 0..<sampleCount {
            if sample > 0 {
                for _ in 0..<stepsPerSample {
                    world.step(1 / stepRate)
                }
            }
            samples.append(world.bodies.dropFirst().map { Pose(position: $0.position, angle: $0.angle) })
        }
        return (samples, world.impacts)
    }

    private static func settledCount(
        _ last: [Pose],
        before: [Pose],
        platformCenter: CGPoint,
        platformWidth: CGFloat
    ) -> Int {
        zip(last, before).filter { pose, previous in
            let x = pose.position.x - Double(platformCenter.x)
            let upright = abs(remainder(pose.angle, 2 * .pi)) < 0.06
            let moved = pose.position - previous.position
            let still = (moved * moved).sum() < 0.25
            return abs(x) < Double(platformWidth) / 2 && pose.position.y < Double(platformCenter.y) && upright && still
        }.count
    }

    func frame(at time: Double) -> PhysicsFrame {
        var frame = PhysicsFrame()

        let retract = Ease.smoother(time / Self.retractDuration)
        if retract <= 0 {
            frame.wires = wires
        } else if retract < 1 {
            frame.wires = wires.map { $0.trimmedPath(from: 0, to: 1 - retract) }
        }
        if retract < 1 {
            frame.beads = beads
            frame.beadDiameter = GraphReveal.beadDiameter * CGFloat(1 - retract)
        }

        frame.platformCenter = platformCenter
        frame.platformWidth = platformWidth
            * CGFloat(Ease.easeOut((time - Self.platformStart) / Self.platformDuration))

        let simulated = min(max(time - Self.release, 0), Self.simulatedDuration)
        var poses = pose(at: simulated)
        if time < Self.release {
            let glide = Ease.smoother(time / Self.release)
            poses = zip(hanging, poses).map { from, to in
                Pose(position: from + (to.position - from) * glide, angle: to.angle * glide)
            }
        }
        frame.nodes = zip(nodes.indices, zip(nodes, poses)).map { index, pair in
            let (node, pose) = pair
            return PhysicsNodeFrame(
                id: index,
                symbol: node.symbol,
                center: CGPoint(x: pose.position.x, y: pose.position.y),
                angle: pose.angle,
                size: node.size,
                cornerRadius: node.cornerRadius,
                symbolSize: node.symbolSize
            )
        }
        frame.particles = particles(at: time - Self.release)
        return frame
    }

    private func pose(at time: Double) -> [Pose] {
        let position = time * Self.sampleRate
        let lower = min(Int(position), samples.count - 1)
        let upper = min(lower + 1, samples.count - 1)
        let t = position - Double(lower)
        return zip(samples[lower], samples[upper]).map { a, b in
            Pose(
                position: a.position + (b.position - a.position) * t,
                angle: a.angle + (b.angle - a.angle) * t
            )
        }
    }

    private func particles(at time: Double) -> [PhysicsParticle] {
        var result: [PhysicsParticle] = []
        for (impactIndex, impact) in impacts.enumerated() {
            let age = time - impact.time
            guard age >= 0, age < 1 else {
                continue
            }
            let count = 6 + Int(14 * impact.strength)
            for grain in 0..<count {
                let u = Self.random(impactIndex, grain, 0)
                let lifetime = 0.45 + 0.4 * Self.random(impactIndex, grain, 1)
                guard age < lifetime else {
                    continue
                }
                let angle = -Double.pi / 2 + (u - 0.5) * 2.7
                let speed = (110 + 420 * Self.random(impactIndex, grain, 2)) * (0.45 + 0.55 * impact.strength)
                let velocity = SIMD2(cos(angle), sin(angle)) * speed
                let position = impact.point + velocity * age + SIMD2(0, 0.5 * 900 * age * age)
                let fade = 1 - age / lifetime
                result.append(PhysicsParticle(
                    center: CGPoint(x: position.x, y: position.y),
                    diameter: 1.5 + 2.5 * Self.random(impactIndex, grain, 3),
                    opacity: 0.85 * fade * fade
                ))
            }
        }
        return result
    }

    private static func random(_ a: Int, _ b: Int, _ c: Int) -> Double {
        var x = UInt64(truncatingIfNeeded: a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791)
        x ^= x >> 33
        x &*= 0xff51_afd7_ed55_8ccd
        x ^= x >> 33
        x &*= 0xc4ce_b9fe_1a85_ec53
        x ^= x >> 33
        return Double(x >> 11) / Double(1 << 53)
    }
}
