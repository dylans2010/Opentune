import SwiftUI

/// One object on the spatial stage. Values come from the real scene; nothing is generated here.
public struct AESpatialStageObject: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var azimuthDegrees: Double
    public var elevationDegrees: Double
    public var distanceMeters: Double
    public var isBed: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        azimuthDegrees: Double,
        elevationDegrees: Double = 0,
        distanceMeters: Double = 1,
        isBed: Bool = false
    ) {
        self.id = id
        self.name = name
        self.azimuthDegrees = azimuthDegrees
        self.elevationDegrees = elevationDegrees
        self.distanceMeters = distanceMeters
        self.isBed = isBed
    }
}

/// A point on the normalized stage (0…1, origin top-left).
public struct AEStagePoint: Sendable, Hashable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public enum SpatialStageProjection {
    /// Orthographic listener-relative projection: +azimuth to the right, elevation upward.
    public static func project(azimuthDegrees: Double, elevationDegrees: Double) -> AEStagePoint {
        let azimuth = azimuthDegrees * .pi / 180
        let elevation = min(max(elevationDegrees, -90), 90) * .pi / 180
        let x = sin(azimuth) * cos(elevation)
        let y = sin(elevation)
        return AEStagePoint(x: 0.5 + 0.5 * x, y: 0.5 - 0.5 * y)
    }
}

/// Interactive stage showing object and listener orientation.
public struct SpatialStageVisualizerView: View {
    private let objects: [AESpatialStageObject]
    private let headYawDegrees: Double

    public init(objects: [AESpatialStageObject], headYawDegrees: Double = 0) {
        self.objects = objects
        self.headYawDegrees = headYawDegrees
    }

    public var body: some View {
        Canvas { context, size in
            let centre = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) / 2 - 12

            for ring in [0.35, 0.7, 1.0] {
                let rect = CGRect(
                    x: centre.x - radius * ring,
                    y: centre.y - radius * ring,
                    width: radius * 2 * ring,
                    height: radius * 2 * ring
                )
                context.stroke(Path(ellipseIn: rect), with: .color(.secondary.opacity(0.15)), lineWidth: 1)
            }

            // Listener.
            context.fill(
                Path(ellipseIn: CGRect(x: centre.x - 5, y: centre.y - 5, width: 10, height: 10)),
                with: .color(.accentColor)
            )

            for object in objects {
                let point = SpatialStageProjection.project(
                    azimuthDegrees: object.azimuthDegrees,
                    elevationDegrees: object.elevationDegrees
                )
                let x = centre.x + CGFloat(point.x - 0.5) * 2 * radius
                let y = centre.y + CGFloat(point.y - 0.5) * 2 * radius
                let marker = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
                context.fill(
                    Path(ellipseIn: marker),
                    with: .color(object.isBed ? .secondary : .primary)
                )
                context.draw(
                    Text(object.name).font(.caption2),
                    at: CGPoint(x: x, y: y - 12)
                )
            }
        }
        .frame(minHeight: 180)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Spatial stage with \(objects.count) objects at \(Int(headYawDegrees)) degrees")
    }
}
