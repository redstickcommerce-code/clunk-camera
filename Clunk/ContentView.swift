import SwiftUI

struct ContentView: View {
    @StateObject private var camera = Camera()
    @Environment(\.scenePhase) private var phase
    @AppStorage("skin") private var skinID = "Raspberry"
    @AppStorage(Skin.customKey) private var customSkin = ""
    @AppStorage("gridStyle") private var grid = GridStyle.off
    @AppStorage("lastGrid") private var lastGrid = GridStyle.thirds
    @AppStorage("level") private var level = true
    @AppStorage("review") private var review = false
    @AppStorage("timer") private var timer = 0
    @AppStorage("leftWheel") private var leftWheel = ""
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var blink = false
    @State private var spot: CGPoint?
    @State private var showSettings = false
    @State private var showGallery = false
    @State private var focusing = false
    @State private var focusCarry: CGFloat = 0
    @State private var pinchStart: CGFloat?
    @State private var reviewing = false
    @State private var savedBrightness: CGFloat?

    private var skin: Skin { Skin.named(skinID, custom: customSkin) }
    /// The screen itself lights your face in selfie mode.
    private var selfieLight: Bool { camera.front && camera.flash == .torch }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            // AnyLayout keeps the same viewfinder alive while the phone turns.
            let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 10))
            layout {
                if wide { leftColumn } else { topBar.disabled(camera.recording) }
                viewfinder(wide: wide)
                if wide { rightColumn } else { panel }
            }
            .padding(.horizontal, wide ? 0 : 12)
            .padding(.vertical, 6)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background((selfieLight ? Color.white : skin.body).ignoresSafeArea())
        .foregroundStyle(skin.ink)
        .font(.system(size: 14, weight: .semibold, design: .rounded))
        .overlay(alignment: .top) { noticeView }
        .sheet(isPresented: $showSettings) { SettingsView(camera: camera) }
        .fullScreenCover(isPresented: $showGallery) { GalleryView(camera: camera, roll: camera.roll) }
        .onAppear { Haptics.prepare() }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active {
                camera.start()
                Motion.shared.start()
                UIApplication.shared.isIdleTimerDisabled = true
                takeRequested()
            } else if now == .background {
                camera.stop()
                Motion.shared.stop()
                UIApplication.shared.isIdleTimerDisabled = false
            }
            lightScreen(selfieLight && now == .active)
        }
        .onChange(of: selfieLight) { _, on in lightScreen(on) }
        .onChange(of: camera.lastShot) { _, shot in if review, !camera.video, shot != nil { showReview() } }
        .onReceive(NotificationCenter.default.publisher(for: Requested.changed)) { _ in takeRequested() }
    }

    // MARK: Keys

    @ViewBuilder private var keys: some View {
        if camera.video {
            key(camera.vhs, "VHS filter") { camera.vhs.toggle() } label: { Text("VHS") }
        } else if camera.hasRAW { key(camera.raw, "Save RAW") { camera.raw.toggle() } label: { Text("RAW") } }
        key(camera.flash != .off, "Flash, \(camera.flash.rawValue)") { camera.nextFlash() } label: {
            switch camera.flash {
            case .off: Image(systemName: "bolt.slash.fill")
            case .auto: Image(systemName: "bolt.badge.automatic.fill")
            case .on: Image(systemName: "bolt.fill")
            case .torch: Image(systemName: camera.front ? "sun.max.fill" : "flashlight.on.fill")
            }
        }
        key(timer > 0, "Self-timer") { timer = timer == 0 ? 3 : timer == 3 ? 10 : 0 } label: {
            if timer > 0 { Text("\(timer)s") } else { Image(systemName: "timer") }
        }
        key(false, "Photo shape") {
            let all = Camera.ratios.map(\.0)
            camera.ratio = all[((all.firstIndex(of: camera.ratio) ?? 0) + 1) % all.count]
        } label: { Text(camera.ratio) }
        key(false, "Settings") { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Text("Clunk").font(.system(size: 23, weight: .heavy, design: .rounded))
                .foregroundStyle(selfieLight ? skin.ink : skin.key).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            keys
        }
        .frame(height: 48)
    }

    private func key<L: View>(_ on: Bool, _ name: String, action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button {
            Haptics.key()
            action()
        } label: {
            label().font(.system(size: 13, weight: .bold, design: .rounded)).lineLimit(1).fixedSize()
        }
        .buttonStyle(KeyStyle(skin: skin, on: on))
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Viewfinder

    private func viewfinder(wide: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26).fill(Color(hex: 0x120A10))
            GeometryReader { geo in
                ZStack {
                    Viewfinder(camera: camera, onVolumeButton: { shoot() }, onTwoFingerTap: { toggleGrid() })
                    if grid != .off { GridLines(style: grid).stroke(.white.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
                    if level { LevelLine(color: skin.pop) }
                    if let spot {
                        RoundedRectangle(cornerRadius: 18).stroke(skin.pop, lineWidth: 3)
                            .frame(width: 60, height: 60).position(spot).allowsHitTesting(false)
                    }
                    if focusing { focusScale }
                    if reviewing, let shot = camera.lastShot {
                        Color.black.overlay { Image(uiImage: shot).resizable().scaledToFit() }.onTapGesture { reviewing = false }
                    }
                    if blink { (selfieLight ? Color.white : .black).allowsHitTesting(false) }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    spot = point
                    Haptics.key()
                    camera.aim(at: CGPoint(x: point.x / geo.size.width, y: point.y / geo.size.height))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if spot == point { spot = nil } }
                }
                .gesture(focusDrag)
                .simultaneousGesture(pinch)
            }
            .aspectRatio(wide ? 1 / camera.ratioValue : camera.ratioValue, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(7)

            VStack {
                HStack(alignment: .top) {
                    if camera.histogram > 0 {
                        HistogramView(scope: camera.scope)
                            .onTapGesture { camera.histogram = camera.histogram == 1 ? 2 : 0 }
                    }
                    Spacer(minLength: 0)
                    Text(camera.recording ? "●  \(camera.recorded / 60):\(String(format: "%02d", camera.recorded % 60))" : camera.readout)
                        .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
                        .background(camera.recording ? Color.red : .black.opacity(0.55), in: Capsule())
                        .opacity(camera.readout.isEmpty ? 0 : 1)
                        .allowsHitTesting(false)
                    if camera.histogram == 0 { Spacer(minLength: 0) }
                }
                Spacer()
                // A movie can't change camera halfway, but pinching still zooms.
                if !camera.recording { lenses }
            }
            .padding(16)

            if let countdown {
                Text("\(countdown)").font(.system(size: 120, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white).shadow(radius: 12).allowsHitTesting(false)
            }
            if let problem = camera.problem {
                Text(problem).multilineTextAlignment(.center).foregroundStyle(.white).padding(24)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 26).stroke(skin.deep, lineWidth: 3))
    }

    /// Lens buttons, plus the switch between the back camera and selfies.
    private var lenses: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                if camera.front {
                    if camera.zoom > 1.05 {
                        Button { camera.setZoom(1) } label: { Text(camera.zoomLabel).frame(minWidth: 44, minHeight: 44).padding(.horizontal, 4) }
                            .foregroundStyle(.white).accessibilityLabel("Reset zoom")
                    }
                } else {
                    ForEach(Lens.allCases.filter { $0 != .ultra || camera.hasUltra }) { lens in
                        let on = camera.lens == lens
                        Button {
                            Haptics.key()
                            camera.choose(lens)
                        } label: {
                            Text(on ? camera.zoomLabel : lens.rawValue).font(.system(size: 13, weight: .bold, design: .rounded))
                                .frame(width: 44, height: 44)
                                .background(on ? Color.white : .clear, in: Circle())
                                .foregroundStyle(on ? Color.black : .white)
                        }
                        .accessibilityLabel("\(lens.rawValue) times lens")
                    }
                }
            }
            .padding(2)
            .background(.black.opacity(camera.front && camera.zoom <= 1.05 ? 0 : 0.5), in: Capsule())

            Button {
                Haptics.key()
                camera.flip()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                    Text(camera.front ? "Back" : "Selfie")
                }
                .padding(.horizontal, 14).frame(height: 48)
                .background(camera.front ? skin.pop : .black.opacity(0.5), in: Capsule())
                .foregroundStyle(camera.front ? skin.onPop : .white)
            }
            .accessibilityLabel(camera.front ? "Switch to back camera" : "Switch to selfie camera")
        }
    }

    /// Near to far, shown while a finger slides up or down the picture.
    private var focusScale: some View {
        HStack {
            Spacer()
            GeometryReader { geo in
                let last = max(camera.labels(.focus).count - 1, 1)
                let place = CGFloat(camera.position[.focus] ?? 0) / CGFloat(last)
                ZStack(alignment: .top) {
                    Capsule().fill(.black.opacity(0.5)).frame(width: 6).frame(maxWidth: .infinity)
                    Text(camera.label(.focus)).font(.system(size: 13, weight: .bold, design: .rounded))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(skin.pop, in: Capsule()).foregroundStyle(skin.onPop)
                        .offset(y: (geo.size.height - 28) * (1 - place))
                }
            }
            .frame(width: 60)
        }
        .padding(.vertical, 60).padding(.trailing, 8)
        .allowsHitTesting(false)
    }

    private var focusDrag: some Gesture {
        DragGesture(minimumDistance: 18)
            .onChanged { touch in
                guard camera.canFocus, pinchStart == nil else { return }
                if !focusing {
                    // A sideways swipe isn't meant for focus.
                    guard abs(touch.translation.height) > abs(touch.translation.width) else { return }
                    focusing = true
                    focusCarry = touch.translation.height
                    if !camera.manual { camera.setManual(true) }
                    camera.dial = .focus
                }
                let steps = Int((focusCarry - touch.translation.height) / 8)
                guard steps != 0 else { return }
                focusCarry -= CGFloat(steps) * 8
                if camera.turn(.focus, steps) { Haptics.tick() }
            }
            .onEnded { _ in focusing = false }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchStart == nil { pinchStart = camera.zoom }
                camera.setZoom((pinchStart ?? 1) * value.magnification)
            }
            .onEnded { _ in pinchStart = nil }
    }

    private func toggleGrid() {
        Haptics.key()
        if grid == .off { grid = lastGrid } else { lastGrid = grid; grid = .off }
    }

    // MARK: Controls

    private var panel: some View {
        VStack(spacing: 10) {
            looks
            dials
            deck
        }
    }

    /// Width of the control columns either side of the picture when the phone is sideways.
    private static let column: CGFloat = 136

    /// Sideways, left hand: settings and the look.
    private var leftColumn: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(42), spacing: 5), count: 3), spacing: 8) { keys }.disabled(camera.recording)
            Spacer(minLength: 0)
            looks
            HStack {
                leftWheelView
                Spacer(minLength: 0)
                switches
            }
        }
        .frame(width: Self.column)
    }

    /// Sideways, right hand: the shutter at thumb height, with the value wheel below it.
    private var rightColumn: some View {
        VStack(spacing: 10) {
            dials
            Spacer(minLength: 0)
            shutter
            Spacer(minLength: 0)
            HStack {
                galleryButton
                Spacer(minLength: 0)
                rightWheelView
            }
        }
        .frame(width: Self.column)
    }

    private var looks: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(camera.looks) { look in
                        Button {
                            Haptics.key()
                            camera.lookID = look.id
                        } label: {
                            LookChip(look: look, on: camera.lookID == look.id, skin: skin)
                        }
                        .id(look.id)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onAppear { scroller.scrollTo(camera.lookID, anchor: .center) }
            .onChange(of: camera.lookID) { _, id in withAnimation { scroller.scrollTo(id, anchor: .center) } }
        }
        .frame(height: 44)
    }

    private var dials: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(camera.dials) { dial in
                        let on = camera.dial == dial
                        Button {
                            Haptics.key()
                            camera.dial = dial
                        } label: {
                            VStack(spacing: 1) {
                                Text(dial.rawValue).font(.system(size: 13, weight: .medium, design: .rounded))
                                Text(camera.label(dial)).font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                            }
                            .frame(width: 76, height: 44)
                            .background(on ? skin.pop : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .foregroundStyle(on ? skin.onPop : .white)
                        }
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .id(dial)
                    }
                }
                .padding(3)
            }
            .onAppear { scroller.scrollTo(camera.dial, anchor: .center) }
            .onChange(of: camera.dials) { _, _ in withAnimation { scroller.scrollTo(camera.dial, anchor: .center) } }
            .onChange(of: camera.dial) { _, dial in withAnimation { scroller.scrollTo(dial, anchor: .center) } }
        }
        .frame(height: 50)
        .background(skin.deep)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var deck: some View {
        HStack(spacing: 0) {
            leftWheelView
            Spacer(minLength: 4)
            galleryButton
            Spacer(minLength: 4)
            shutter
            Spacer(minLength: 4)
            switches
            Spacer(minLength: 4)
            rightWheelView
        }
        .frame(height: 112)
    }

    private var shutter: some View {
        Button { shoot() } label: { Color.clear.frame(width: 94, height: 94) }
            .buttonStyle(ShutterStyle(skin: skin, video: camera.video, recording: camera.recording))
            .accessibilityLabel(camera.recording ? "Stop recording" : camera.video ? "Record video" : "Take photo")
    }

    private var rightWheelView: some View {
        Wheel(skin: skin, name: camera.dial.rawValue, value: camera.label(camera.dial),
              step: { camera.turn(camera.dial, $0) }, reset: { camera.reset(camera.dial) })
    }

    @ViewBuilder private var leftWheelView: some View {
        if let dial = Dial(rawValue: leftWheel) {
            Wheel(skin: skin, name: dial.rawValue, value: camera.label(dial),
                  step: { camera.turn(dial, $0) }, reset: { camera.reset(dial) })
        } else {
            Wheel(skin: skin, name: "Look", value: Look.find(camera.lookID).name,
                  step: { camera.stepLook($0) }, reset: { camera.lookID = "plain" })
        }
    }

    private var galleryButton: some View {
        Button {
            Haptics.key()
            showGallery = true
        } label: {
            ZStack {
                Color(hex: 0x120A10)
                if let shot = camera.lastShot {
                    Image(uiImage: shot).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo.on.rectangle").foregroundStyle(.white)
                }
            }
            .frame(width: 52, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 11))
            .padding(3)
            .background(skin.key, in: RoundedRectangle(cornerRadius: 14))
        }
        .accessibilityLabel("Gallery")
        .disabled(camera.recording)
    }

    /// Photo or video above, Auto or Manual below.
    private var switches: some View {
        VStack(spacing: 10) {
            slide(camera.video, "Video mode") { camera.setVideo(!camera.video) } left: {
                Image(systemName: "camera.fill").font(.system(size: 13))
            } right: {
                Image(systemName: "video.fill").font(.system(size: 13))
            }
            .disabled(camera.recording)
            slide(camera.manual, "Manual controls") { camera.setManual(!camera.manual) } left: { Text("A") } right: { Text("M") }
        }
    }

    private func slide<L: View, R: View>(_ on: Bool, _ name: String, action: @escaping () -> Void,
                                         @ViewBuilder left: () -> L, @ViewBuilder right: () -> R) -> some View {
        let a = left(), b = right()
        return Button {
            Haptics.key()
            withAnimation(.snappy(duration: 0.15)) { action() }
        } label: {
            ZStack {
                Capsule().fill(on ? skin.pop : skin.deep)
                HStack(spacing: 0) {
                    a.frame(maxWidth: .infinity).opacity(on ? 0.55 : 0)
                    b.frame(maxWidth: .infinity).opacity(on ? 0 : 0.55)
                }
                .foregroundStyle(on ? skin.onPop : .white)
                Moulded(shape: Circle(), face: skin.key, side: skin.keyLow, depth: 2)
                    .overlay { ZStack { if on { b } else { a } }.fontWeight(.heavy) }
                    .frame(width: 34, height: 34)
                    .offset(x: on ? 10 : -10)
            }
            .frame(width: 58, height: 44)
        }
        .accessibilityLabel(name)
        .accessibilityValue(on ? "On" : "Off")
    }

    @ViewBuilder private var noticeView: some View {
        if let notice = camera.notice {
            Text(notice).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hex: 0x201018), in: Capsule()).padding(.top, 62)
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(2.6))
                    if !Task.isCancelled { camera.notice = nil }
                }
        }
    }

    // MARK: Taking the photo

    private func shoot() {
        guard !showGallery, !showSettings else { return }
        if camera.recording { return fire() }
        if countdownTask != nil {
            countdownTask?.cancel()
            countdownTask = nil
            countdown = nil
            return
        }
        guard timer > 0 else { return fire() }
        startCountdown(timer)
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask = Task { @MainActor in
            for n in stride(from: seconds, to: 0, by: -1) {
                countdown = n
                Haptics.key()
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            countdownTask = nil
            fire()
        }
    }

    private func fire() {
        guard camera.problem == nil else { return }
        reviewing = false
        Haptics.shutterFire()
        if camera.video { return camera.toggleRecording() }
        camera.shoot()
        blink = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { blink = false }
    }

    /// Carries out a photo asked for through Siri or the Action button once the camera is running.
    private func takeRequested() {
        guard let delay = Requested.delay else { return }
        Requested.delay = nil
        showGallery = false
        showSettings = false
        guard !camera.recording else { return }
        let switching = camera.video
        camera.setVideo(false)
        Task { @MainActor in
            if switching { try? await Task.sleep(for: .seconds(1)) }
            for _ in 0..<50 where camera.readout.isEmpty { try? await Task.sleep(for: .milliseconds(100)) }
            guard countdownTask == nil else { return }
            if delay > 0 { startCountdown(delay) } else { fire() }
        }
    }

    private func showReview() {
        reviewing = true
        let shot = camera.lastShot
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if camera.lastShot === shot { reviewing = false } }
    }

    private func lightScreen(_ on: Bool) {
        if on, savedBrightness == nil {
            savedBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1
        } else if !on, let old = savedBrightness {
            UIScreen.main.brightness = old
            savedBrightness = nil
        }
    }
}

// MARK: Parts

enum GridStyle: String, CaseIterable, Identifiable {
    case off = "Off", thirds = "3 × 3", quarters = "4 × 4", sixths = "6 × 4", phi = "Phi"
    var id: String { rawValue }

    /// Where lines fall across the long side and the short side.
    var lines: (long: [CGFloat], short: [CGFloat]) {
        func even(_ n: Int) -> [CGFloat] { (1..<n).map { CGFloat($0) / CGFloat(n) } }
        switch self {
        case .off: return ([], [])
        case .thirds: return (even(3), even(3))
        case .quarters: return (even(4), even(4))
        case .sixths: return (even(6), even(4))
        case .phi: return ([0.382, 0.618], [0.382, 0.618])
        }
    }
}

struct GridLines: Shape {
    let style: GridStyle

    func path(in r: CGRect) -> Path {
        var p = Path()
        let wide = r.width > r.height
        for t in wide ? style.lines.long : style.lines.short {
            p.move(to: CGPoint(x: r.width * t, y: 0))
            p.addLine(to: CGPoint(x: r.width * t, y: r.height))
        }
        for t in wide ? style.lines.short : style.lines.long {
            p.move(to: CGPoint(x: 0, y: r.height * t))
            p.addLine(to: CGPoint(x: r.width, y: r.height * t))
        }
        return p
    }
}

struct HistogramView: View {
    @ObservedObject var scope: Scope

    var body: some View {
        Canvas { context, size in
            let colors: [Color] = scope.lists.count == 1 ? [.white] : [.red, .green, .blue]
            context.blendMode = .plusLighter
            for (list, color) in zip(scope.lists, colors) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height))
                for (i, v) in list.enumerated() {
                    path.addLine(to: CGPoint(x: size.width * CGFloat(i) / CGFloat(max(list.count - 1, 1)),
                                             y: size.height * (1 - CGFloat(v))))
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(color.opacity(0.75)))
            }
        }
        .frame(width: 96, height: 44)
        .padding(5)
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
        .accessibilityLabel("Histogram")
    }
}

struct LookChip: View {
    let look: Look
    let on: Bool
    let skin: Skin

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 7)
                .fill(LinearGradient(colors: [Color(hex: look.swatch.0), Color(hex: look.swatch.1)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 28, height: 32)
            Text(look.name).lineLimit(1)
        }
        .padding(.leading, 6).padding(.trailing, 14).frame(height: 44)
        .background(on ? skin.pop : skin.deep, in: RoundedRectangle(cornerRadius: 12))
        .foregroundStyle(on ? skin.onPop : .white)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct KeyStyle: ButtonStyle {
    let skin: Skin
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || on
        return configuration.label
            .frame(minWidth: 42, minHeight: 42)
            .foregroundStyle(on ? skin.onPop : skin.ink)
            .offset(y: down ? 3 : 0)
            .background {
                Moulded(shape: RoundedRectangle(cornerRadius: 14), face: on ? skin.pop : skin.key,
                        side: on ? skin.pop.shaded(-0.3) : skin.keyLow, pressed: down)
            }
    }
}

struct ShutterStyle: ButtonStyle {
    let skin: Skin
    var video = false
    var recording = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        return configuration.label
            .background(Circle().fill(skin.deep))
            .overlay {
                Moulded(shape: Circle(), face: skin.key, side: skin.keyLow, depth: 7, pressed: down)
                    .overlay {
                        if video {
                            RoundedRectangle(cornerRadius: recording ? 7 : 17).fill(.red)
                                .frame(width: recording ? 28 : 34, height: recording ? 28 : 34)
                                .offset(y: down ? 6 : 0)
                        }
                    }
                    .frame(width: 74, height: 74).offset(y: -3)
                    .animation(.snappy(duration: 0.2), value: recording)
            }
            .contentShape(Circle())
            .onChange(of: down) { _, now in if now { Haptics.shutterDown() } }
    }
}
