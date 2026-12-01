import AppKit

// ============ 配置（读取 ~/BreadDestroyer/config.json，缺哪项用默认值）============
let baseDir = NSHomeDirectory() + "/BreadDestroyer"
let cfg: [String: Any] = {
    guard let d = FileManager.default.contents(atPath: baseDir + "/config.json"),
          let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
    return j
}()
func str(_ k: String, _ d: String) -> String { (cfg[k] as? String) ?? d }
func num(_ k: String, _ d: Double) -> Double { (cfg[k] as? NSNumber)?.doubleValue ?? d }

// ============ 工具函数 ============
func emojiImage(_ s: String, size: CGFloat) -> NSImage {
    let font = NSFont.systemFont(ofSize: size * 0.8)
    let a = NSAttributedString(string: s, attributes: [.font: font])
    let img = NSImage(size: NSSize(width: size, height: size))
    img.lockFocus()
    let sz = a.size()
    a.draw(at: NSPoint(x: (size - sz.width) / 2, y: (size - sz.height) / 2))
    img.unlockFocus()
    return img
}

func loadImage(_ name: String) -> NSImage? {
    guard !name.isEmpty else { return nil }
    var p = (name as NSString).expandingTildeInPath
    if !p.hasPrefix("/") { p = baseDir + "/" + p }
    return NSImage(contentsOfFile: p)
}

func cg(_ img: NSImage) -> CGImage? {
    img.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

func noAnim(_ f: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    f()
    CATransaction.commit()
}

/// 桌面图标中心位置（Finder 坐标，左上角为原点）。只支持直接放在 ~/Desktop 的文件，其他情况返回 nil。
func desktopPosition(of path: String) -> CGPoint? {
    let desktop = NSHomeDirectory() + "/Desktop"
    guard (path as NSString).deletingLastPathComponent == desktop else { return nil }
    let name = (path as NSString).lastPathComponent
        .replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
    let script = "tell application \"Finder\" to get desktop position of item \"\(name)\" of desktop"
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", script]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    do { try p.run() } catch { return nil }
    p.waitUntilExit()
    let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    let nums = s.trimmingCharacters(in: .whitespacesAndNewlines)
        .split(separator: ",")
        .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
    guard nums.count == 2 else { return nil }
    return CGPoint(x: nums[0], y: nums[1])
}

func trash(_ path: String) {
    do { try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil) }
    catch { NSLog("移到废纸篓失败: \(error)") }
}

// ============ 动画主体 ============
final class Show {
    let screen = NSScreen.screens[0]
    let win: NSWindow
    let root: CALayer
    let group = CALayer()
    let flipLayer = CALayer()      // 只负责左右翻转
    let imageLayer = CALayer()     // 容器：负责摇摆、起伏、后仰
    let bodyLayer = CALayer()      // 身体（不含会动的腿）
    var legLayers: [CALayer] = []  // 会摆动的腿，每条绕自己的关节转
    var legParams: [(swing: CGFloat, lift: CGFloat, phase: CGFloat, tail: Bool)] = []
    let strideTime = num("stride", 0.42)               // 走一个完整步伐的秒数
    let showLabel = (cfg["showLabel"] as? Bool) ?? false
    let label = CATextLayer()

    let catSize = CGFloat(num("catSize", 120))
    let speed = num("walkSpeed", 380)
    let fireSeconds = num("fireSeconds", 2.2)
    let name = str("catName", "面包")
    let speech = str("speech", "")
    let fireEmoji = str("fireEmoji", "🔥")
    var queue: [String]
    let demo: Bool
    var facing: CGFloat = 1
    let aspect: CGFloat
    let walkCG: [CGImage]
    let fireCG: CGImage?
    let mouthX = CGFloat(num("mouthX", 0.30))
    let mouthY = CGFloat(num("mouthY", 0.47))
    let mouthForward = CGFloat(num("mouthForward", 0.1))
    let flip = (cfg["flip"] as? Bool) ?? true          // 需要左右翻转时为 true；正面照用 false
    let faceSign: CGFloat = ((cfg["spriteFacesLeft"] as? Bool) ?? false) ? -1 : 1   // 图片里的猫朝左则为 -1
    let lean = CGFloat(num("fireLean", 0.10))          // 喷火时向后仰的角度（弧度）
    var imgH: CGFloat { catSize * aspect }
    var groupH: CGFloat { imgH + 34 }

    init(paths: [String], demo: Bool) {
        self.queue = paths
        self.demo = demo

        // 小猫图片：walkFrames（走路帧）+ fireFrame（喷火帧）；没有就用 catImage 或 emoji
        var walkImgs = ((cfg["walkFrames"] as? [String]) ?? []).compactMap { loadImage($0) }
        if walkImgs.isEmpty {
            walkImgs = [loadImage(str("catImage", "")) ?? emojiImage(str("catEmoji", "🐱"), size: 256)]
        }
        if let b = loadImage(str("bodyFrame", "")) { walkImgs = [b] }   // 骨骼模式：身体图（不含摆动的腿）
        let w0 = walkImgs[0].size
        self.aspect = w0.width > 0 ? w0.height / w0.width : 1
        self.walkCG = walkImgs.compactMap { cg($0) }
        self.fireCG = loadImage(str("fireFrame", "")).flatMap { cg($0) }

        win = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.hasShadow = false
        win.level = .screenSaver
        win.ignoresMouseEvents = true
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        win.contentView = view
        root = view.layer!

        let scale = screen.backingScaleFactor
        group.bounds = CGRect(x: 0, y: 0, width: catSize, height: groupH)
        flipLayer.bounds = CGRect(x: 0, y: 0, width: catSize, height: imgH)
        flipLayer.anchorPoint = CGPoint(x: 0.5, y: 0)
        flipLayer.position = CGPoint(x: catSize / 2, y: 0)
        imageLayer.bounds = CGRect(x: 0, y: 0, width: catSize, height: imgH)
        imageLayer.anchorPoint = CGPoint(x: 0.5, y: 0)        // 以脚底中点为轴，方便摇摆/后仰
        imageLayer.position = CGPoint(x: catSize / 2, y: 0)
        bodyLayer.frame = CGRect(x: 0, y: 0, width: catSize, height: imgH)
        bodyLayer.contents = walkCG[0]
        bodyLayer.contentsGravity = .resizeAspect
        imageLayer.addSublayer(bodyLayer)
        for lg in ((cfg["legs"] as? [[String: Any]]) ?? []) {
            guard let img = loadImage((lg["image"] as? String) ?? ""), let c = cg(img) else { continue }
            let pv = (lg["pivot"] as? [NSNumber]) ?? []
            let px = pv.count == 2 ? CGFloat(pv[0].doubleValue) : 0.5
            let py = pv.count == 2 ? CGFloat(pv[1].doubleValue) : 0.5
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: catSize, height: imgH)
            l.anchorPoint = CGPoint(x: px, y: 1 - py)
            l.position = CGPoint(x: px * catSize, y: (1 - py) * imgH)
            l.contents = c
            l.contentsGravity = .resizeAspect
            if (lg["behind"] as? Bool) ?? false {
                imageLayer.insertSublayer(l, below: bodyLayer)     // 画在身体后面（远侧的腿、尾巴）
            } else {
                imageLayer.addSublayer(l)
            }
            legLayers.append(l)
            legParams.append((CGFloat((lg["swing"] as? NSNumber)?.doubleValue ?? 0.3),
                              CGFloat((lg["lift"] as? NSNumber)?.doubleValue ?? 8),
                              CGFloat((lg["phase"] as? NSNumber)?.doubleValue ?? 1),
                              (lg["kind"] as? String) == "tail"))
        }
        label.frame = CGRect(x: -40, y: imgH + 4, width: catSize + 80, height: 26)
        label.string = name
        label.fontSize = 15
        label.alignmentMode = .center
        label.foregroundColor = NSColor.white.cgColor
        label.backgroundColor = NSColor.black.withAlphaComponent(0.55).cgColor
        label.cornerRadius = 8
        label.contentsScale = scale
        label.isHidden = !showLabel
        flipLayer.addSublayer(imageLayer)
        group.addSublayer(flipLayer)
        group.addSublayer(label)
        root.addSublayer(group)
    }

    func start() {
        win.orderFrontRegardless()
        guard let first = queue.first else { NSApp.terminate(nil); return }
        let t = iconCenter(demo ? nil : first)
        noAnim { group.position = CGPoint(x: -catSize, y: groundY(t)) }
        next()
    }

    func iconCenter(_ path: String?) -> CGPoint {
        if let p = path, let pos = desktopPosition(of: p) {
            return CGPoint(x: pos.x, y: screen.frame.height - pos.y)
        }
        return CGPoint(x: screen.frame.width / 2, y: screen.frame.height / 2)
    }

    func groundY(_ target: CGPoint) -> CGFloat { target.y - 32 + groupH / 2 }

    func walk(to p: CGPoint, done: @escaping () -> Void) {
        let from = group.position
        let dist = hypot(p.x - from.x, p.y - from.y)
        let dur = max(0.4, Double(dist) / speed)
        noAnim { group.position = p }
        let a = CABasicAnimation(keyPath: "position")
        a.fromValue = NSValue(point: NSPoint(x: from.x, y: from.y))
        a.toValue = NSValue(point: NSPoint(x: p.x, y: p.y))
        a.duration = dur
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        group.add(a, forKey: "walk")
        let bob = CABasicAnimation(keyPath: "position.y")
        bob.fromValue = 0
        let rigged = !legLayers.isEmpty
        bob.toValue = rigged ? 5 : 8
        bob.duration = rigged ? strideTime / 2 : 0.16
        bob.autoreverses = true
        bob.repeatCount = .infinity
        imageLayer.add(bob, forKey: "bob")
        if walkCG.count == 1 && legLayers.isEmpty {   // 只有一张图、没有腿图层时，用左右摇摆模拟走路
            let wob = CABasicAnimation(keyPath: "transform.rotation.z")
            wob.fromValue = -0.07
            wob.toValue = 0.07
            wob.duration = 0.22
            wob.autoreverses = true
            wob.repeatCount = .infinity
            imageLayer.add(wob, forKey: "wobble")
        }
        if rigged { startGait() }
        if walkCG.count > 1 {
            let fa = CAKeyframeAnimation(keyPath: "contents")
            fa.values = walkCG
            fa.calculationMode = .discrete
            fa.duration = 0.34
            fa.repeatCount = .infinity
            imageLayer.add(fa, forKey: "frames")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + dur) {
            self.imageLayer.removeAnimation(forKey: "bob")
            self.imageLayer.removeAnimation(forKey: "frames")
            self.imageLayer.removeAnimation(forKey: "wobble")
            self.stopGait()
            done()
        }
    }

    /// 四肢步态：一个周期里先抬腿前摆(0~40%)，再着地向后蹬(40%~100%)；左右腿错开半个周期
    func startGait() {
        let T = strideTime
        let dir: CGFloat = faceSign < 0 ? 1 : -1       // 图片朝左：腿向前 = 逆时针的反方向
        for (i, l) in legLayers.enumerated() {
            let p = legParams[i]
            if p.tail {                                      // 尾巴：绕根部左右轻摆
                let sway = CABasicAnimation(keyPath: "transform.rotation.z")
                sway.fromValue = -p.swing
                sway.toValue = p.swing
                sway.duration = T
                sway.autoreverses = true
                sway.repeatCount = .infinity
                sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                l.add(sway, forKey: "gait")
                continue
            }
            let s = p.swing * dir
            let off: Double = p.phase < 0 ? T / 2 : 0
            let rot = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            rot.values = [s, -s, s]
            rot.keyTimes = [0, 0.4, 1]
            rot.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut), CAMediaTimingFunction(name: .linear)]
            rot.duration = T
            rot.repeatCount = .infinity
            rot.timeOffset = off
            l.add(rot, forKey: "gait")
            let y0 = l.position.y
            let lift = CAKeyframeAnimation(keyPath: "position.y")
            lift.values = [y0, y0 + p.lift, y0, y0]
            lift.keyTimes = [0, 0.2, 0.4, 1]
            lift.duration = T
            lift.repeatCount = .infinity
            lift.timeOffset = off
            l.add(lift, forKey: "lift")
        }
    }

    func stopGait() {
        for l in legLayers {
            l.removeAnimation(forKey: "gait")
            l.removeAnimation(forKey: "lift")
        }
    }

    func next() {
        guard !queue.isEmpty else { leave(); return }
        let path = queue.removeFirst()
        let target = iconCenter(demo ? nil : path)
        let icon = demo ? NSWorkspace.shared.icon(forFileType: "public.plain-text") : NSWorkspace.shared.icon(forFile: path)
        let offset = 32 + catSize * 0.5
        facing = group.position.x < target.x ? 1 : -1
        noAnim {
            flipLayer.setAffineTransform(flip ? CGAffineTransform(scaleX: facing * faceSign, y: 1) : .identity)
            label.string = name
        }
        let stop = CGPoint(x: target.x - facing * offset, y: groundY(target))
        walk(to: stop) {
            noAnim { self.label.string = self.speech.isEmpty ? self.name : "\(self.name)：\(self.speech)" }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.fire(path: path, target: target, icon: icon)
            }
        }
    }

    func emitter(emoji: String, at p: CGPoint, angle: CGFloat, range: CGFloat,
                 size: CGFloat, rate: Float, velocity: CGFloat, life: Float) -> CAEmitterLayer {
        let e = CAEmitterLayer()
        e.emitterPosition = p
        e.emitterShape = .point
        let c = CAEmitterCell()
        c.contents = cg(emojiImage(emoji, size: 64))
        c.birthRate = rate
        c.lifetime = life
        c.velocity = velocity
        c.velocityRange = velocity * 0.3
        c.emissionLongitude = angle
        c.emissionRange = range
        c.scale = size / 64
        c.scaleRange = size / 64 * 0.4
        c.alphaSpeed = -1.0 / life
        c.spin = 2
        c.spinRange = 3
        e.emitterCells = [c]
        root.addSublayer(e)
        return e
    }

    func fire(path: String, target: CGPoint, icon: NSImage) {
        // 1) 图标副本盖在原图标上，然后把真文件移到废纸篓
        let g = CALayer()
        g.frame = CGRect(x: target.x - 32, y: target.y - 32, width: 64, height: 64)
        let il = CALayer()
        il.frame = g.bounds
        il.contents = cg(icon)
        il.contentsGravity = .resizeAspect
        let tint = CALayer()
        tint.frame = g.bounds
        tint.backgroundColor = NSColor.black.cgColor
        tint.opacity = 0
        let m = CALayer()
        m.frame = g.bounds
        m.contents = cg(icon)
        m.contentsGravity = .resizeAspect
        tint.mask = m
        g.addSublayer(il)
        g.addSublayer(tint)
        root.insertSublayer(g, below: group)
        if !demo { trash(path) }

        // 2) 烧焦 + 抖动 + 缩小淡出
        let fs = fireSeconds
        let burn = CABasicAnimation(keyPath: "opacity")
        burn.fromValue = 0; burn.toValue = 0.9; burn.duration = fs * 0.8
        burn.fillMode = .forwards; burn.isRemovedOnCompletion = false
        tint.add(burn, forKey: "burn")
        let shake = CABasicAnimation(keyPath: "position.x")
        shake.fromValue = g.position.x - 3; shake.toValue = g.position.x + 3
        shake.duration = 0.05; shake.autoreverses = true; shake.repeatCount = .infinity
        g.add(shake, forKey: "shake")
        let begin = g.convertTime(CACurrentMediaTime(), from: nil) + fs * 0.55
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        fade.beginTime = begin; fade.duration = fs * 0.45
        fade.fillMode = .both; fade.isRemovedOnCompletion = false
        g.add(fade, forKey: "fade")
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 1; shrink.toValue = 0.6
        shrink.beginTime = begin; shrink.duration = fs * 0.45
        shrink.fillMode = .both; shrink.isRemovedOnCompletion = false
        g.add(shrink, forKey: "shrink")

        // 3) 小猫喷火（从嘴巴到图标）
        noAnim {
            if self.legLayers.isEmpty, let f = self.fireCG { self.bodyLayer.contents = f }
            // 向后仰，远离文件（翻转由 flipLayer 负责，这里只在图片自己的坐标系里转）
            self.imageLayer.setAffineTransform(CGAffineTransform(rotationAngle: self.flip ? self.lean * self.faceSign : self.lean * self.facing))
        }
        let mouthOff = flip ? facing * faceSign * mouthX : mouthX + facing * mouthForward
        let mouth = CGPoint(x: group.position.x + catSize * mouthOff,
                            y: group.position.y - groupH / 2 + imgH * mouthY)
        let dist = hypot(target.x - mouth.x, target.y - mouth.y)
        let ang = atan2(target.y - mouth.y, target.x - mouth.x)
        let breath = emitter(emoji: fireEmoji, at: mouth,
                             angle: ang, range: 0.2,
                             size: 46, rate: 45, velocity: dist / 0.5, life: 0.55)
        // 4) 图标上燃起火焰
        var blaze: CAEmitterLayer?
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            blaze = self.emitter(emoji: self.fireEmoji, at: target, angle: .pi / 2, range: 1.0,
                                 size: 40, rate: 30, velocity: 90, life: 0.8)
        }
        // 5) 收尾
        DispatchQueue.main.asyncAfter(deadline: .now() + fs * 0.85) {
            breath.birthRate = 0
            blaze?.birthRate = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + fs + 0.8) {
            breath.removeFromSuperlayer()
            blaze?.removeFromSuperlayer()
            g.removeFromSuperlayer()
            noAnim {
                if self.legLayers.isEmpty { self.bodyLayer.contents = self.walkCG[0] }
                self.imageLayer.setAffineTransform(.identity)
            }
            self.next()
        }
    }

    func leave() {
        noAnim { label.string = name }
        let x = facing > 0 ? screen.frame.width + catSize : -catSize
        walk(to: CGPoint(x: x, y: group.position.y)) { NSApp.terminate(nil) }
    }
}

// ============ 入口 ============
final class AppDelegate: NSObject, NSApplicationDelegate {
    var show: Show?
    func applicationDidFinishLaunching(_ n: Notification) {
        var args = Array(CommandLine.arguments.dropFirst())
        let demo = args.contains("--demo")
        args.removeAll { $0 == "--demo" }
        if demo { args = ["demo"] }
        guard !args.isEmpty else { NSApp.terminate(nil); return }
        show = Show(paths: args, demo: demo)
        show?.start()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
