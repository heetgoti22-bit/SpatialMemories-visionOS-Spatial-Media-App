import LayoutKit
import RealityKit
import simd

extension Entity {
    /// Fades the entity, then drops the opacity component once it is fully visible,
    /// because see-through layers are expensive to draw.
    func fade(to target: Float, duration: Double = 0.3, then finish: (@MainActor () -> Void)? = nil) {
        let start = components[OpacityComponent.self]?.opacity ?? 1
        components.set(OpacityComponent(opacity: start))
        let animation = FromToByAnimation<Float>(from: start, to: target, duration: duration,
                                                 timing: .easeInOut, bindTarget: .opacity)
        if let resource = try? AnimationResource.generate(with: animation) {
            playAnimation(resource)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            if target >= 1 {
                components.remove(OpacityComponent.self)
            } else {
                components.set(OpacityComponent(opacity: target))
            }
            finish?()
        }
    }

    func fadeOutAndRemove() {
        components.remove(InputTargetComponent.self)
        fade(to: 0) { [weak self] in self?.removeFromParent() }
    }
}

extension Transform {
    init(_ pose: CardPose, scale: Float = 1) {
        let axes = simd_float3x3(columns: (pose.right, pose.up, pose.forward))
        self.init(scale: SIMD3(repeating: scale), rotation: simd_quatf(axes), translation: pose.position)
    }
}

extension simd_float4x4 {
    var translation: SIMD3<Float> { SIMD3(columns.3.x, columns.3.y, columns.3.z) }
    var axisX: SIMD3<Float> { SIMD3(columns.0.x, columns.0.y, columns.0.z) }
    var axisY: SIMD3<Float> { SIMD3(columns.1.x, columns.1.y, columns.1.z) }
}
