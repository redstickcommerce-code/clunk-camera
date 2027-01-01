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

    private var shot: Shot? { roll.shots.first { $0.id == id } }
    private var place: Int { ids.firstIndex(of: id) ?? 0 }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                picture.frame(maxWidth: .infinity, maxHeight: .infinity)
                controls.frame(width: wide ? 320 : nil, height: wide ? nil : geo.size.height * 0.46)
            }
        }
        .navigationTitle("Lab")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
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

    private var controls: some View {
        ScrollView {
            VStack(spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(looks) { look in
                            Button { edit.look = look.id } label: { LookChip(look: look, on: edit.look == look.id, skin: Skin.all[3]) }
                        }
                    }
                }
                slider("Strength", $edit.strength, 0...1)
                slider("Exposure", $edit.exposure, -3...3)
                slider("Warmth", $edit.warmth, -1...1)
                slider("Tint", $edit.tint, -1...1)
                slider("Grain", $edit.grain, 0...1)
                Picker("HDR", selection: $edit.range) {
                    Text("HDR off").tag(0)
                    Text("Low").tag(1)
                    Text("Medium").tag(2)
                    Text("High").tag(3)
                }
                .pickerStyle(.segmented)
                Picker("Shape", selection: $edit.ratio) {
                    Text("Original").tag(CGFloat(0))
                    ForEach(Camera.ratios, id: \.0) { Text($0.0).tag($0.1) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 10) {
                    Text("Straighten").frame(width: 78, alignment: .leading)
                    Slider(value: $edit.straighten, in: -15...15)
                    Text(String(format: "%.1f°", edit.straighten)).monospacedDigit().frame(width: 48, alignment: .trailing)
                }
                HStack {
                    Button { edit.turns = (edit.turns + 1) % 4 } label: { Label("Rotate", systemImage: "rotate.right") }
                    Spacer()
                    Button { edit.flip.toggle() } label: { Label("Flip", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") }
                    Spacer()
                    Button("Undo all") {
                        edit = shot?.taken ?? Edit()
                        natural = shot?.hasDNG ?? false
                    }
                }
                Toggle("Date stamp", isOn: $edit.stamp)
                if shot?.hasDNG == true { Toggle("Natural processing", isOn: $natural) }
                Button { saveCopy() } label: {
                    Text(saving ? "Saving…" : "Save a copy to Photos").fontWeight(.bold).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent).disabled(saving)
            }
            .font(.system(size: 14, weight: .medium, design: .rounded))
            .padding(14)
        }
    }

    private func slider(_ name: String, _ value: Binding<Float>, _ range: ClosedRange<Float>) -> some View {
        HStack(spacing: 10) {
            Text(name).frame(width: 78, alignment: .leading)
            Slider(value: value, in: range).accessibilityLabel(name)
            Text(range.upperBound == 1 ? "\(Int((value.wrappedValue * 100).rounded()))" : String(format: "%+.1f", value.wrappedValue))
                .monospacedDigit().frame(width: 48, alignment: .trailing)
        }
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
