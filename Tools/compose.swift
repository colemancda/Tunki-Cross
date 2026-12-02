// Composite preview: vehicles with randomized passengers + randomized paint, game camera/lights.
import SceneKit
import AppKit
import Metal

let dir = CommandLine.arguments[1]
let out = URL(fileURLWithPath: CommandLine.arguments[2])
var rng = SystemRandomNumberGenerator()
func load(_ n: String) -> SCNNode {
    let s = try! SCNScene(url: URL(fileURLWithPath: "\(dir)/\(n).usdz"))
    let w = SCNNode(); s.rootNode.childNodes.forEach { w.addChildNode($0.clone()) }; return w
}
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func repaint(_ node: SCNNode, _ map: [String: UInt32]) {
    node.enumerateHierarchy { n, _ in
        guard let g = n.geometry else { return }
        let g2 = g.copy() as! SCNGeometry
        g2.materials = g.materials.map { m in
            guard let name = m.name, let hex = map[name] else { return m }
            let m2 = m.copy() as! SCNMaterial; m2.diffuse.contents = color(hex); return m2
        }
        g2.materials.filter { $0.name == "glass" }.forEach { $0.transparency = 0.35; $0.writesToDepthBuffer = false }
        n.geometry = g2
    }
}
let motoSchemes: [[String: UInt32]] = [
    ["paint_body": 0x1E5BD6, "paint_roof": 0xFFE01A, "paint_trim": 0xC8102E],
    ["paint_body": 0xD62828, "paint_roof": 0xD62828, "paint_trim": 0xFFE01A],
    ["paint_body": 0x1E9E4A, "paint_roof": 0xFFE01A, "paint_trim": 0xF2F2F2],
    ["paint_body": 0xFFC21A, "paint_roof": 0x1E5BD6, "paint_trim": 0xC8102E],
]
let combiSchemes: [[String: UInt32]] = [
    ["paint_body": 0xF4F4F4, "paint_stripe": 0xC81E9C, "paint_trim": 0x1FA8A8],
    ["paint_body": 0x23C4C4, "paint_stripe": 0xFFC21A, "paint_trim": 0xE0157A],
    ["paint_body": 0xF4F4F4, "paint_stripe": 0x1E5BD6, "paint_trim": 0xFFC21A],
]
let ponchos: [UInt32] = [0xE3261C, 0x1E5BD6, 0x7B2D8E, 0x1E9E4A, 0xE07A10]
let skirts: [UInt32] = [0xE0157A, 0x1E9E4A, 0x7B2D8E, 0xE3261C, 0x1E5BD6]
func passenger() -> SCNNode {
    if Bool.random(using: &rng) {
        let p = load("passenger_man"); repaint(p, ["cloth_primary": ponchos.randomElement()!]); return p
    } else {
        let p = load("passenger_woman"); repaint(p, ["cloth_primary": skirts.randomElement()!, "cloth_hat": [0x6B4226, 0x2A2A2A, 0xF2F2F2].randomElement()!]); return p
    }
}

let scene = SCNScene()
scene.background.contents = NSColor(red: 0.62, green: 0.84, blue: 0.94, alpha: 1)
let seatsMoto: [SCNVector3] = [SCNVector3(0.32, 0.36, 0), SCNVector3(-0.42, 0.42, -0.14), SCNVector3(-0.42, 0.42, 0.14)]
let seatsCombi: [SCNVector3] = [SCNVector3(0.55, 0.45, -0.18), SCNVector3(-0.05, 0.45, -0.18), SCNVector3(-0.05, 0.45, 0.18), SCNVector3(-0.7, 0.45, -0.18), SCNVector3(-0.7, 0.45, 0.18)]
var z: Float = 2.0
for i in 0..<4 {
    let isCombi = i % 2 == 1
    let v = load(isCombi ? "combi_bus" : "mototaxi_blue")
    repaint(v, ["glass": 0x2A6F7A]); repaint(v, (isCombi ? combiSchemes : motoSchemes)[i % (isCombi ? 3 : 4)])
    let seats = isCombi ? seatsCombi : seatsMoto
    for (k, s) in seats.enumerated() where k == 0 || Int.random(in: 0..<100, using: &rng) < 65 {
        let p = passenger(); p.position = s; p.eulerAngles.y = -.pi / 2; v.addChildNode(p)
    }
    v.position = SCNVector3(Float(i % 2) * 3.2 - 1.6, 0, z)
    if i % 2 == 1 { z -= 1.3 }
    scene.rootNode.addChildNode(v)
}
let ground = SCNNode(geometry: SCNBox(width: 14, height: 0.3, length: 14, chamferRadius: 0))
let gm = SCNMaterial(); gm.diffuse.contents = color(0x8D6E63); gm.lightingModel = .physicallyBased
ground.geometry?.materials = [gm]; ground.position = SCNVector3(0, -0.15, 0); scene.rootNode.addChildNode(ground)
let cam = SCNCamera(); cam.usesOrthographicProjection = true; cam.orthographicScale = 2.6; cam.zNear = 0.1; cam.zFar = 100
let camNode = SCNNode(); camNode.camera = cam
let c = SCNVector3(0, 0.5, 1.2)
camNode.position = SCNVector3(c.x + 7.5, c.y + 11.5, c.z + 8.5); camNode.look(at: c); scene.rootNode.addChildNode(camNode)
let sun = SCNLight(); sun.type = .directional; sun.intensity = 1150; sun.castsShadow = true; sun.shadowMode = .deferred
sun.color = NSColor(red: 1.0, green: 0.96, blue: 0.88, alpha: 1)
let sunNode = SCNNode(); sunNode.light = sun; sunNode.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0); scene.rootNode.addChildNode(sunNode)
let amb = SCNLight(); amb.type = .ambient; amb.intensity = 480; amb.color = NSColor(red: 0.72, green: 0.85, blue: 0.92, alpha: 1)
let ambNode = SCNNode(); ambNode.light = amb; scene.rootNode.addChildNode(ambNode)
let r = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil); r.scene = scene; r.pointOfView = camNode
let img = r.snapshot(atTime: 0, with: CGSize(width: 1200, height: 900), antialiasingMode: .multisampling4X)
try NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: out)
print("wrote", out.path)
