import Foundation
import AEFoundation
import AEFormat

// MARK: - Object anchor

/// What coordinate space an object's position is expressed in.
public enum AEObjectAnchor: String, Codable, Sendable, CaseIterable, Hashable {
    /// Fixed in the room; turns relative to the listener when the head rotates.
    case world
    /// Fixed relative to the listener's body; does not turn with the head.
    case listener
    /// Follows the head exactly (for UI cues and narration).
    case headLocked

    public var displayName: String {
        switch self {
        case .world: "World"
        case .listener: "Listener"
        case .headLocked: "Head Locked"
        }
    }
}

// MARK: - Spatial object

/// One audio object in a scene. Gain, distance and spread are all real parameters; nothing is
/// inferred from a display name.
public struct AESpatialObject: Codable, Sendable, Hashable, Identifiable {
    public var id: UInt16
    public var name: String
    /// Stream that feeds this object; 0 means the object is part of the bed.
    public var streamID: UInt16
    public var position: AESphericalPosition
    public var gainDB: Double
    /// 0° = point source, 360° = fully diffuse.
    public var spreadDegrees: Double
    public var anchor: AEObjectAnchor
    /// 0 (background) … 255 (foreground). Used for object-count prioritisation.
    public var priority: UInt8
    /// Whether the renderer may fold this object into the HOA bed when the budget is exceeded.
    public var isFoldable: Bool
    /// True when the object was derived from analysis rather than authored by the artist.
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

    /// Direction after listener/head rotation. Head-locked objects never rotate.
    public func effectivePosition(yaw: Double, pitch: Double, roll: Double) -> AESphericalPosition {
        switch anchor {
        case .headLocked, .listener:
            return position
        case .world:
            return AECoordinates.rotated(position, yaw: yaw, pitch: pitch, roll: roll)
        }
    }
}

// MARK: - Scene graph

/// A complete 3D scene: bed objects, authored objects and their automation.
public struct AESceneGraph: Codable, Sendable, Hashable {
    public var name: String
    public var objects: [AESpatialObject]
    /// Automation tracks keyed by object id, encoded with AEFormat's OTML model.
    public var automation: [AEObjectAutomation]
    public var distanceModel: AEDistanceModel
    /// HOA order used for the bed and for folded objects (1…3).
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

// MARK: - Prioritisation and folding

/// The result of fitting a scene into a discrete-object budget.
public struct AESpatialRenderPlan: Sendable, Hashable {
    public var discreteObjects: [AESpatialObject]
    public var foldedObjects: [AESpatialObject]
    /// Equal-power attenuation hint for folded objects (1/√n). The engine does not apply it
    /// blindly: it measures the summed bed and normalises it to the replaced objects' energy.
    public var foldGain: Double

    public init(discreteObjects: [AESpatialObject], foldedObjects: [AESpatialObject], foldGain: Double) {
        self.discreteObjects = discreteObjects
        self.foldedObjects = foldedObjects
        self.foldGain = foldGain
    }
}

public enum AEObjectPrioritiser {
    /// Selects the highest-priority objects that fit the budget. Objects that may not be folded
    /// (for example authored dialnorm anchors) always remain discrete.
    ///
    /// Folding is energy preserving: folded object gains are scaled by 1/√n so the bed's summed
    /// energy matches the sum of the individual objects, assuming decorrelated content.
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
