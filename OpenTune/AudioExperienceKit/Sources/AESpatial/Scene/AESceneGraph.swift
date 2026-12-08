import Foundation
import AEFoundation
import AEFormat

public enum AEObjectAnchor: String, Codable, Sendable, CaseIterable, Hashable {
    case world
    case listener
    case headLocked

    public var displayName: String {
        switch self {
        case .world: "World"
        case .listener: "Listener"
        case .headLocked: "Head Locked"
        }
    }
}

public struct AESpatialObject: Codable, Sendable, Hashable, Identifiable {
    public var id: UInt16
    public var name: String
    public var streamID: UInt16
    public var position: AESphericalPosition
    public var gainDB: Double
    public var spreadDegrees: Double
    public var anchor: AEObjectAnchor
    public var priority: UInt8
    public var isFoldable: Bool
    public var isEstimated: Bool

    public init(
        id: UInt16,
        name: String = "",
        streamID: UInt16 = 0,
        position: AESphericalPosition,
        gainDB: Double = 0,
        spreadDegrees: Double = 0,
        anchor: AEObjectAnchor = .world,
        priority: UInt8 = 128,
        isFoldable: Bool = true,
        isEstimated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.streamID = streamID
        self.position = position
        self.gainDB = gainDB
        self.spreadDegrees = spreadDegrees
        self.anchor = anchor
        self.priority = priority
        self.isFoldable = isFoldable
        self.isEstimated = isEstimated
    }

    public var linearGain: Double { pow(10, gainDB / 20) }

    public func validated() throws(AEError) -> AESpatialObject {
        guard position.isValid else {
            throw AEError(
                code: .invalidArgument,
                message: "Object \(id) has an invalid position (az \(position.azimuthDegrees)°, el \(position.elevationDegrees)°, \(position.distanceMeters) m)."
            )
        }
        guard spreadDegrees >= 0, spreadDegrees <= 360 else {
            throw AEError(code: .invalidArgument, message: "Object \(id) spread must be 0…360°.")
        }
        guard gainDB.isFinite, abs(gainDB) <= 60 else {
            throw AEError(code: .invalidArgument, message: "Object \(id) gain is out of range.")
        }
        return self
    }

    public func effectivePosition(yaw: Double, pitch: Double, roll: Double) -> AESphericalPosition {
        switch anchor {
        case .headLocked, .listener:
            return position
        case .world:
            return AECoordinates.rotated(position, yaw: yaw, pitch: pitch, roll: roll)
        }
    }
}

public struct AESceneGraph: Codable, Sendable, Hashable {
    public var name: String
    public var objects: [AESpatialObject]
    public var automation: [AEObjectAutomation]
    public var distanceModel: AEDistanceModel
    public var bedOrder: Int
    public var isEstimated: Bool

    public init(
        name: String = "",
        objects: [AESpatialObject] = [],
        automation: [AEObjectAutomation] = [],
        distanceModel: AEDistanceModel = AEDistanceModel(),
        bedOrder: Int = 2,
        isEstimated: Bool = false
    ) {
        self.name = name
        self.objects = objects
        self.automation = automation
        self.distanceModel = distanceModel
        self.bedOrder = bedOrder
        self.isEstimated = isEstimated
    }

    public var objectCount: Int { objects.count }

    public func validated() throws(AEError) -> AESceneGraph {
        guard objects.count <= AELimits.maximumObjectCount else {
            throw .limit("Scene has \(objects.count) objects; the maximum is \(AELimits.maximumObjectCount).")
        }
        guard (1...3).contains(bedOrder) else {
            throw AEError(code: .invalidArgument, message: "HOA order must be 1…3.")
        }
        var ids = Set<UInt16>()
        for object in objects {
            guard ids.insert(object.id).inserted else {
                throw AEError(code: .invalidArgument, message: "Duplicate object id \(object.id).")
            }
            _ = try object.validated()
        }
        for track in automation {
            guard ids.contains(UInt16(track.objectID)) else {
                throw AEError(code: .invalidArgument, message: "Automation references unknown object \(track.objectID).")
            }
            guard track.keyframes.count <= 1_000_000 else {
                throw .limit("Automation track \(track.objectID) has too many keyframes.")
            }
            var previous = Int64.min
            for keyframe in track.keyframes {
                guard keyframe.tick >= previous else {
                    throw AEError(code: .invalidArgument, message: "Automation keyframes are not time ordered.")
                }
                guard keyframe.distanceMeters >= Float(AESphericalPosition.minimumDistance) - 0.001,
                      keyframe.distanceMeters <= Float(AESphericalPosition.maximumDistance) + 0.001
                else {
                    throw AEError(code: .invalidArgument, message: "Automation distance out of range.")
                }
                previous = keyframe.tick
            }
        }
        return self
    }

    public func object(id: UInt16) -> AESpatialObject? {
        objects.first { $0.id == id }
    }
}

public struct AESpatialRenderPlan: Sendable, Hashable {
    public var discreteObjects: [AESpatialObject]
    public var foldedObjects: [AESpatialObject]
    public var foldGain: Double

    public init(discreteObjects: [AESpatialObject], foldedObjects: [AESpatialObject], foldGain: Double) {
        self.discreteObjects = discreteObjects
        self.foldedObjects = foldedObjects
        self.foldGain = foldGain
    }
}

public enum AEObjectPrioritiser {
    public static func plan(for scene: AESceneGraph, maximumDiscreteObjects: Int) -> AESpatialRenderPlan {
        let budget = max(0, maximumDiscreteObjects)
        let sorted = scene.objects.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.isFoldable != rhs.isFoldable { return !lhs.isFoldable }
            return lhs.id < rhs.id
        }
        var discrete: [AESpatialObject] = []
        var folded: [AESpatialObject] = []
        for object in sorted {
            if discrete.count < budget || !object.isFoldable {
                discrete.append(object)
            } else {
                folded.append(object)
            }
        }
        let gain = folded.isEmpty ? 1 : 1 / Double(folded.count).squareRoot()
        return AESpatialRenderPlan(discreteObjects: discrete, foldedObjects: folded, foldGain: gain)
    }
}
