import SwiftUI

/// A connected silhouette has inward top shoulders, like the system notch.
/// Its content is inset below the physical camera area by the controller.
struct IslandSurfaceShape: Shape {
    var connected: Bool
    var cornerRadius: CGFloat
    var animatableData: CGFloat {
        get { cornerRadius }
        set { cornerRadius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard connected else {
            return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        }
        let shoulder = min(CGFloat(10), rect.width / 4, rect.height / 4)
        let bottom = min(cornerRadius, rect.height / 2)
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let top = rect.minY
        let floor = rect.maxY
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addQuadCurve(to: CGPoint(x: left, y: top + shoulder), control: CGPoint(x: left, y: top))
        path.addLine(to: CGPoint(x: left, y: floor - bottom))
        path.addQuadCurve(to: CGPoint(x: left + bottom, y: floor), control: CGPoint(x: left, y: floor))
        path.addLine(to: CGPoint(x: right - bottom, y: floor))
        path.addQuadCurve(to: CGPoint(x: right, y: floor - bottom), control: CGPoint(x: right, y: floor))
        path.addLine(to: CGPoint(x: right, y: top + shoulder))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: top), control: CGPoint(x: right, y: top))
        path.closeSubpath()
        return path
    }
}
