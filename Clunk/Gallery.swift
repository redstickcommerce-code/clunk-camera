import AVKit
import PhotosUI
import SwiftUI

/// Recent shots, ready to reopen in the Lab.
struct GalleryView: View {
    @ObservedObject var camera: Camera
    @ObservedObject var roll: Roll
    @Environment(\.dismiss) private var dismiss
    @State private var favorites = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var open: String?
    @State private var showActivity = false

    private var shots: [Shot] { favorites ? roll.shots.filter(\.favorite) : roll.shots }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 3)], spacing: 3) {
                    ForEach(shots) { shot in
                        Button { open = shot.id } label: { Thumb(shot: shot, roll: roll) }
                            .accessibilityLabel("\(shot.isMovie ? "Video" : "Photo") from \(shot.date.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
                if shots.isEmpty {
                    ContentUnavailableView(favorites ? "No favourites yet" : "Nothing on the roll yet", systemImage: "photo.on.rectangle",
                                           description: Text(favorites ? "Tap the heart on a photo in the Lab." : "Take a photo, or bring one in with the + button."))
                        .padding(.top, 80)
                }
            }
            .navigationTitle("Roll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Camera") { dismiss() } }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { showActivity = true } label: { Image(systemName: "calendar") }.accessibilityLabel("Activity")
                    Button { favorites.toggle() } label: { Image(systemName: favorites ? "heart.fill" : "heart") }
                        .accessibilityLabel("Show favourites only")
                    PhotosPicker(selection: $picked, maxSelectionCount: 10, matching: .images) { Image(systemName: "plus") }
                        .accessibilityLabel("Bring in photos")
                }
            }
            .onChange(of: picked) { _, items in bringIn(items) }
            .sheet(isPresented: $showActivity) { ActivityView(roll: roll) }
            .navigationDestination(item: $open) { id in
                if let shot = roll.shots.first(where: { $0.id == id }), shot.isMovie {
                    MovieView(roll: roll, shot: shot)
                } else {
                    LabView(roll: roll, looks: camera.looks, heic: camera.heic, ids: shots.filter { !$0.isMovie }.map(\.id), id: id)
                }
            }
        }
    }

    private func bringIn(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        picked = []
        let roll = self.roll
        Task {
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                var edit = Edit()
                edit.ratio = 0
                let plain = edit
                await Task.detached {
                    let thumb = UIImage(data: data)?.preparingThumbnail(of: Roll.fit(data, side: 900))
                    roll.add(photo: data, dng: nil, thumb: thumb, edit: plain, natural: false, date: Date(), counts: false)
                }.value
            }
        }
    }
}

/// Plays a video from the roll.
struct MovieView: View {
    @ObservedObject var roll: Roll
    let shot: Shot
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var confirmDelete = false

    private var favorite: Bool { roll.shots.first { $0.id == shot.id }?.favorite == true }

    var body: some View {
        VideoPlayer(player: player)
            .background(.black)
            .navigationTitle("Video")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: roll.movie(shot)) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share")
                    Button {
                        guard var now = roll.shots.first(where: { $0.id == shot.id }) else { return }
                        now.favorite.toggle()
                        roll.update(now)
                    } label: { Image(systemName: favorite ? "heart.fill" : "heart") }.accessibilityLabel("Favourite")
                    Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }.accessibilityLabel("Delete")
                }
            }
            .confirmationDialog("Delete this video from the roll?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    player?.pause()
                    roll.delete(shot)
                    dismiss()
                }
            } message: {
                Text("Any copy in Photos stays there.")
            }
            .onAppear {
                if player == nil { player = AVPlayer(url: roll.movie(shot)) }
                player?.play()
            }
            .onDisappear { player?.pause() }
    }
}

private struct Thumb: View {
    let shot: Shot
    let roll: Roll
    @State private var image: UIImage?

    var body: some View {
        Color.gray.opacity(0.2)
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .bottomLeading) {
                if shot.isMovie { Image(systemName: "video.fill").foregroundStyle(.white).shadow(radius: 2).padding(6) }
            }
            .overlay(alignment: .bottomTrailing) {
                if shot.favorite { Image(systemName: "heart.fill").foregroundStyle(.white).shadow(radius: 2).padding(6) }
            }
            .task(id: shot) {
                let full = roll.thumbnail(shot)
                image = await full?.byPreparingThumbnail(ofSize: CGSize(width: 360, height: 360 * (full?.size.height ?? 1) / max(full?.size.width ?? 1, 1)))
            }
    }
}

private enum LabTab: String, CaseIterable, Identifiable {
    case exposure = "Exposure", style = "Style", tone = "Tone", color = "Color", crop = "Crop"
    var id: String { rawValue }
}

/// Changes a shot's look without touching the original.
struct LabView: View {
    @ObservedObject var roll: Roll
    let looks: [Look]
    let heic: Bool
    let ids: [String]
    @State var id: String

    @Environment(\.dismiss) private var dismiss
    @State private var edit = Edit()
    @State private var natural = false
    @State private var base: CIImage?
    @State private var baseKey = ""
    @State private var shown: UIImage?
    @State private var original: UIImage?
    @State private var comparing = false
    @State private var message: String?
    @State private var saving = false
    @State private var confirmDelete = false
    @State private var zoomStart: CGFloat?
    @State private var panStart: CGPoint?
    @State private var tab = LabTab.style
    /// The edit as it was when this photo opened, for the cross.
    @State private var before = Edit()
    @State private var beforeNatural = false
    private let accent = Color(hex: 0xF5B53F)

    private var shot: Shot? { roll.shots.first { $0.id == id } }
    private var place: Int { ids.firstIndex(of: id) ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                controls(short: wide).frame(width: wide ? 330 : nil)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .navigationTitle("Lab")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbarBackground(.black, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { saveCopy() } label: { Image(systemName: "square.and.arrow.down") }
                    .disabled(saving).accessibilityLabel("Save a copy to Photos")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { go(-1) } label: { Image(systemName: "chevron.left") }.disabled(place == 0).accessibilityLabel("Newer photo")
                Button { go(1) } label: { Image(systemName: "chevron.right") }.disabled(place >= ids.count - 1).accessibilityLabel("Older photo")
                Button { favorite() } label: { Image(systemName: shot?.favorite == true ? "heart.fill" : "heart") }.accessibilityLabel("Favourite")
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }.accessibilityLabel("Delete")
            }
        }
        .confirmationDialog("Delete this photo from the roll?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let shot { roll.delete(shot) }
                dismiss()
            }
        } message: {
            Text("Any copy in Photos stays there.")
        }
        .onChange(of: id, initial: true) { _, _ in
            edit = shot?.edit ?? Edit()
            natural = shot?.natural ?? false
            before = edit
            beforeNatural = natural
        }
        .task(id: RenderKey(id: id, natural: natural, edit: edit)) { await render() }
        .onDisappear { keep(id) }
    }

    private struct RenderKey: Equatable {
        let id: String
        let natural: Bool
        let edit: Edit
    }

    private var picture: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image = comparing ? original : shown {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
                VStack {
                    Spacer()
                    Text(message ?? "Hold to compare")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.black.opacity(0.6), in: Capsule())
                        .contentShape(Capsule())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in comparing = true }.onEnded { _ in comparing = false })
                }
                .padding(10)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { touch in
                        let start = panStart ?? CGPoint(x: edit.panX, y: edit.panY)
                        panStart = start
                        // Moves the picture under the frame, slower the further in you are.
                        let reach = max(edit.zoom - 1, 0.35)
                        edit.panX = min(max(start.x - touch.translation.width / geo.size.width * 2 / reach, -1), 1)
                        edit.panY = min(max(start.y - touch.translation.height / geo.size.height * 2 / reach, -1), 1)
                    }
                    .onEnded { _ in panStart = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let start = zoomStart ?? edit.zoom
                        zoomStart = start
                        edit.zoom = min(max(start * value.magnification, 1), Camera.maxZoom)
                    }
                    .onEnded { _ in zoomStart = nil }
            )
        }
    }

    /// `short` leaves out the tag, which there is no height for sideways.
    private func controls(short: Bool) -> some View {
        VStack(spacing: short ? 6 : 12) {
            if !short { Text(tag).font(.system(size: 15, weight: .medium, design: .monospaced)).lineLimit(1)
                .foregroundStyle(tab == .style ? .black : .white)
                .padding(.horizontal, 9).frame(height: 32)
                .background(tab == .style ? accent : .clear, in: RoundedRectangle(cornerRadius: 4))
                .accessibilityHidden(true) }
            tabs
            Group {
                switch tab {
                case .exposure: exposurePage
                case .style: stylePage
                case .tone: tonePage
                case .color: colorPage
                case .crop: cropPage
                }
            }
            .frame(height: 146, alignment: .top)
            HStack {
                corner("xmark", "Cancel changes", back: Color(white: 0.14), ink: .white) {
                    edit = before
                    natural = beforeNatural
                    dismiss()
                }
                Spacer()
                Button("Undo all") {
                    edit = shot?.taken ?? Edit()
                    natural = shot?.hasDNG ?? false
                }
                .foregroundStyle(.white.opacity(0.7))
                Spacer()
                corner("checkmark", "Keep changes", back: accent, ink: .black) { dismiss() }
            }
            .padding(.horizontal, 32)
        }
        .font(.system(size: 15, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .padding(.vertical, short ? 4 : 10)
    }

    private func corner(_ icon: String, _ name: String, back: Color, ink: Color, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.key()
            action()
        } label: {
            Image(systemName: icon).font(.system(size: 24, weight: .heavy)).foregroundStyle(ink)
                .frame(width: 64, height: 64).background(back, in: Circle())
        }
        .accessibilityLabel(name)
    }

    /// What the open page is set to.
    private var tag: String {
        switch tab {
        case .exposure: return String(format: "%+.1f", edit.exposure)
        case .style: return Look.find(edit.look).name.uppercased()
        case .tone: return "HDR " + ["OFF", "LOW", "MEDIUM", "HIGH"][min(max(edit.range, 0), 3)]
        case .color: return percent(Double(edit.warmth)) + " | " + percent(Double(edit.tint))
        case .crop: return String(format: "%.1f°", edit.straighten)
        }
    }

    private var tabs: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 24) {
                    ForEach(LabTab.allCases) { t in
                        Button(t.rawValue) {
                            Haptics.key()
                            tab = t
                        }
                        .font(.system(size: 21, weight: .heavy, design: .rounded))
                        .foregroundStyle(tab == t ? .white : .white.opacity(0.45))
                        .frame(height: 44)
                        .accessibilityAddTraits(tab == t ? .isSelected : [])
                        .id(t)
                    }
                }
                .padding(.horizontal, 24)
            }
            .onAppear { scroller.scrollTo(tab, anchor: .center) }
            .onChange(of: tab) { _, now in withAnimation { scroller.scrollTo(now, anchor: .center) } }
        }
        .frame(height: 44)
    }

    // MARK: Pages

    private var exposurePage: some View {
        VStack(spacing: 8) {
            ruler("Exposure", "plusminus", number($edit.exposure), -3...3, 0.1) { String(format: "%+.1f", $0) }
            if shot?.hasDNG == true { Toggle("Natural processing", isOn: $natural).tint(accent).padding(.horizontal, 24) }
        }
    }

    private var stylePage: some View {
        VStack(spacing: 8) {
            ScrollViewReader { scroller in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(looks) { look in
                            Button {
                                Haptics.key()
                                edit.look = look.id
                                withAnimation { scroller.scrollTo(look.id, anchor: .center) }
                            } label: { LookTile(look: look, on: edit.look == look.id) }
                                .accessibilityLabel(look.name)
                                .accessibilityAddTraits(edit.look == look.id ? .isSelected : [])
                                .id(look.id)
                        }
                    }
                    .padding(.horizontal, 24)
                }
                .onAppear { scroller.scrollTo(edit.look, anchor: .center) }
                .onChange(of: id) { _, _ in scroller.scrollTo(edit.look, anchor: .center) }
            }
            .frame(height: 88)
            ruler("Strength", "circle.lefthalf.filled", number($edit.strength), 0...1, 0.02, home: 1, percent)
        }
    }

    private var tonePage: some View {
        VStack(spacing: 14) {
            Picker("HDR", selection: $edit.range) {
                Text("HDR off").tag(0)
                Text("Low").tag(1)
                Text("Medium").tag(2)
                Text("High").tag(3)
            }
            .pickerStyle(.segmented).padding(.horizontal, 24)
            ruler("Grain", "circle.grid.3x3.fill", number($edit.grain), 0...1, 0.02, percent)
        }
    }

    private var colorPage: some View {
        VStack(spacing: 14) {
            ruler("Warmth", "thermometer.medium", number($edit.warmth), -1...1, 0.02, percent)
            ruler("Tint", "drop.fill", number($edit.tint), -1...1, 0.02, percent)
        }
    }

    private var cropPage: some View {
        VStack(spacing: 8) {
            Picker("Shape", selection: $edit.ratio) {
                Text("Original").tag(CGFloat(0))
                ForEach(Camera.ratios, id: \.0) { Text($0.0).tag($0.1) }
            }
            .pickerStyle(.segmented).padding(.horizontal, 24)
            ruler("Straighten", "level", $edit.straighten, -15...15, 0.5) { String(format: "%.1f°", $0) }
            HStack {
                Button { edit.turns = (edit.turns + 1) % 4 } label: { Label("Rotate", systemImage: "rotate.right") }
                Spacer()
                Button { edit.flip.toggle() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                Spacer()
                Button { edit.stamp.toggle() } label: { Label("Date", systemImage: edit.stamp ? "calendar.circle.fill" : "calendar") }
                    .foregroundStyle(edit.stamp ? accent : .white)
                    .accessibilityLabel("Date stamp").accessibilityAddTraits(edit.stamp ? .isSelected : [])
            }
            .frame(height: 44).padding(.horizontal, 24)
        }
    }

    private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))" }

    private func number(_ value: Binding<Float>) -> Binding<Double> {
        Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = Float($0) })
    }

    private func ruler(_ name: String, _ icon: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double,
                       home: Double = 0, _ text: @escaping (Double) -> String) -> some View {
        Ruler(name: name, icon: icon, value: value, range: range, step: step, home: home, text: text, color: accent)
            .padding(.horizontal, 16)
    }

    // MARK: Work

    private func render() async {
        guard let shot else { return }
        let wanted = "\(id)-\(natural)"
        let natural = self.natural
        let roll = self.roll
        if baseKey != wanted {
            shown = nil
            let small = await Task.detached { () -> CGImage? in
                guard let photo = roll.photo(shot), let image = Grader.open(photo: photo, dng: roll.dng(shot), natural: natural) else { return nil }
                let scale = min(1500 / max(image.extent.width, image.extent.height), 1)
                let fitted = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                return Grader.context.createCGImage(fitted, from: fitted.extent.integral, format: .RGBA8, colorSpace: Grader.p3)
            }.value
            if Task.isCancelled { return }
            guard let small else {
                message = "This photo couldn’t be opened"
                return
            }
            base = CIImage(cgImage: small)
            original = UIImage(cgImage: small)
            baseKey = wanted
        }
        guard let base else { return }
        let edit = self.edit
        let picture = await Task.detached { () -> UIImage? in
            let recipe = Recipe(edit)
            let image = Grader.grade(Grader.shape(base, edit), recipe)
            return Grader.context.createCGImage(image, from: image.extent, format: .RGBA8, colorSpace: Grader.p3).map { UIImage(cgImage: $0) }
        }.value
        if !Task.isCancelled, let picture { shown = picture }
    }

    /// Stores the current edit on the roll.
    private func keep(_ id: String) {
        guard var shot = roll.shots.first(where: { $0.id == id }), shot.edit != edit || shot.natural != natural else { return }
        shot.edit = edit
        shot.natural = natural
        let side = max(shown?.size.width ?? 1, shown?.size.height ?? 1)
        let thumb = shown.flatMap { $0.preparingThumbnail(of: CGSize(width: $0.size.width * 900 / side, height: $0.size.height * 900 / side)) }
        roll.update(shot, thumb: thumb)
    }

    private func go(_ by: Int) {
        let next = place + by
        guard ids.indices.contains(next) else { return }
        keep(id)
        id = ids[next]
    }

    private func favorite() {
        guard var shot else { return }
        shot.favorite.toggle()
        roll.update(shot)
    }

    private func saveCopy() {
        guard let shot else { return }
        saving = true
        keep(id)
        let edit = self.edit, natural = self.natural, heic = self.heic, roll = self.roll
        Task {
            let data = await Task.detached { () -> Data? in
                guard let photo = roll.photo(shot) else { return nil }
                return Grader.develop(photo: photo, dng: roll.dng(shot), natural: natural, recipe: Recipe(edit), heic: heic, date: shot.date)
            }.value
            guard let data else {
                saving = false
                say("That copy couldn’t be made")
                return
            }
            PhotoSaver.save(data, dng: nil) { problem in
                saving = false
                say(problem ?? "Saved to Photos")
            }
        }
    }

    private func say(_ text: String) {
        message = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { if message == text { message = nil } }
    }
}

/// A look as a little box of film.
private struct LookTile: View {
    let look: Look
    let on: Bool

    var body: some View {
        VStack(spacing: 0) {
            Color(hex: look.swatch.1).frame(height: 14)
            LinearGradient(colors: [Color(hex: look.swatch.0), Color(hex: look.swatch.1)], startPoint: .top, endPoint: .bottom)
            Text(look.name).font(.system(size: 11, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(.white).padding(.horizontal, 3).frame(maxWidth: .infinity).frame(height: 20).background(Color(white: 0.16))
        }
        .frame(width: 60, height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .padding(4)
        .overlay { if on { RoundedRectangle(cornerRadius: 11).strokeBorder(.white, lineWidth: 3) } }
    }
}

/// A year of shooting, and stickers for keeping at it.
struct ActivityView: View {
    @ObservedObject var roll: Roll
    @Environment(\.dismiss) private var dismiss

    private var stickers: [(name: String, icon: String, earned: Bool)] {
        let total = roll.total, best = roll.bestStreak
        return [("First photo", "camera.fill", total >= 1), ("3 days running", "flame.fill", best >= 3),
                ("7 days running", "sun.max.fill", best >= 7), ("30 days running", "moon.stars.fill", best >= 30),
                ("36 photos", "film", total >= 36), ("100 photos", "star.fill", total >= 100),
                ("500 photos", "trophy.fill", total >= 500), ("1,000 photos", "crown.fill", total >= 1000)]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack {
                        number(roll.total, "photos")
                        number(roll.streak, "day streak")
                        number(roll.bestStreak, "best streak")
                    }
                    year
                    Text("Stickers").font(.headline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92))], spacing: 16) {
                        ForEach(stickers, id: \.name) { s in
                            VStack(spacing: 6) {
                                Image(systemName: s.icon).font(.system(size: 28)).frame(width: 64, height: 64)
                                    .background(s.earned ? Skin.all[0].body : .gray.opacity(0.2), in: Circle())
                                    .foregroundStyle(s.earned ? .white : .gray)
                                Text(s.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(s.earned ? "Earned" : "Not earned yet")
                        }
                    }
                }
                .padding(18)
            }
            .fontDesign(.rounded)
            .navigationTitle("Activity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func number(_ value: Int, _ name: String) -> some View {
        VStack {
            Text("\(value)").font(.system(size: 30, weight: .heavy, design: .rounded))
            Text(name).font(.caption)
        }
        .frame(maxWidth: .infinity)
    }

    /// One square per day, one column per week, ending today.
    private var year: some View {
        let calendar = Calendar.current
        let today = Date()
        let past = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        let days = roll.days
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                ForEach(0..<53, id: \.self) { week in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { day in
                            let back = (52 - week) * 7 + past - day
                            let date = calendar.date(byAdding: .day, value: -back, to: today) ?? today
                            let count = back < 0 ? 0 : days[Roll.key(date)] ?? 0
                            RoundedRectangle(cornerRadius: 3)
                                .fill(count == 0 ? Color.gray.opacity(0.2) : Skin.all[0].body.opacity(min(0.4 + Double(count) * 0.12, 1)))
                                .frame(width: 13, height: 13)
                                .opacity(back < 0 ? 0 : 1)
                        }
                    }
                }
            }
        }
        .defaultScrollAnchor(.trailing)
        .accessibilityElement()
        .accessibilityLabel("Photos over the past year")
    }
}
