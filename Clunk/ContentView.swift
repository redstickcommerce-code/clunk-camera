import SwiftUI

struct ContentView: View {
    @StateObject private var camera = Camera()
    @ObservedObject private var stance = Stance.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("skin") private var skinID = "Raspberry"
    @AppStorage(Skin.customKey) private var customSkin = ""
    @AppStorage("gridStyle") private var grid = GridStyle.thirds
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
    @State private var showTray = false
    @AppStorage("pickedBody") private var pickedBody = false
    @State private var showPicker = false
    /// The wheel being rolled, whose scale is on the picture.
    @State private var rolling: Rolling?
    @State private var rollingEnds: Task<Void, Never>?
    @State private var focusing = false
    @State private var focusCarry: CGFloat = 0
    @State private var pinchStart: CGFloat?
    @State private var reviewing = false
    @State private var savedBrightness: CGFloat?

    private var skin: Skin { Skin.named(skinID, custom: customSkin) }
    private var hold: Hold { stance.hold }
    /// The colour the controls are set into.
    private var ground: Color { selfieLight ? .white : skin.body }
    /// The screen itself lights your face in selfie mode.
    private var selfieLight: Bool { camera.front && camera.flash == .torch }

    var body: some View {
        GeometryReader { geo in
            // Laid out once at iPhone 13 size, then scaled, so every control keeps its place on any phone.
            let scale = min(min(geo.size.width, geo.size.height) / Self.face.width, max(geo.size.width, geo.size.height) / Self.face.height)
            controls
                .frame(width: Self.face.width, height: Self.face.height)
                .scaleEffect(scale)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .ignoresSafeArea()
        .background(LinearGradient(colors: [ground.shaded(0.05), ground, ground.shaded(-0.12)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        .foregroundStyle(skin.ink)
        .font(.system(size: 14, weight: .semibold, design: .rounded))
        .sheet(isPresented: $showSettings) { SettingsView(camera: camera) }
        .fullScreenCover(isPresented: $showGallery) { GalleryView(camera: camera, roll: camera.roll) }
        .fullScreenCover(isPresented: $showPicker, onDismiss: { pickedBody = true }) { BodyPicker() }
        .onChange(of: showGallery || showSettings) { _, open in ScreenLock.free(open) }
        .onChange(of: stance.hold, initial: true) { _, now in camera.held(now) }
        .onChange(of: camera.recording) { _, on in if !on { camera.held(stance.hold) } }
        .onAppear {
            Haptics.prepare()
            if !pickedBody { showPicker = true }
        }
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

    // MARK: The body

    private static let face = CGSize(width: 390, height: 844)
    private static let picture = CGSize(width: 327, height: 436)

    /// Three columns above and below the picture. Nothing moves when the phone turns; only the symbols do.
    private var controls: some View {
        ZStack {
            Text("Clunk").font(.system(size: 17, weight: .heavy, design: .rounded))
                .foregroundStyle(ground.shaded(-0.35)).position(x: 195, y: 62).accessibilityHidden(true)
            RoundKey(skin: skin, ground: ground, on: showTray, hold: hold, symbol: Text(Image(systemName: "slider.horizontal.3"))) {
                withAnimation(.snappy(duration: 0.2)) { showTray.toggle() }
            }
            .disabled(camera.recording)
            .accessibilityLabel("Controls").accessibilityValue(showTray ? "Open" : "Closed")
            .position(x: 68.5, y: 73)
            RoundKey(skin: skin, ground: ground, hold: hold, symbol: Text(camera.manual ? "M" : "A")) { camera.setManual(!camera.manual) }
                .accessibilityLabel("Manual controls").accessibilityValue(camera.manual ? "On" : "Off")
                .position(x: 68.5, y: 157)
            topWheel.position(x: 195, y: 135)
            FlashSlide(skin: skin, ground: ground, flash: camera.flash, symbol: flashSymbol, hold: hold) {
                if camera.toggleFlash() { Haptics.key() } else { Haptics.endStop() }
            }
            .position(x: 321.5, y: 115)

            viewfinder.frame(width: Self.picture.width, height: Self.picture.height).position(x: 195, y: 422)

            LensDrum(skin: skin, ground: ground, stops: camera.lensStops, now: camera.front ? nil : camera.lens,
                     zoom: camera.pinched ? camera.zoomLabel : nil, hold: hold) { camera.use($0) }
                .disabled(camera.recording)
                .position(x: 68.5, y: 686)
            galleryButton.position(x: 68.5, y: 769)
            shutter.position(x: 195, y: 728)
            rightWheel.position(x: 321.5, y: 728)
        }
        .animation(.snappy(duration: 0.25), value: hold)
    }

    private var flashSymbol: String {
        switch camera.flash {
        case .off: return "bolt.slash.fill"
        case .auto: return "bolt.badge.automatic.fill"
        case .on: return "bolt.fill"
        case .torch: return camera.front ? "sun.max.fill" : "flashlight.on.fill"
        }
    }

    /// Lays a view over the picture the right way up for how the phone is held.
    private func turned<V: View>(_ view: V) -> some View {
        let p = Self.picture
        return view
            .frame(width: hold.sideways ? p.height : p.width, height: hold.sideways ? p.width : p.height)
            .rotationEffect(hold.angle)
            .frame(width: p.width, height: p.height)
    }

    // MARK: The tray

    /// What the dedicated controls don't cover. Opens over the lower part of the picture.
    private var tray: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                mode("Photo", "camera.fill", on: !camera.video) { camera.setVideo(false) }
                mode("Video", "video.fill", on: camera.video) { camera.setVideo(true) }
            }
            if camera.video { reels }
            HStack(spacing: 0) { keys }
            looks
            dials
        }
        .padding(10)
        .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 16))
    }

    private func mode(_ name: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.key()
            action()
        } label: {
            Label(name, systemImage: icon).frame(maxWidth: .infinity).frame(height: 44)
                .background(on ? skin.pop : .white.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(on ? skin.onPop : .white)
        }
        .accessibilityLabel("\(name) mode").accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Which old camera the movie should look like.
    private var reels: some View {
        HStack(spacing: 5) {
            ForEach(Reel.allCases) { reel in
                let on = camera.reel == reel
                Button {
                    Haptics.key()
                    camera.reel = reel
                } label: {
                    Text(reel.rawValue).font(.system(size: 12, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(on ? skin.pop : .white.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                        .foregroundStyle(on ? skin.onPop : .white)
                }
                .accessibilityLabel("\(reel.rawValue) video").accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    @ViewBuilder private var keys: some View {
        if !camera.video, camera.hasRAW {
            key(camera.raw, "Save RAW") { camera.raw.toggle() } label: { Text("RAW") }
            Spacer(minLength: 0)
        }
        key(camera.flash != .off, "Flash mode, \(camera.flash.rawValue)") { camera.nextFlash() } label: { Image(systemName: flashSymbol) }
        Spacer(minLength: 0)
        key(timer > 0, "Self-timer") { timer = timer == 0 ? 3 : timer == 3 ? 10 : 0 } label: {
            if timer > 0 { Text("\(timer)s") } else { Image(systemName: "timer") }
        }
        Spacer(minLength: 0)
        key(false, "Photo shape") {
            let all = Camera.ratios.map(\.0)
            camera.ratio = all[((all.firstIndex(of: camera.ratio) ?? 0) + 1) % all.count]
        } label: { Text(camera.ratio) }
        Spacer(minLength: 0)
        key(false, "Settings") { showSettings = true } label: { Image(systemName: "gearshape.fill") }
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

    private var viewfinder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(hex: 0x120A10))
            GeometryReader { geo in
                ZStack {
                    Viewfinder(camera: camera, onVolumeButton: { shoot() }, onTwoFingerTap: { toggleGrid() })
                    if grid != .off { GridLines(style: grid).stroke(.white.opacity(0.35), lineWidth: 1).allowsHitTesting(false) }
                    if level { LevelLine(color: skin.pop).rotationEffect(hold.angle) }
                    if let spot {
                        RoundedRectangle(cornerRadius: 18).stroke(skin.pop, lineWidth: 3)
                            .frame(width: 60, height: 60).position(spot).allowsHitTesting(false)
                    }
                    if blink { (selfieLight ? Color.white : .black).allowsHitTesting(false) }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    guard !showTray else { return closeTray() }
                    spot = point
                    Haptics.key()
                    camera.aim(at: CGPoint(x: point.x / geo.size.width, y: point.y / geo.size.height))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if spot == point { spot = nil } }
                }
                .gesture(focusDrag)
                .simultaneousGesture(pinch)
            }
            .aspectRatio(camera.ratioValue, contentMode: .fit)

            turned(display)
            if let rolling, !showTray { scale(rolling).allowsHitTesting(false).transition(.opacity) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    /// Everything written on the picture.
    private var display: some View {
        ZStack {
            if let problem = camera.problem {
                Text(problem).multilineTextAlignment(.center).foregroundStyle(.white).padding(24).allowsHitTesting(false)
            }
            if focusing { focusScale }
            if reviewing, let shot = camera.lastShot {
                Color.black.overlay { Image(uiImage: shot).resizable().scaledToFit() }.onTapGesture { reviewing = false }
            }
            VStack(spacing: 6) {
                if camera.recording {
                    pill("●  \(camera.recorded / 60):\(String(format: "%02d", camera.recorded % 60))", .red)
                } else if let note = camera.meterNote {
                    pill(note, .black.opacity(0.55))
                }
                noticeView
                Spacer(minLength: 0)
                if showTray { tray } else if !reviewing { chips }
            }
            .padding(6)
            if let countdown {
                Text("\(countdown)").font(.system(size: 120, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white).shadow(radius: 12).allowsHitTesting(false)
            }
        }
    }

    private func pill(_ text: String, _ back: Color) -> some View {
        Text(text).font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
            .background(back, in: Capsule()).allowsHitTesting(false)
    }

    /// The settings along the bottom of the picture. The outlined one answers to the right wheel.
    private var shownDials: [Dial] {
        var list = camera.manual ? Dial.byHand : [.exposure]
        if camera.vintage { list.insert(.wear, at: 0) }
        if !list.contains(camera.dial) { list.insert(camera.dial, at: 0) }
        return list
    }

    private var chips: some View {
        VStack(alignment: .leading, spacing: 2) {
            // A full row of manual settings leaves no room beside it.
            if camera.histogram > 0, shownDials.count > 3 { histogram }
            HStack(alignment: .bottom, spacing: 4) {
                if camera.histogram > 0, shownDials.count <= 3, hold != .left { histogram }
                if hold != .left { Spacer(minLength: 0) }
                ForEach(shownDials) { chip($0) }
                if hold == .left { Spacer(minLength: 0) }
                if camera.histogram > 0, shownDials.count <= 3, hold == .left { histogram }
            }
        }
    }

    private var histogram: some View {
        HistogramView(scope: camera.scope)
            .onTapGesture { camera.histogram = camera.histogram == 1 ? 2 : 0 }
            .padding(.vertical, 5)
    }

    private func chip(_ dial: Dial) -> some View {
        let on = camera.dial == dial
        let auto = Dial.byHand.contains(dial) && camera.position[dial] == 0
        return Button {
            Haptics.key()
            camera.dial = dial
        } label: {
            HStack(spacing: 3) {
                Image(systemName: dial.icon).font(.system(size: 11, weight: .bold))
                Text(auto ? camera.live[dial] ?? camera.label(dial) : camera.label(dial))
                    .font(.system(size: 13, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.6)
            }
            .lineLimit(1).padding(.horizontal, 4)
            .frame(height: 33).frame(maxWidth: 76)
            .foregroundStyle(on ? skin.pop : .white.opacity(auto ? 0.75 : 1))
            .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
            .overlay { if on { RoundedRectangle(cornerRadius: 5).strokeBorder(skin.pop, lineWidth: 2) } }
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("\(camera.name(dial)) setting")
        .accessibilityValue(camera.label(dial))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Scales

    private enum Rolling { case top, right }

    private func show(_ wheel: Rolling) {
        if rolling != wheel { withAnimation(.easeOut(duration: 0.1)) { rolling = wheel } }
        rollingEnds?.cancel()
        rollingEnds = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.3)) { rolling = nil } }
        }
    }

    private var topDial: Dial? { Dial(rawValue: leftWheel) }
    /// In video, the top wheel rolls through the old cameras in place of the looks.
    private var topReel: Bool { camera.video && topDial == nil }

    /// Ticks beside the wheel that is rolling, with its name and value turned to stay readable.
    private func scale(_ wheel: Rolling) -> some View {
        let dial = wheel == .right ? camera.dial : topDial
        let reels = wheel == .top && topReel
        let place = dial.map { camera.position[$0] ?? 0 }
            ?? (reels ? Reel.allCases.firstIndex(of: camera.reel) : camera.looks.firstIndex { $0.id == camera.lookID }) ?? 0
        let title = dial.map { camera.name($0) } ?? (reels ? "Video" : "Look")
        let value = dial.map { camera.label($0) } ?? (reels ? camera.reel.rawValue : Look.find(camera.lookID).name)
        let count = dial.map { camera.labels($0).count } ?? (reels ? Reel.allCases.count : camera.looks.count)
        let side = hold.sideways
        // Text starts from the ticks: against the right edge, or hanging from the top one.
        let lean: HorizontalAlignment = wheel == .right ? (side ? .center : .trailing) : !side ? .center : hold == .left ? .leading : .trailing
        let words = VStack(alignment: lean, spacing: 0) {
            Text(title.uppercased()).font(.system(size: 14, weight: .medium, design: .monospaced))
            Text(value).font(.system(size: 25, weight: .heavy, design: .rounded))
        }
        .lineLimit(1).foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 3)
        .frame(width: 180, alignment: Alignment(horizontal: lean, vertical: .center))
        .rotationEffect(hold.angle)
        let p = Self.picture
        return ZStack {
            WheelScale(axis: wheel == .right ? .vertical : .horizontal, count: count,
                       position: place, home: dial?.home ?? 0, color: skin.pop)
                .position(wheel == .right ? CGPoint(x: p.width - 18, y: p.height / 2) : CGPoint(x: p.width / 2, y: 18))
            words.position(wheel == .right ? CGPoint(x: p.width - (side ? 62 : 128), y: p.height / 2)
                                           : CGPoint(x: p.width / 2, y: side ? 128 : 60))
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
                // Near and far follow the way the phone is held.
                let up = hold == .upright ? touch.translation.height : hold == .left ? -touch.translation.width : touch.translation.width
                let across = hold.sideways ? touch.translation.height : touch.translation.width
                if !focusing {
                    // A sideways swipe isn't meant for focus.
                    guard abs(up) > abs(across) else { return }
                    focusing = true
                    focusCarry = up
                    if !camera.manual { camera.setManual(true) }
                    camera.dial = .focus
                }
                let steps = Int((focusCarry - up) / 8)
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
                                Text(camera.name(dial)).font(.system(size: 13, weight: .medium, design: .rounded))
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

    private var shutter: some View {
        Button { shoot() } label: { Color.clear.frame(width: 156, height: 156) }
            .buttonStyle(ShutterStyle(skin: skin, ground: ground, video: camera.video, recording: camera.recording))
            .accessibilityLabel(camera.recording ? "Stop recording" : camera.video ? "Record video" : "Take photo")
    }

    private var rightWheel: some View {
        Wheel(color: skin.pop, ground: ground, size: CGSize(width: 73, height: 156), name: camera.name(camera.dial), value: camera.label(camera.dial),
              step: { camera.turn(camera.dial, $0) }, reset: { camera.reset(camera.dial) }, moved: { show(.right) })
    }

    @ViewBuilder private var topWheel: some View {
        let size = CGSize(width: 156, height: 118)
        if let dial = topDial {
            Wheel(axis: .horizontal, color: skin.keyLow, ground: ground, size: size, name: dial.rawValue, value: camera.label(dial),
                  step: { camera.turn(dial, $0) }, reset: { camera.reset(dial) }, moved: { show(.top) })
        } else if topReel {
            Wheel(axis: .horizontal, color: skin.keyLow, ground: ground, size: size, name: "Video style", value: camera.reel.rawValue,
                  step: { camera.stepReel($0) }, reset: { camera.reel = .clean }, moved: { show(.top) })
        } else {
            Wheel(axis: .horizontal, color: skin.keyLow, ground: ground, size: size, name: "Look", value: Look.find(camera.lookID).name,
                  step: { camera.stepLook($0) }, reset: { camera.lookID = "plain" }, moved: { show(.top) })
        }
    }

    private var galleryButton: some View {
        Button {
            Haptics.key()
            showGallery = true
        } label: {
            ZStack {
                Well(shape: Circle(), ground: ground)
                ZStack {
                    skin.dark
                    if let shot = camera.lastShot {
                        Image(uiImage: shot).resizable().scaledToFill()
                    } else {
                        Image(systemName: "photo.on.rectangle").foregroundStyle(.white)
                    }
                }
                .frame(width: 63, height: 63).clipShape(Circle())
                .rotationEffect(hold.angle)
            }
            .frame(width: 73, height: 73).contentShape(Circle())
        }
        .accessibilityLabel("Gallery")
        .disabled(camera.recording)
    }

    private func closeTray() { withAnimation(.snappy(duration: 0.2)) { showTray = false } }

    @ViewBuilder private var noticeView: some View {
        if let notice = camera.notice {
            Text(notice).foregroundStyle(.white).padding(.horizontal, 16).padding(.vertical, 10)
                .background(Color(hex: 0x201018), in: Capsule())
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(2.6))
                    if !Task.isCancelled { camera.notice = nil }
                }
        }
    }

    // MARK: Taking the photo

    private func shoot() {
        guard !showGallery, !showSettings, !showPicker else { return }
        if showTray { closeTray() }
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
        showPicker = false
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
        .frame(width: 70, height: 25)
        .overlay(alignment: .bottom) { Rectangle().fill(.white).frame(height: 1) }
        .padding(.horizontal, 3).padding(.vertical, 4)
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 5))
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
    let ground: Color
    var video = false
    var recording = false

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        return configuration.label
            .background(Well(shape: Circle(), ground: ground))
            .overlay {
                Moulded(shape: Circle(), face: skin.key, side: skin.keyLow.shaded(-0.15), depth: 6, pressed: down)
                    .overlay {
                        ZStack {
                            Circle().strokeBorder(skin.keyLow, lineWidth: 2).frame(width: 104, height: 104)
                            if video {
                                RoundedRectangle(cornerRadius: recording ? 9 : 27).fill(.red)
                                    .frame(width: recording ? 44 : 54, height: recording ? 44 : 54)
                            }
                        }
                        .offset(y: down ? 5 : 0)
                    }
                    .frame(width: 146, height: 146).offset(y: -3)
                    .animation(.snappy(duration: 0.2), value: recording)
            }
            .contentShape(Circle())
            .onChange(of: down) { _, now in if now { Haptics.shutterDown() } }
    }
}
