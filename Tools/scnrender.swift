// Offscreen SceneKit preview using the game's camera + lighting.
// usage: scnrender model.usdz out.png [rest|pose|front|frontpose]
import SceneKit
import AppKit
import Metal

let args = CommandLine.arguments
let url = URL(fileURLWithPath: args[1])
let out = URL(fileURLWithPath: args[2])
let pose = args.count > 3 && args[3].contains("pose")
let frontView = args.count > 3 && args[3].contains("front")

let scene = SCNScene()
scene.background.contents = NSColor(red: 0.62, green: 0.84, blue: 0.94, alpha: 1)

let model = try SCNScene(url: url, options: nil)
let holder = SCNNode()
for c in model.rootNode.childNodes { holder.addChildNode(c.clone()) }
scene.rootNode.addChildNode(holder)
var (mn, mx) = holder.boundingBox
holder.position.y = -mn.y  // stand models with a centered origin on the ground
mx.y -= mn.y; mn.y = 0
let size = max(mx.x - mn.x, mx.y - mn.y, mx.z - mn.z)

if pose {
    holder.childNode(withName: "leftWing", recursively: true)?.eulerAngles.z = -0.65
    holder.childNode(withName: "rightWing", recursively: true)?.eulerAngles.z = 0.65
    holder.enumerateChildNodes { n, _ in
        guard let name = n.name else { return }
        if name.hasPrefix("leg_front") { n.eulerAngles.x = 0.5 }
        if name.hasPrefix("leg_back") { n.eulerAngles.x = -0.5 }
        if name.hasPrefix("wheel") { n.eulerAngles.z = 0.5 }
    }
}

let ground = SCNNode(geometry: SCNBox(width: 8, height: 0.3, length: 8, chamferRadius: 0))
let gm = SCNMaterial(); gm.diffuse.contents = NSColor(red: 0x7C/255.0, green: 0xB3/255.0, blue: 0x42/255.0, alpha: 1)
gm.lightingModel = .physicallyBased; gm.roughness.contents = 0.85
ground.geometry?.materials = [gm]
ground.position = SCNVector3(0, -0.15, 0)
scene.rootNode.addChildNode(ground)

let cam = SCNCamera()
cam.usesOrthographicProjection = true
cam.orthographicScale = Double(size) * 0.85
cam.zNear = 0.1; cam.zFar = 100
let camNode = SCNNode(); camNode.camera = cam
let center = SCNVector3(0, (mn.y + mx.y) / 2, 0)
let dir = frontView ? SCNVector3(-7.0, 6.0, -9.0) : SCNVector3(7.5, 11.5, 11.0)
let len = sqrt(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z)
camNode.position = SCNVector3(center.x + dir.x / len * 20, center.y + dir.y / len * 20, center.z + dir.z / len * 20)
camNode.look(at: center)
scene.rootNode.addChildNode(camNode)

// No shadows: they hide the underside and feet of the model being checked.
let sun = SCNLight(); sun.type = .directional; sun.intensity = 1150; sun.castsShadow = false
sun.color = NSColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
let sunNode = SCNNode(); sunNode.light = sun
sunNode.eulerAngles = SCNVector3(-Float.pi / 3, frontView ? Float.pi + Float.pi / 5 : Float.pi / 5, 0)
scene.rootNode.addChildNode(sunNode)
let amb = SCNLight(); amb.type = .ambient; amb.intensity = 480
amb.color = NSColor(red: 0.72, green: 0.85, blue: 0.92, alpha: 1)
let ambNode = SCNNode(); ambNode.light = amb
scene.rootNode.addChildNode(ambNode)

let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
renderer.scene = scene
renderer.pointOfView = camNode
let img = renderer.snapshot(atTime: 0, with: CGSize(width: 512, height: 512), antialiasingMode: .multisampling4X)
let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
try rep.representation(using: .png, properties: [:])!.write(to: out)
print("wrote", out.path)
