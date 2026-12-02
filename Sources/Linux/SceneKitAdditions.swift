#if os(Linux)
import SceneKit

// SceneKit calls the game makes that swift-scene's SceneKit doesn't have yet. Each belongs upstream in swift-scene;
// until then these stand in, and look the same in the game.

extension SCNNode {

    /// SceneKit merges the subtree into one node with one geometry, for fewer draw calls. swift-scene can't merge
    /// geometry yet, so this is a plain clone: the same look, with a draw call per piece.
    func flattenedClone() -> SCNNode {
        clone()
    }

    /// `vector`, a direction in this node's space, in `node`'s space (the world's when nil). Unlike a position it
    /// isn't moved by translation, but it is turned and scaled.
    func convertVector(_ vector: SCNVector3, to node: SCNNode?) -> SCNVector3 {
        let world = simdWorldTransform.transformDirection(SIMD3(vector.x, vector.y, vector.z))
        guard let node, let inverse = node.simdWorldTransform.inverse else {
            return SCNVector3(world.x, world.y, world.z)
        }
        let local = inverse.transformDirection(world)
        return SCNVector3(local.x, local.y, local.z)
    }
}

extension SCNNode {

    /// The node as it's shown. swift-scene's actions move the model values themselves, with no separate tree for
    /// the frame being drawn, so that's the node itself.
    var presentation: SCNNode { self }
}

extension SCNSceneRenderer {

    /// The area drawn into, in points: the view's bounds. The view is what the delegate is handed.
    var currentViewport: CGRect {
        CGRect(origin: .zero, size: (self as? SCNView)?.bounds.size ?? .zero)
    }
}

extension SCNBox {

    /// swift-scene draws boxes without their chamfer yet, so the number of its segments is kept nowhere.
    var chamferSegmentCount: Int {
        get { 1 }
        set {}
    }
}
#endif
