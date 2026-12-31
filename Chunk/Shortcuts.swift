import AppIntents
import Foundation

/// A photo asked for by Siri, the Shortcuts app or the Action button, waiting for the camera to be ready.
enum Requested {
    static let changed = Notification.Name("chunk.requested")
    static var delay: Int?
}

struct TakePhotoIntent: AppIntent {
    static var title: LocalizedStringResource = "Take a Photo"
    static var description = IntentDescription("Opens Chunk Camera and takes a photo.")
    static var openAppWhenRun = true

    @Parameter(title: "Delay in seconds", default: 0)
    var delay: Int

    @MainActor
    func perform() async throws -> some IntentResult {
        Requested.delay = min(max(delay, 0), 60)
        NotificationCenter.default.post(name: Requested.changed, object: nil)
        return .result()
    }
}

struct OpenCameraIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Camera"
    static var description = IntentDescription("Opens Chunk Camera.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult { .result() }
}

struct ChunkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TakePhotoIntent(), phrases: ["Take a photo with \(.applicationName)"],
                    shortTitle: "Take a Photo", systemImageName: "camera.fill")
        AppShortcut(intent: OpenCameraIntent(), phrases: ["Open \(.applicationName) viewfinder"],
                    shortTitle: "Open Camera", systemImageName: "camera")
    }
}
