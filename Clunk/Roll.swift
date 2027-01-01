import SwiftUI

/// One picture on the roll: the untouched original plus the edit that made it.
struct Shot: Codable, Identifiable, Equatable {
    let id: String
    let date: Date
    /// The edit as first taken, so changes can be undone.
    let taken: Edit
    var edit: Edit
    var natural: Bool
    let hasDNG: Bool
    var favorite = false
    /// True for videos. Missing on shots saved before video mode existed.
    var movie: Bool?
    var isMovie: Bool { movie == true }
}

/// Recent shots, kept inside the app so their look can be changed later. Finished pictures also go to Photos.
final class Roll: ObservableObject {
    @Published private(set) var shots: [Shot] = []
    /// Pictures taken per day, keyed "2026-12-31".
    @Published private(set) var days: [String: Int] = UserDefaults.standard.dictionary(forKey: "days") as? [String: Int] ?? [:]

    /// Older shots drop off the roll, except favourites. Photos keeps its copies.
    static let limit = 150
    /// Shots developed from RAW are far bigger, so fewer are kept.
    static let rawLimit = 40
    /// Videos are bigger still. Photos keeps every one.
    static let movieLimit = 20
    private let folder: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        folder = base.appendingPathComponent("Roll")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("index.json")),
           let saved = try? JSONDecoder().decode([Shot].self, from: data) {
            shots = saved
        }
    }

    private func file(_ id: String, _ kind: String) -> URL { folder.appendingPathComponent(id + "." + kind) }
    func photo(_ shot: Shot) -> Data? { try? Data(contentsOf: file(shot.id, "photo")) }
    func dng(_ shot: Shot) -> Data? { shot.hasDNG ? try? Data(contentsOf: file(shot.id, "dng")) : nil }
    func thumbnail(_ shot: Shot) -> UIImage? { UIImage(contentsOfFile: file(shot.id, "thumb").path) }

    static func fit(_ data: Data, side: CGFloat) -> CGSize {
        guard let size = UIImage(data: data)?.size, size.width > 0, size.height > 0 else { return CGSize(width: side, height: side) }
        let scale = side / max(size.width, size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// Call from a background thread. `counts` is false for pictures brought in from Photos.
    func add(photo: Data, dng: Data?, thumb: UIImage?, edit: Edit, natural: Bool, date: Date, counts: Bool = true) {
        let id = UUID().uuidString
        guard (try? photo.write(to: file(id, "photo"))) != nil else { return }
        let keptDNG = dng.map { (try? $0.write(to: file(id, "dng"))) != nil } ?? false
        try? thumb?.jpegData(compressionQuality: 0.8)?.write(to: file(id, "thumb"))
        let shot = Shot(id: id, date: date, taken: edit, edit: edit, natural: natural && keptDNG, hasDNG: keptDNG)
        DispatchQueue.main.async {
            self.shots.insert(shot, at: 0)
            let ordinary = self.shots.filter { !$0.favorite && !$0.isMovie }
            let extra = Array(ordinary.dropFirst(Self.limit)) + ordinary.prefix(Self.limit).filter(\.hasDNG).dropFirst(Self.rawLimit)
            extra.forEach { self.erase($0) }
            if counts {
                self.days[Self.key(date), default: 0] += 1
                UserDefaults.standard.set(self.days, forKey: "days")
            }
            self.save()
        }
    }

    func movie(_ shot: Shot) -> URL { file(shot.id, "mov") }

    /// Moves a finished video onto the roll and returns where it went.
    func add(movie url: URL, thumb: UIImage?) -> URL {
        var shot = Shot(id: UUID().uuidString, date: Date(), taken: Edit(), edit: Edit(), natural: false, hasDNG: false)
        shot.movie = true
        let home = file(shot.id, "mov")
        guard (try? FileManager.default.moveItem(at: url, to: home)) != nil else { return url }
        try? thumb?.jpegData(compressionQuality: 0.8)?.write(to: file(shot.id, "thumb"))
        shots.insert(shot, at: 0)
        shots.filter { $0.isMovie && !$0.favorite }.dropFirst(Self.movieLimit).forEach { erase($0) }
        days[Self.key(shot.date), default: 0] += 1
        UserDefaults.standard.set(days, forKey: "days")
        save()
        return home
    }

    func update(_ shot: Shot, thumb: UIImage? = nil) {
        guard let i = shots.firstIndex(where: { $0.id == shot.id }) else { return }
        shots[i] = shot
        try? thumb?.jpegData(compressionQuality: 0.8)?.write(to: file(shot.id, "thumb"), options: .atomic)
        save()
    }

    func delete(_ shot: Shot) {
        erase(shot)
        save()
    }

    private func erase(_ shot: Shot) {
        shots.removeAll { $0.id == shot.id }
        for kind in ["photo", "dng", "thumb", "mov"] { try? FileManager.default.removeItem(at: file(shot.id, kind)) }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(shots) else { return }
        try? data.write(to: folder.appendingPathComponent("index.json"), options: .atomic)
    }

    // MARK: Habit

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ date: Date) -> String { formatter.string(from: date) }
    var total: Int { days.values.reduce(0, +) }

    /// Days in a row with a photo, up to today. Today still being empty doesn't break it.
    var streak: Int {
        let calendar = Calendar.current
        var day = Date()
        if days[Self.key(day)] == nil { day = calendar.date(byAdding: .day, value: -1, to: day) ?? day }
        var count = 0
        while days[Self.key(day)] != nil {
            count += 1
            guard let before = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = before
        }
        return count
    }

    /// Longest run of days with a photo.
    var bestStreak: Int {
        let dates = days.keys.compactMap { Self.formatter.date(from: $0) }.sorted()
        var best = 0, run = 0
        var last: Date?
        for date in dates {
            let next = last.flatMap { Calendar.current.date(byAdding: .day, value: 1, to: $0) }
            run = next.map { Calendar.current.isDate($0, inSameDayAs: date) } == true ? run + 1 : 1
            best = max(best, run)
            last = date
        }
        return best
    }
}
