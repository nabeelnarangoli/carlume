import SceneKit
import UIKit
import simd

/// Builds and animates the 3D car.
///
/// The car is drawn from simple shapes (no downloaded model), so it works for any
/// vehicle profile: the body outline changes with the body type, the engine shows the
/// right number of cylinders, and all-wheel / rear-wheel drive cars get a driveshaft
/// and rear differential.
///
/// Every part sits under a node named "part:<CarPart>", so a tap can find which part
/// was touched. Status colours, pulsing, spinning wheels and engine shake are applied
/// on SceneKit's render thread in `renderer(_:updateAtTime:)`. The SwiftUI side only
/// hands over plain values through `update(...)`, guarded by a lock.
final class Car3DController: NSObject, ObservableObject, SCNSceneRendererDelegate {
    let scene = SCNScene()
    let cameraNode = SCNNode()

    /// Values the SwiftUI view hands over. Read on the render thread.
    struct LiveState {
        var statuses: [CarPart: PartStatus] = [:]
        var speed: Double?
        var rpm: Double?
        var coolant: Double?
        var selected: CarPart?
        var xray = true
        var turntable = false
        var pendingProfile: VehicleProfile?
    }

    private let lock = NSLock()
    private var state = LiveState()

    // Everything below is touched only on the render thread (or in init, before any rendering).
    private let carRoot = SCNNode()
    private var partNodes: [CarPart: SCNNode] = [:]
    private var partMaterials: [CarPart: [(SCNMaterial, UIColor)]] = [:]
    private var markers: [CarPart: SCNNode] = [:]
    private var markerBaseY: Float = 2
    private var bodyMaterial = SCNMaterial()
    private var wireNode: SCNNode?
    private var wheelSpinners: [SCNNode] = []
    private var engineShake: SCNNode?
    private var pistons: [(node: SCNNode, baseY: Float, phase: Float)] = []
    private var fan: SCNNode?
    private var smoke: SCNParticleSystem?

    private var lastTime: TimeInterval?
    private var wheelAngle: Float = 0
    private var turnAngle: Float = 0
    private var fanAngle: Float = 0
    private var cyclePhase: Float = 0
    private var applied: (statuses: [CarPart: PartStatus], selected: CarPart?, xray: Bool)?

    private let wheelRadius: Float = 0.38

    override init() {
        super.init()
        scene.background.contents = UIColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 1)
        scene.rootNode.addChildNode(carRoot)
        addStage()
        build(VehicleStore.shared.profile)
    }

    // MARK: - Called from SwiftUI (main thread)

    func setProfile(_ profile: VehicleProfile) {
        lock.lock(); state.pendingProfile = profile; lock.unlock()
    }

    func update(statuses: [CarPart: PartStatus], speed: Double?, rpm: Double?, coolant: Double?,
                selected: CarPart?, xray: Bool, turntable: Bool) {
        lock.lock()
        state.statuses = statuses
        state.speed = speed
        state.rpm = rpm
        state.coolant = coolant
        state.selected = selected
        state.xray = xray
        state.turntable = turntable
        lock.unlock()
    }

    func resetCamera() {
        cameraNode.position = SCNVector3(5.4, 2.9, 6.3)
        cameraNode.look(at: SCNVector3(0, 0.75, 0))
    }

    /// Which part sits under a tap. In X-ray mode a tap on the body prefers the part inside it.
    static func part(at point: CGPoint, in view: SCNView, xray: Bool) -> CarPart? {
        let hits = view.hitTest(point, options: [
            SCNHitTestOption.searchMode: SCNHitTestSearchMode.all.rawValue,
            SCNHitTestOption.ignoreHiddenNodes: true,
        ])
        var sawBody = false
        for hit in hits {
            guard let part = part(of: hit.node) else { continue }
            if part == .body && xray { sawBody = true; continue }
            return part
        }
        return sawBody ? .body : nil
    }

    static func part(of node: SCNNode) -> CarPart? {
        var current: SCNNode? = node
        while let n = current {
            if let name = n.name {
                for prefix in ["part:", "marker:"] where name.hasPrefix(prefix) {
                    return CarPart(rawValue: String(name.dropFirst(prefix.count)))
                }
            }
            current = n.parent
        }
        return nil
    }

    // MARK: - Render loop

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        let s = state
        state.pendingProfile = nil
        lock.unlock()

        if let profile = s.pendingProfile { build(profile) }

        let dt = Float(lastTime.map { min(0.1, max(0, time - $0)) } ?? 0)
        lastTime = time
        let t = Float(time.truncatingRemainder(dividingBy: 10_000))

        // Wheels roll with road speed (forward is +X, so the angle goes negative).
        let metresPerSecond = Float(max(0, s.speed ?? 0)) / 3.6
        wheelAngle -= metresPerSecond / wheelRadius * dt
        for w in wheelSpinners { w.eulerAngles.z = wheelAngle }

        // Engine: shakes and pistons move while it runs. The piston motion is slowed
        // right down so it can be seen.
        let rpm = Float(max(0, s.rpm ?? 0))
        let running = rpm > 200
        if let shake = engineShake {
            if running {
                let amp = 0.002 + min(rpm, 6500) / 6500 * 0.006
                shake.position = SCNVector3(sin(t * 83) * amp, sin(t * 97 + 1) * amp, 0)
            } else {
                shake.position = SCNVector3(0, 0, 0)
            }
        }
        if running { cyclePhase += (2 + rpm / 600) * dt }
        for p in pistons {
            p.node.position.y = p.baseY + (running ? 0.025 * sin(cyclePhase * 2 * .pi + p.phase) : 0)
        }

        // Radiator fan: idles with the engine, runs fast when the coolant is hot.
        let coolant = Float(s.coolant ?? 0)
        let fanRate: Float = !running ? 0 : (coolant >= 100 ? 28 : (coolant >= 92 ? 12 : 4))
        fanAngle += fanRate * dt
        fan?.eulerAngles.x = fanAngle

        // Exhaust smoke follows engine speed.
        let birth = running ? CGFloat(6 + rpm / 200) : 0
        if let smoke = smoke, abs(smoke.birthRate - birth) > 0.5 { smoke.birthRate = birth }

        if s.turntable {
            turnAngle += 0.25 * dt
            carRoot.eulerAngles.y = turnAngle
        }

        // Colours and focus only change when the status changes; the glow pulses every frame.
        if applied == nil || applied!.statuses != s.statuses || applied!.selected != s.selected || applied!.xray != s.xray {
            applyStatic(s)
            applied = (s.statuses, s.selected, s.xray)
        }
        pulse(s, t: t)
    }

    // MARK: - Status colours

    static func color(_ status: PartStatus) -> UIColor {
        switch status {
        case .ok: return UIColor(red: 0.20, green: 0.85, blue: 0.40, alpha: 1)
        case .watch: return UIColor(red: 1.00, green: 0.62, blue: 0.10, alpha: 1)
        case .fault: return UIColor(red: 1.00, green: 0.18, blue: 0.16, alpha: 1)
        case .noData: return UIColor(white: 0.5, alpha: 1)
        }
    }

    private func applyStatic(_ s: LiveState) {
        for part in CarPart.allCases {
            let status = s.statuses[part] ?? .noData
            let color = Self.color(status)
            for (m, base) in partMaterials[part] ?? [] {
                m.diffuse.contents = (status == .fault || status == .watch) ? blend(base, color, 0.55) : base
                m.emission.contents = status == .noData ? UIColor.black : color
                m.emission.intensity = status == .ok ? 0.25 : 0
            }
            if let node = partNodes[part] {
                if let sel = s.selected, sel != part, part != .body {
                    node.opacity = 0.25
                } else {
                    node.opacity = 1
                }
            }
            if let marker = markers[part] {
                marker.isHidden = !(status == .fault || status == .watch)
                for child in marker.childNodes {
                    child.geometry?.firstMaterial?.diffuse.contents = color
                    child.geometry?.firstMaterial?.emission.contents = color
                }
            }
        }

        // Body: see-through in X-ray mode, solid paint otherwise. Tinted when the body
        // electrics have a fault.
        let bodyStatus = s.statuses[.body] ?? .noData
        let tint: UIColor = (bodyStatus == .fault || bodyStatus == .watch) ? Self.color(bodyStatus) : UIColor(red: 0.55, green: 0.75, blue: 1.0, alpha: 1)
        if s.xray {
            bodyMaterial.diffuse.contents = tint
            bodyMaterial.transparency = s.selected == .body ? 0.35 : 0.14
            bodyMaterial.writesToDepthBuffer = false
            bodyMaterial.isDoubleSided = true
            wireNode?.isHidden = false
            wireNode?.geometry?.firstMaterial?.diffuse.contents = tint
        } else {
            bodyMaterial.diffuse.contents = (bodyStatus == .fault || bodyStatus == .watch)
                ? blend(UIColor(white: 0.78, alpha: 1), tint, 0.5) : UIColor(white: 0.78, alpha: 1)
            bodyMaterial.transparency = s.selected != nil && s.selected != .body ? 0.25 : 1
            bodyMaterial.writesToDepthBuffer = !(s.selected != nil && s.selected != .body)
            bodyMaterial.isDoubleSided = false
            wireNode?.isHidden = true
        }
    }

    private func pulse(_ s: LiveState, t: Float) {
        for part in CarPart.allCases {
            let status = s.statuses[part] ?? .noData
            guard status == .fault || status == .watch else { continue }
            let speed: Float = status == .fault ? 6 : 2.5
            let wave = 0.5 + 0.5 * sin(t * speed)
            let intensity = CGFloat(status == .fault ? 0.35 + 0.9 * wave : 0.25 + 0.55 * wave)
            for (m, _) in partMaterials[part] ?? [] { m.emission.intensity = intensity }
            if let marker = markers[part] {
                marker.position.y = markerBaseY + 0.07 * sin(t * 3)
                marker.eulerAngles.y = t * 1.5
            }
        }
    }

    private func blend(_ a: UIColor, _ b: UIColor, _ f: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * f, green: g1 + (g2 - g1) * f, blue: b1 + (b2 - b1) * f, alpha: 1)
    }

    // MARK: - Stage: camera, lights, floor

    private func addStage() {
        let camera = SCNCamera()
        camera.fieldOfView = 40
        camera.zNear = 0.05
        camera.zFar = 100
        cameraNode.camera = camera
        cameraNode.name = "camera"
        scene.rootNode.addChildNode(cameraNode)
        resetCamera()

        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.intensity = 450
        ambient.light?.color = UIColor(white: 0.75, alpha: 1)
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
        scene.rootNode.addChildNode(key)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .omni
        rim.light?.intensity = 500
        rim.light?.color = UIColor(red: 0.5, green: 0.7, blue: 1, alpha: 1)
        rim.position = SCNVector3(-5, 4, -4)
        scene.rootNode.addChildNode(rim)

        let floor = SCNCylinder(radius: 3.8, height: 0.02)
        let floorMat = SCNMaterial()
        floorMat.diffuse.contents = UIColor(red: 0.09, green: 0.11, blue: 0.16, alpha: 1)
        floorMat.lightingModel = .blinn
        floor.materials = [floorMat]
        let floorNode = SCNNode(geometry: floor)
        floorNode.position = SCNVector3(0, -0.012, 0)
        scene.rootNode.addChildNode(floorNode)

        let ring = SCNTorus(ringRadius: 3.8, pipeRadius: 0.012)
        let ringMat = SCNMaterial()
        ringMat.diffuse.contents = UIColor.cyan
        ringMat.emission.contents = UIColor.cyan
        ringMat.emission.intensity = 0.6
        ring.materials = [ringMat]
        scene.rootNode.addChildNode(SCNNode(geometry: ring))
    }

    // MARK: - Building the car

    private struct Shape {
        let length: CGFloat, width: CGFloat, frontAxle: CGFloat, rearAxle: CGFloat, hood: CGFloat
        let upper: [CGPoint]          // outline from the front bumper over the roof to the rear
        var roof: CGFloat { upper.map(\.y).max() ?? 1.6 }
    }

    private func shape(for body: VehicleProfile.Body) -> Shape {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch body {
        case .suv:
            return Shape(length: 4.92, width: 1.98, frontAxle: 1.50, rearAxle: -1.55, hood: 1.05, upper: [
                p(2.46, 0.55), p(2.42, 0.88), p(2.15, 1.02), p(1.05, 1.12), p(0.25, 1.70),
                p(-1.95, 1.76), p(-2.38, 1.62), p(-2.46, 1.05), p(-2.46, 0.55)])
        case .sedan:
            return Shape(length: 4.85, width: 1.85, frontAxle: 1.45, rearAxle: -1.40, hood: 0.92, upper: [
                p(2.42, 0.50), p(2.38, 0.78), p(2.10, 0.90), p(0.90, 1.00), p(0.05, 1.42),
                p(-1.05, 1.45), p(-1.75, 1.05), p(-2.38, 0.98), p(-2.42, 0.50)])
        case .hatchback:
            return Shape(length: 4.20, width: 1.80, frontAxle: 1.30, rearAxle: -1.30, hood: 0.95, upper: [
                p(2.10, 0.50), p(2.06, 0.80), p(1.80, 0.92), p(0.85, 1.02), p(0.00, 1.48),
                p(-1.60, 1.50), p(-2.05, 1.20), p(-2.10, 0.50)])
        case .pickup:
            return Shape(length: 5.50, width: 2.00, frontAxle: 1.90, rearAxle: -1.75, hood: 1.18, upper: [
                p(2.75, 0.60), p(2.70, 1.00), p(2.40, 1.18), p(1.35, 1.25), p(0.70, 1.85),
                p(-0.60, 1.88), p(-0.70, 1.30), p(-2.70, 1.30), p(-2.75, 0.60)])
        case .van:
            return Shape(length: 5.10, width: 2.00, frontAxle: 1.60, rearAxle: -1.55, hood: 1.08, upper: [
                p(2.55, 0.55), p(2.50, 0.90), p(2.25, 1.05), p(1.60, 1.15), p(0.90, 1.80),
                p(-2.30, 1.85), p(-2.50, 1.70), p(-2.55, 0.55)])
        }
    }

    /// Side outline: underside with wheel arches, then the upper outline.
    private func outline(_ s: Shape) -> [CGPoint] {
        let bottom: CGFloat = 0.32
        let archR: CGFloat = 0.47
        let centreY = CGFloat(wheelRadius)
        let delta = CGFloat(asin(Double((centreY - bottom) / archR)))
        func arch(_ x: CGFloat) -> [CGPoint] {
            (0...14).map { i -> CGPoint in
                let a = (CGFloat.pi + delta) - (CGFloat.pi + 2 * delta) * CGFloat(i) / 14
                return CGPoint(x: x + archR * CGFloat(cos(Double(a))), y: centreY + archR * CGFloat(sin(Double(a))))
            }
        }
        var pts = [CGPoint(x: -s.length / 2, y: bottom)]
        pts += arch(s.rearAxle)
        pts += arch(s.frontAxle)
        pts.append(CGPoint(x: s.length / 2, y: bottom))
        pts += s.upper
        return pts
    }

    private func roundedPath(_ pts: [CGPoint], radius: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        let n = pts.count
        for i in 0..<n {
            let prev = pts[(i - 1 + n) % n], cur = pts[i], next = pts[(i + 1) % n]
            let d1 = ((prev.x - cur.x) * (prev.x - cur.x) + (prev.y - cur.y) * (prev.y - cur.y)).squareRoot()
            let d2 = ((next.x - cur.x) * (next.x - cur.x) + (next.y - cur.y) * (next.y - cur.y)).squareRoot()
            guard d1 > 0.0001, d2 > 0.0001 else { continue }
            let r = min(radius, d1 / 2, d2 / 2)
            let p1 = CGPoint(x: cur.x + (prev.x - cur.x) * r / d1, y: cur.y + (prev.y - cur.y) * r / d1)
            let p2 = CGPoint(x: cur.x + (next.x - cur.x) * r / d2, y: cur.y + (next.y - cur.y) * r / d2)
            if path.isEmpty { path.move(to: p1) } else { path.addLine(to: p1) }
            path.addQuadCurve(to: p2, controlPoint: cur)
        }
        path.close()
        path.flatness = 0.005
        return path
    }

    private func build(_ profile: VehicleProfile) {
        carRoot.childNodes.forEach { $0.removeFromParentNode() }
        partNodes = [:]
        partMaterials = [:]
        markers = [:]
        wheelSpinners = []
        pistons = []
        engineShake = nil
        fan = nil
        smoke = nil
        applied = nil

        let s = shape(for: profile.body)
        let halfW = s.width / 2
        let fx = s.frontAxle, rx = s.rearAxle
        markerBaseY = Float(s.roof + 0.45)

        for part in CarPart.allCases {
            let node = SCNNode()
            node.name = "part:\(part.rawValue)"
            carRoot.addChildNode(node)
            partNodes[part] = node
        }

        buildBody(s)
        buildEngine(profile, s)

        // Cooling: radiator at the nose, fan behind it, hoses to the engine, coolant bottle.
        let cooling = partNodes[.cooling]!
        let radiatorX = s.length / 2 - 0.25
        let engineY = s.hood - 0.42
        add(box(0.06, 0.48, s.width - 0.55, m(.cooling, UIColor(red: 0.30, green: 0.45, blue: 0.62, alpha: 1))),
            to: cooling, at: SCNVector3(Float(radiatorX), Float(engineY + 0.05), 0))
        let fanNode = SCNNode()
        fanNode.position = SCNVector3(Float(radiatorX - 0.08), Float(engineY + 0.05), 0)
        let fanMat = m(.cooling, UIColor(white: 0.22, alpha: 1))
        let hub = SCNCylinder(radius: 0.05, height: 0.05)
        hub.materials = [fanMat]
        let hubNode = SCNNode(geometry: hub)
        hubNode.eulerAngles.z = .pi / 2
        fanNode.addChildNode(hubNode)
        for i in 0..<5 {
            let blade = SCNBox(width: 0.015, height: 0.2, length: 0.07, chamferRadius: 0.01)
            blade.materials = [fanMat]
            let b = SCNNode(geometry: blade)
            let a = Float(i) * 2 * .pi / 5
            b.position = SCNVector3(0, 0.11 * cos(a), 0.11 * sin(a))
            b.eulerAngles.x = -a
            fanNode.addChildNode(b)
        }
        cooling.addChildNode(fanNode)
        fan = fanNode
        let hoseMat = m(.cooling, UIColor(white: 0.12, alpha: 1))
        cooling.addChildNode(tube(from: v(radiatorX - 0.04, engineY + 0.22, 0.25), to: v(fx + 0.35, engineY + 0.15, 0.2), radius: 0.03, hoseMat))
        cooling.addChildNode(tube(from: v(radiatorX - 0.04, engineY - 0.12, -0.25), to: v(fx + 0.35, engineY - 0.1, -0.2), radius: 0.03, hoseMat))
        add(box(0.16, 0.18, 0.12, m(.cooling, UIColor(red: 0.85, green: 0.85, blue: 0.75, alpha: 1))),
            to: cooling, at: v(radiatorX - 0.15, s.hood - 0.15, halfW - 0.3))

        // Air intake: air box, tube and throttle body.
        let intake = partNodes[.intake]!
        let intakeMat = m(.intake, UIColor(white: 0.28, alpha: 1))
        add(box(0.32, 0.18, 0.3, intakeMat), to: intake, at: v(radiatorX - 0.35, s.hood - 0.2, -(halfW - 0.42)))
        intake.addChildNode(tube(from: v(radiatorX - 0.35, s.hood - 0.15, -(halfW - 0.55)), to: v(fx + 0.3, s.hood - 0.12, -0.1), radius: 0.05, intakeMat))
        let throttle = SCNCylinder(radius: 0.06, height: 0.08)
        throttle.materials = [m(.intake, UIColor(white: 0.7, alpha: 1))]
        let throttleNode = SCNNode(geometry: throttle)
        throttleNode.position = v(fx + 0.3, s.hood - 0.12, -0.1)
        throttleNode.eulerAngles.z = .pi / 2
        intake.addChildNode(throttleNode)

        // Fuel: tank ahead of the rear axle, line along the floor to the engine.
        let fuel = partNodes[.fuel]!
        let fuelMat = m(.fuel, UIColor(red: 0.36, green: 0.36, blue: 0.40, alpha: 1))
        let tankX = rx + 0.72
        add(box(0.85, 0.24, 0.75, fuelMat), to: fuel, at: v(tankX, 0.58, 0.25))
        fuel.addChildNode(tube(from: v(tankX + 0.42, 0.5, 0.45), to: v(fx - 0.05, engineY - 0.1, 0.35), radius: 0.015, m(.fuel, UIColor(red: 0.8, green: 0.55, blue: 0.2, alpha: 1))))
        let filler = SCNCylinder(radius: 0.05, height: 0.05)
        filler.materials = [fuelMat]
        let fillerNode = SCNNode(geometry: filler)
        fillerNode.position = v(tankX - 0.6, 0.95, halfW - 0.05)
        fillerNode.eulerAngles.x = .pi / 2
        fuel.addChildNode(fillerNode)

        // Exhaust: pipe from the engine to the back, catalyst, two O2 sensors, muffler, smoke.
        let exhaust = partNodes[.exhaust]!
        let pipeMat = m(.exhaust, UIColor(red: 0.62, green: 0.48, blue: 0.38, alpha: 1))
        let catX = fx - 0.45
        let pipeZ = -(Double(halfW) - 0.45)
        let tail = v(-s.length / 2 + 0.05, 0.30, pipeZ)
        exhaust.addChildNode(tube(from: v(fx - 0.1, engineY - 0.15, -0.2), to: v(catX + 0.3, 0.36, -0.25), radius: 0.035, pipeMat))
        // The muffler sits ahead of the rear axle; the tail pipe runs under the axle.
        exhaust.addChildNode(tube(from: v(catX - 0.3, 0.36, -0.25), to: v(rx + 0.95, 0.36, pipeZ), radius: 0.035, pipeMat))
        exhaust.addChildNode(tube(from: v(rx + 0.25, 0.30, pipeZ), to: tail, radius: 0.035, pipeMat))
        let cat = SCNCapsule(capRadius: 0.09, height: 0.62)
        cat.materials = [m(.exhaust, UIColor(white: 0.72, alpha: 1))]
        let catNode = SCNNode(geometry: cat)
        catNode.position = v(catX, 0.36, -0.25)
        catNode.eulerAngles.z = .pi / 2
        exhaust.addChildNode(catNode)
        let sensorMat = m(.exhaust, UIColor(red: 0.9, green: 0.8, blue: 0.3, alpha: 1))
        for x in [catX + 0.4, catX - 0.4] {
            let sensor = SCNSphere(radius: 0.035)
            sensor.materials = [sensorMat]
            add(SCNNode(geometry: sensor), to: exhaust, at: v(x, 0.42, -0.25))
        }
        let muffler = SCNCapsule(capRadius: 0.13, height: 0.7)
        muffler.materials = [pipeMat]
        let mufflerNode = SCNNode(geometry: muffler)
        mufflerNode.position = v(rx + 0.6, 0.36, pipeZ)
        mufflerNode.eulerAngles.z = .pi / 2
        exhaust.addChildNode(mufflerNode)
        let smokeSystem = makeSmoke()
        let emitter = SCNNode()
        emitter.position = tail
        emitter.addParticleSystem(smokeSystem)
        exhaust.addChildNode(emitter)
        smoke = smokeSystem

        // Transmission and drivetrain.
        let trans = partNodes[.transmission]!
        let transMat = m(.transmission, UIColor(red: 0.47, green: 0.44, blue: 0.40, alpha: 1))
        add(box(0.42, 0.34, 0.38, transMat), to: trans, at: v(fx - 0.12, engineY - 0.05, 0.45))
        let shaftMat = m(.transmission, UIColor(white: 0.35, alpha: 1))
        trans.addChildNode(tube(from: v(fx, Double(wheelRadius), -(halfW - 0.2)), to: v(fx, Double(wheelRadius), halfW - 0.2), radius: 0.03, shaftMat))
        if profile.drive != .fwd {
            trans.addChildNode(tube(from: v(fx - 0.3, Double(wheelRadius) + 0.02, 0.05), to: v(rx + 0.15, Double(wheelRadius), 0.0), radius: 0.035, shaftMat))
            let diff = SCNSphere(radius: 0.14)
            diff.materials = [transMat]
            add(SCNNode(geometry: diff), to: trans, at: v(rx, Double(wheelRadius), 0))
            trans.addChildNode(tube(from: v(rx, Double(wheelRadius), -(halfW - 0.2)), to: v(rx, Double(wheelRadius), halfW - 0.2), radius: 0.03, shaftMat))
        }

        // Battery with red and black terminals.
        let battery = partNodes[.battery]!
        let batteryX = radiatorX - 0.45
        add(box(0.3, 0.22, 0.18, m(.battery, UIColor(white: 0.10, alpha: 1))), to: battery, at: v(batteryX, s.hood - 0.22, halfW - 0.4))
        for (dz, color) in [(-0.05, UIColor.red), (0.05, UIColor(white: 0.2, alpha: 1))] {
            let post = SCNCylinder(radius: 0.022, height: 0.05)
            post.materials = [m(.battery, color)]
            add(SCNNode(geometry: post), to: battery, at: v(batteryX + 0.08, s.hood - 0.09, Double(halfW) - 0.4 + dz))
        }

        // Computers: engine computer under the hood, body module behind the dash, network line.
        let computer = partNodes[.computer]!
        let boardMat = m(.computer, UIColor(red: 0.15, green: 0.35, blue: 0.25, alpha: 1))
        let ecm = v(fx - 0.05, s.hood - 0.2, -(halfW - 0.25))
        let bcm = v(fx - 1.0, s.hood - 0.1, 0.35)
        add(box(0.26, 0.06, 0.2, boardMat), to: computer, at: ecm)
        add(box(0.26, 0.06, 0.2, boardMat), to: computer, at: bcm)
        computer.addChildNode(tube(from: ecm, to: bcm, radius: 0.012, m(.computer, UIColor(red: 0.95, green: 0.75, blue: 0.25, alpha: 1))))

        // Wheels: tyre, rim with spokes and brake disc spin together; the caliper stays put.
        let wheels = partNodes[.wheels]!
        let tyreMat = m(.wheels, UIColor(white: 0.07, alpha: 1))
        let rimMat = m(.wheels, UIColor(white: 0.78, alpha: 1))
        let discMat = m(.wheels, UIColor(white: 0.5, alpha: 1))
        let caliperMat = m(.wheels, UIColor(red: 0.75, green: 0.15, blue: 0.12, alpha: 1))
        for x in [fx, rx] {
            for side in [-1.0, 1.0] {
                let z = side * Double(halfW - 0.17)
                let mount = SCNNode()
                mount.position = v(x, Double(wheelRadius), z)
                wheels.addChildNode(mount)
                let spinner = SCNNode()
                mount.addChildNode(spinner)
                wheelSpinners.append(spinner)

                let tyre = SCNTube(innerRadius: 0.25, outerRadius: CGFloat(wheelRadius), height: 0.26)
                tyre.materials = [tyreMat]
                let tyreNode = SCNNode(geometry: tyre)
                tyreNode.eulerAngles.x = .pi / 2
                spinner.addChildNode(tyreNode)
                let rim = SCNCylinder(radius: 0.25, height: 0.22)
                rim.materials = [rimMat]
                let rimNode = SCNNode(geometry: rim)
                rimNode.eulerAngles.x = .pi / 2
                spinner.addChildNode(rimNode)
                for i in 0..<5 {
                    let spoke = SCNBox(width: 0.05, height: 0.44, length: 0.03, chamferRadius: 0.01)
                    spoke.materials = [tyreMat]
                    let sp = SCNNode(geometry: spoke)
                    sp.position.z = Float(side) * 0.12
                    sp.eulerAngles.z = Float(i) * .pi / 5
                    spinner.addChildNode(sp)
                }
                let disc = SCNCylinder(radius: 0.2, height: 0.025)
                disc.materials = [discMat]
                let discNode = SCNNode(geometry: disc)
                discNode.eulerAngles.x = .pi / 2
                discNode.position.z = Float(-side) * 0.14
                spinner.addChildNode(discNode)
                let caliper = SCNBox(width: 0.12, height: 0.08, length: 0.06, chamferRadius: 0.015)
                caliper.materials = [caliperMat]
                let caliperNode = SCNNode(geometry: caliper)
                caliperNode.position = SCNVector3(0.13, 0.12, Float(-side) * 0.14)
                mount.addChildNode(caliperNode)
            }
        }

        // Floating markers above any part with a problem.
        let markerSpots: [CarPart: SCNVector3] = [
            .engine: v(fx + 0.1, 0, 0), .cooling: v(radiatorX, 0, 0), .intake: v(radiatorX - 0.35, 0, -(halfW - 0.42)),
            .fuel: v(tankX, 0, 0.25), .exhaust: v(catX, 0, -0.25), .transmission: v(fx - 0.12, 0, 0.45),
            .battery: v(batteryX, 0, halfW - 0.4), .computer: v(fx - 0.4, 0, 0), .wheels: v(fx, 0, halfW - 0.17),
            .body: v(-0.4, 0, 0),
        ]
        for (part, spot) in markerSpots {
            let marker = SCNNode()
            marker.name = "marker:\(part.rawValue)"
            marker.position = SCNVector3(spot.x, markerBaseY, spot.z)
            let cone = SCNCone(topRadius: 0.09, bottomRadius: 0, height: 0.2)
            let ball = SCNSphere(radius: 0.07)
            for g in [cone as SCNGeometry, ball] {
                let mat = SCNMaterial()
                mat.diffuse.contents = UIColor.red
                mat.emission.contents = UIColor.red
                mat.emission.intensity = 0.8
                g.materials = [mat]
            }
            marker.addChildNode(SCNNode(geometry: cone))
            let ballNode = SCNNode(geometry: ball)
            ballNode.position.y = 0.17
            marker.addChildNode(ballNode)
            marker.isHidden = true
            carRoot.addChildNode(marker)
            markers[part] = marker
        }
    }

    private func buildBody(_ s: Shape) {
        let body = partNodes[.body]!
        let path = roundedPath(outline(s), radius: 0.14)
        let shell = SCNShape(path: path, extrusionDepth: s.width - 0.04)
        shell.chamferRadius = 0.05
        shell.chamferMode = .both
        bodyMaterial = SCNMaterial()
        bodyMaterial.lightingModel = .blinn
        bodyMaterial.specular.contents = UIColor(white: 0.9, alpha: 1)
        bodyMaterial.shininess = 0.6
        bodyMaterial.fresnelExponent = 1.5
        bodyMaterial.blendMode = .alpha
        shell.materials = [bodyMaterial]
        let shellNode = SCNNode(geometry: shell)
        shellNode.renderingOrder = 10        // after the parts inside, so they show through
        body.addChildNode(shellNode)

        let wire = SCNShape(path: path, extrusionDepth: s.width - 0.04)
        let wireMat = SCNMaterial()
        wireMat.fillMode = .lines
        wireMat.lightingModel = .constant
        wireMat.transparency = 0.18
        wireMat.writesToDepthBuffer = false
        wire.materials = [wireMat]
        let wireN = SCNNode(geometry: wire)
        wireN.renderingOrder = 11
        body.addChildNode(wireN)
        wireNode = wireN

        // Lights help tell front from back.
        let halfL = s.length / 2
        for side in [-1.0, 1.0] {
            let head = SCNBox(width: 0.04, height: 0.1, length: 0.32, chamferRadius: 0.02)
            let headMat = SCNMaterial()
            headMat.diffuse.contents = UIColor.white
            headMat.emission.contents = UIColor(red: 0.9, green: 0.95, blue: 1, alpha: 1)
            head.materials = [headMat]
            add(SCNNode(geometry: head), to: body, at: v(halfL - 0.02, Double(s.upper[1].y) - 0.08, side * Double(s.width / 2 - 0.3)))
            let tailLight = SCNBox(width: 0.04, height: 0.14, length: 0.28, chamferRadius: 0.02)
            let tailMat = SCNMaterial()
            tailMat.diffuse.contents = UIColor.red
            tailMat.emission.contents = UIColor.red
            tailLight.materials = [tailMat]
            add(SCNNode(geometry: tailLight), to: body, at: v(-halfL + 0.02, 1.0, side * Double(s.width / 2 - 0.25)))
        }
    }

    private func buildEngine(_ profile: VehicleProfile, _ s: Shape) {
        let engine = partNodes[.engine]!
        engine.position = v(s.frontAxle + 0.1, s.hood - 0.42, 0)
        let shake = SCNNode()
        engine.addChildNode(shake)
        engineShake = shake

        let count = max(2, min(profile.cylinders == 0 ? 4 : profile.cylinders, 12))
        let vee = count >= 6
        let perBank = vee ? (count + 1) / 2 : count
        let blockLength = CGFloat(perBank) * 0.13 + 0.14
        let blockMat = m(.engine, UIColor(red: 0.56, green: 0.58, blue: 0.62, alpha: 1))
        shake.addChildNode(box(vee ? 0.5 : 0.36, 0.4, blockLength, blockMat))
        let pulley = SCNCylinder(radius: 0.09, height: 0.04)
        pulley.materials = [m(.engine, UIColor(white: 0.3, alpha: 1))]
        let pulleyNode = SCNNode(geometry: pulley)
        pulleyNode.eulerAngles.x = .pi / 2
        pulleyNode.position = SCNVector3(0, -0.05, Float(blockLength / 2 + 0.03))
        shake.addChildNode(pulleyNode)

        let pistonMat = m(.engine, UIColor(white: 0.32, alpha: 1))
        let banks: [(x: Float, tilt: Float)] = vee ? [(-0.13, 0.4), (0.13, -0.4)] : [(0, 0)]
        // Firing order is only for looks: pistons in turn, offset across the banks.
        var index = 0
        for (b, bank) in banks.enumerated() {
            let inBank = b == 0 ? perBank : count - perBank
            for i in 0..<inBank {
                let z = Float(blockLength / 2) - 0.13 - Float(i) * 0.13
                let holder = SCNNode()
                holder.position = SCNVector3(bank.x, 0.2, z)
                holder.eulerAngles.z = bank.tilt
                let cyl = SCNCylinder(radius: 0.052, height: 0.16)
                cyl.materials = [pistonMat]
                let piston = SCNNode(geometry: cyl)
                piston.position.y = 0.08
                holder.addChildNode(piston)
                shake.addChildNode(holder)
                pistons.append((piston, 0.08, Float(index) * 2 * .pi / Float(count) * 2))
                index += 1
            }
        }
    }

    private func makeSmoke() -> SCNParticleSystem {
        let ps = SCNParticleSystem()
        ps.birthRate = 0
        ps.particleLifeSpan = 1.4
        ps.particleLifeSpanVariation = 0.4
        ps.particleVelocity = 0.5
        ps.particleVelocityVariation = 0.2
        ps.emittingDirection = SCNVector3(-1, 0.35, 0)
        ps.spreadingAngle = 18
        ps.particleSize = 0.05
        ps.particleSizeVariation = 0.03
        ps.particleColor = UIColor(white: 0.85, alpha: 0.35)
        ps.blendMode = .alpha
        ps.isAffectedByGravity = false
        let size = CGSize(width: 32, height: 32)
        ps.particleImage = UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }
        return ps
    }

    // MARK: - Small helpers

    private func m(_ part: CarPart, _ color: UIColor) -> SCNMaterial {
        let mat = SCNMaterial()
        mat.lightingModel = .blinn
        mat.diffuse.contents = color
        mat.specular.contents = UIColor(white: 0.5, alpha: 1)
        mat.shininess = 0.4
        partMaterials[part, default: []].append((mat, color))
        return mat
    }

    /// CGFloat values pass straight in (Swift converts CGFloat and Double for you).
    private func v(_ x: Double, _ y: Double, _ z: Double) -> SCNVector3 {
        SCNVector3(Float(x), Float(y), Float(z))
    }

    private func box(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat, _ mat: SCNMaterial) -> SCNNode {
        let g = SCNBox(width: x, height: y, length: z, chamferRadius: min(0.03, min(x, y, z) / 4))
        g.materials = [mat]
        return SCNNode(geometry: g)
    }

    private func add(_ node: SCNNode, to parent: SCNNode, at position: SCNVector3) {
        node.position = position
        parent.addChildNode(node)
    }

    private func tube(from a: SCNVector3, to b: SCNVector3, radius: CGFloat, _ mat: SCNMaterial) -> SCNNode {
        let start = simd_float3(a.x, a.y, a.z), end = simd_float3(b.x, b.y, b.z)
        let d = end - start
        let length = simd_length(d)
        let g = SCNCylinder(radius: radius, height: CGFloat(max(length, 0.001)))
        g.materials = [mat]
        let node = SCNNode(geometry: g)
        node.simdPosition = (start + end) / 2
        if length > 0.0001 {
            node.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: d / length)
        }
        return node
    }
}
