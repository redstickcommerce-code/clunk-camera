import SwiftUI
import UniformTypeIdentifiers

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

struct Skin: Identifiable {
    let id: String
    let body, lit, deep, key, keyLow, ink, pop: Color

    static let all: [Skin] = [
        Skin(id: "Raspberry", body: Color(hex: 0xD8446F), lit: Color(hex: 0xF0799A), deep: Color(hex: 0x9C2349),
             key: Color(hex: 0xFFF1E6), keyLow: Color(hex: 0xE0BFAE), ink: Color(hex: 0x33101F), pop: Color(hex: 0x2DE0C8)),
        Skin(id: "Lagoon", body: Color(hex: 0x1498A8), lit: Color(hex: 0x4CC3CD), deep: Color(hex: 0x0A626F),
             key: Color(hex: 0xFFF3DC), keyLow: Color(hex: 0xDCC79F), ink: Color(hex: 0x06303A), pop: Color(hex: 0xFF6B5E)),
        Skin(id: "Chalk", body: Color(hex: 0xD9D5D0), lit: .white, deep: Color(hex: 0x6E6862),
             key: Color(hex: 0xFFFFFF), keyLow: Color(hex: 0xA9A29B), ink: Color(hex: 0x23212B), pop: Color(hex: 0xFF7A5C)),
        Skin(id: "Plum", body: Color(hex: 0x43284F), lit: Color(hex: 0x6B477A), deep: Color(hex: 0x26132F),
             key: Color(hex: 0xFFB3A1), keyLow: Color(hex: 0xD67F70), ink: Color(hex: 0x26132F), pop: Color(hex: 0xFFE066))
    ]
}

struct ContentView: View {
    @StateObject private var camera = Camera()
    @Environment(\.scenePhase) private var phase
    @AppStorage("skin") private var skinID = "Raspberry"
    @AppStorage("grid") private var grid = false
    @AppStorage("clicks") private var clicks = true
    @AppStorage("timer") private var timer = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var blink = false
    @State private var spot: CGPoint?
    @State private var showSettings = false

    private var skin: Skin { Skin.all.first { $0.id == skinID } ?? Skin.all[0] }

    var body: some View {
        VStack(spacing: 10) {
            topBar
            viewfinder
            looks
            dials
            deck
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(skin.body.ignoresSafeArea())
        .foregroundStyle(skin.ink)
        .font(.system(size: 14, weight: .semibold, design: .rounded))
        .overlay(alignment: .top) { noticeView }
        .sheet(isPresented: $showSettings) { SettingsView(camera: camera, skinID: $skinID, grid: $grid, clicks: $clicks) }
        .onAppear { Haptics.prepare() }
        .onChange(of: phase, initial: true) { _, now in
            if now == .active { camera.start() } else if now == .background { camera.stop() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 6) {
            Text("Clunk").font(.system(size: 23, weight: .heavy, design: .rounded)).foregroundStyle(skin.key)
            Spacer(minLength: 0)
            if camera.hasRAW { key(camera.raw, "RAW") { camera.raw.toggle() } label: { Text("RAW") } }
            if camera.hasTorch {
                key(camera.torch, "Light") { camera.toggleTorch() } label: { Image(systemName: "bolt.fill") }
            }
            key(timer > 0, "Self-timer") { timer = timer == 0 ? 3 : timer == 3 ? 10 : 0 } label: {
                if timer > 0 { Text("\(timer)s") } else { Image(systemName: "timer") }
            }
            key(false, "Photo shape") {
                let all = Camera.ratios.map(\.0)
                camera.ratio = all[((all.firstIndex(of: camera.ratio) ?? 0) + 1) % all.count]
            } label: { Text(camera.ratio) }
            key(false, "Switch camera") { camera.flip() } label: { Image(systemName: "arrow.triangle.2.circlepath") }
            key(false, "Settings") { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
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

    private var viewfinder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 26).fill(Color(hex: 0x120A10))
            GeometryReader { geo in
                ZStack {
                    Viewfinder(camera: camera, onVolumeButton: { shoot() })
                    if grid { Thirds().stroke(.white.opacity(0.5), lineWidth: 1).allowsHitTesting(false) }
                    if let spot {
                        RoundedRectangle(cornerRadius: 18).stroke(skin.pop, lineWidth: 3)
                            .frame(width: 60, height: 60).position(spot).allowsHitTesting(false)
                    }
                    if blink { Color.black.allowsHitTesting(false) }
                }
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    spot = point
                    Haptics.key()
                    camera.aim(at: CGPoint(x: point.x / geo.size.width, y: point.y / geo.size.height))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { if spot == point { spot = nil } }
                }
            }
            .aspectRatio(camera.ratioValue, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(7)

            VStack {
                Text(camera.readout)
                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
                    .opacity(camera.readout.isEmpty ? 0 : 1)
                Spacer()
                if !camera.front { lenses }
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

    private var lenses: some View {
        HStack(spacing: 4) {
            ForEach(Lens.allCases.filter { $0 != .ultra || camera.hasUltra }) { lens in
                Button {
                    Haptics.key()
                    camera.choose(lens)
                } label: {
                    Text(lens.rawValue).frame(width: 44, height: 44)
                        .background(camera.lens == lens ? Color.white : .clear, in: Circle())
                        .foregroundStyle(camera.lens == lens ? Color.black : .white)
                }
                .accessibilityLabel("\(lens.rawValue) lens")
            }
        }
        .padding(2)
        .background(.black.opacity(0.5), in: Capsule())
    }

    private var looks: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Look.all) { look in
                        let on = camera.lookID == look.id
                        Button {
                            Haptics.key()
                            if look.id == Look.lutID, camera.lutName == nil {
                                showSettings = true
                            } else {
                                camera.lookID = look.id
                                withAnimation { scroller.scrollTo(look.id, anchor: .center) }
                            }
                        } label: {
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(LinearGradient(colors: [Color(hex: look.swatch.0), Color(hex: look.swatch.1)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                    .frame(width: 28, height: 32)
                                Text(look.name)
                            }
                            .padding(.leading, 6).padding(.trailing, 14).frame(height: 44)
                            .background(on ? Color.white : skin.deep, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(on ? Color.black : .white)
                        }
                        .id(look.id)
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.horizontal, -12)
            .onAppear { scroller.scrollTo(camera.lookID, anchor: .center) }
        }
        .frame(height: 44)
    }

    private var dials: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(Dial.allCases) { dial in
                    let on = camera.dial == dial
                    Button {
                        Haptics.key()
                        camera.dial = dial
                    } label: {
                        VStack(spacing: 1) {
                            Text(dial.rawValue).font(.system(size: 13, weight: .medium, design: .rounded))
                            Text(camera.label(dial)).font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                        }
                        .frame(width: 78, height: 44)
                        .background(on ? skin.pop : .clear, in: RoundedRectangle(cornerRadius: 11))
                        .foregroundStyle(on ? Color.black : .white)
                    }
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(3)
        }
        .background(skin.deep, in: RoundedRectangle(cornerRadius: 14))
        .frame(height: 50)
    }

    private var deck: some View {
        HStack {
            Button {
                Haptics.key()
                if let url = URL(string: "photos-redirect://") { UIApplication.shared.open(url) }
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 18).fill(Color(hex: 0x120A10))
                    if let shot = camera.lastShot {
                        Image(uiImage: shot).resizable().scaledToFill()
                    } else {
                        Text("Photos").foregroundStyle(.white)
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(4)
                .background(skin.key, in: RoundedRectangle(cornerRadius: 22))
            }
            .accessibilityLabel("Open Photos")
            .frame(maxWidth: .infinity, alignment: .leading)

            Button { shoot() } label: { Color.clear.frame(width: 98, height: 98) }
                .buttonStyle(ShutterStyle(skin: skin))
                .accessibilityLabel("Take photo")

            Knob(camera: camera, skin: skin, clicks: clicks)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 112)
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

    private func shoot() {
        if countdownTask != nil {
            countdownTask?.cancel()
            countdownTask = nil
            countdown = nil
            return
        }
        guard timer > 0 else { return fire() }
        countdownTask = Task { @MainActor in
            for n in stride(from: timer, to: 0, by: -1) {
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
        Haptics.shutterFire()
        camera.shoot()
        blink = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { blink = false }
    }
}

struct Thirds: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let t = CGFloat(i) / 3
            p.move(to: CGPoint(x: r.width * t, y: 0))
            p.addLine(to: CGPoint(x: r.width * t, y: r.height))
            p.move(to: CGPoint(x: 0, y: r.height * t))
            p.addLine(to: CGPoint(x: r.width, y: r.height * t))
        }
        return p
    }
}

struct KeyStyle: ButtonStyle {
    let skin: Skin
    let on: Bool

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed || on
        return configuration.label
            .frame(minWidth: 42, minHeight: 42)
            .foregroundStyle(on ? Color.black : skin.ink)
            .background(on ? skin.pop : skin.key, in: RoundedRectangle(cornerRadius: 14))
            .offset(y: down ? 3 : 0)
            .background(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 14).fill(skin.keyLow).offset(y: 4)
            }
    }
}

struct ShutterStyle: ButtonStyle {
    let skin: Skin

    func makeBody(configuration: Configuration) -> some View {
        let down = configuration.isPressed
        return configuration.label
            .background(Circle().fill(skin.deep))
            .overlay {
                ZStack {
                    Circle().fill(skin.keyLow).offset(y: 7)
                    Circle().fill(RadialGradient(colors: [.white, skin.key, skin.keyLow], center: UnitPoint(x: 0.34, y: 0.26),
                                                 startRadius: 2, endRadius: 78))
                        .offset(y: down ? 6 : 0)
                }
                .frame(width: 76, height: 76).offset(y: -3)
            }
            .contentShape(Circle())
            .onChange(of: down) { _, now in if now { Haptics.shutterDown() } }
    }
}

/// The big knob. One haptic click per step, and a firm knock at each end stop.
struct Knob: View {
    @ObservedObject var camera: Camera
    let skin: Skin
    let clicks: Bool

    @State private var angle = 0.0
    @State private var lastTouch: Double?
    @State private var carry = 0.0
    @State private var atStop = false

    private let size: CGFloat = 104
    private let degreesPerStep = 13.0

    var body: some View {
        ZStack {
            Circle().fill(skin.deep).offset(y: 7)
            ZStack {
                Circle().fill(skin.keyLow)
                ForEach(0..<36, id: \.self) { i in
                    Capsule().fill(skin.key).frame(width: 5, height: 11).offset(y: -46).rotationEffect(.degrees(Double(i) * 10))
                }
                Circle().fill(skin.key).padding(11)
                Capsule().fill(skin.pop).frame(width: 8, height: 24).offset(y: -25)
            }
            .rotationEffect(.degrees(angle))
            Circle().fill(LinearGradient(colors: [.white.opacity(0.45), .clear, .black.opacity(0.18)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)).padding(11)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { moved(to: $0.location) }
                .onEnded { _ in lastTouch = nil }
        )
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            camera.reset()
            Haptics.endStop()
        })
        .accessibilityElement()
        .accessibilityLabel(camera.dial.rawValue)
        .accessibilityValue(camera.label(camera.dial))
        .accessibilityAdjustableAction { direction in
            if direction == .increment { step(1) } else if direction == .decrement { step(-1) }
        }
    }

    private func moved(to point: CGPoint) {
        let now = atan2(Double(point.y - size / 2), Double(point.x - size / 2)) * 180 / .pi
        guard let last = lastTouch else {
            lastTouch = now
            carry = 0
            atStop = false
            return
        }
        lastTouch = now
        var delta = now - last
        if delta > 180 { delta -= 360 }
        if delta < -180 { delta += 360 }
        carry += delta
        let steps = Int(carry / degreesPerStep)
        guard steps != 0 else { return }
        carry -= Double(steps) * degreesPerStep
        step(steps)
    }

    private func step(_ steps: Int) {
        if camera.turn(steps) {
            atStop = false
            angle += Double(steps) * degreesPerStep
            Haptics.tick(sound: clicks)
        } else if !atStop {
            atStop = true
            Haptics.endStop()
        }
    }
}

struct SettingsView: View {
    @ObservedObject var camera: Camera
    @Binding var skinID: String
    @Binding var grid: Bool
    @Binding var clicks: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Body colour", selection: $skinID) { ForEach(Skin.all) { Text($0.id).tag($0.id) } }
                    Toggle("Thirds grid", isOn: $grid)
                    Toggle("Date stamp", isOn: $camera.stamp)
                    Toggle("Knob click sound", isOn: $clicks)
                }
                Section {
                    Button(camera.lutName ?? "Load a .cube LUT") { picking = true }
                } footer: {
                    Text("Any 3D .cube file, up to 64 points. It fills the My LUT slot.")
                }
                if camera.hasRAW {
                    Section {
                        Toggle("Save RAW with each photo", isOn: $camera.raw)
                    } footer: {
                        Text("Adds an untouched DNG beside the graded photo. The look, crop and 2× zoom don’t change the DNG.")
                    }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .plainText]) { result in
                if case .success(let url) = result {
                    camera.loadLUT(url)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
