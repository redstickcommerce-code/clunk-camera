import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var camera: Camera
    @AppStorage("skin") private var skinID = "Raspberry"
    @AppStorage(Skin.customKey) private var customSkin = ""
    @AppStorage("gridStyle") private var grid = GridStyle.thirds
    @AppStorage("level") private var level = true
    @AppStorage("review") private var review = false
    @AppStorage("leftWheel") private var leftWheel = ""
    @AppStorage(Clicks.modeKey) private var sounds = 1
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PhotoSaver.problemKey) private var saveProblem = ""
    @State private var picking = false
    @State private var choosing = false

    private var imported: [Look] { camera.looks.filter { $0.id.hasPrefix(Look.lutPrefix) } }

    var body: some View {
        NavigationStack {
            Form {
                Section("Camera body") {
                    Button("Choose your camera") { choosing = true }
                    Picker("Colour", selection: $skinID) {
                        ForEach(Skin.all) { Text($0.id).tag($0.id) }
                        Text("My own").tag(Skin.customID)
                    }
                    if skinID == Skin.customID {
                        ColorPicker("Body", selection: custom(0), supportsOpacity: false)
                        ColorPicker("Buttons", selection: custom(1), supportsOpacity: false)
                        ColorPicker("Accent", selection: custom(2), supportsOpacity: false)
                    }
                    Picker("Top wheel", selection: $leftWheel) {
                        Text("Looks").tag("")
                        ForEach([Dial.exposure] + Dial.finish) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Picker("Sounds", selection: $sounds) {
                        Text("Off").tag(0)
                        Text("On").tag(1)
                        Text("Always on").tag(2)
                    }
                }
                Section {
                    Picker("Grid", selection: $grid) { ForEach(GridStyle.allCases) { Text($0.rawValue).tag($0) } }
                    Toggle("Level line", isOn: $level)
                    Picker("Histogram", selection: $camera.histogram) {
                        Text("Off").tag(0)
                        Text("Colour").tag(1)
                        Text("Mono").tag(2)
                    }
                    Toggle("Zebra stripes", isOn: $camera.zebra)
                    Toggle("Focus peaking", isOn: $camera.peaking)
                } header: {
                    Text("Viewfinder")
                } footer: {
                    Text("Tap with two fingers to show or hide the grid. Zebra marks blown highlights in red and lost shadows in blue. Peaking outlines sharp edges in green while you focus by hand.")
                }
                Section {
                    if camera.hasRAW {
                        Toggle("Natural processing", isOn: $camera.natural)
                        Toggle("Save RAW with each photo", isOn: $camera.raw)
                    }
                    Picker("File type", selection: $camera.heic) {
                        Text("JPEG").tag(false)
                        Text("HEIC").tag(true)
                    }
                    Toggle("Mirror selfies", isOn: $camera.mirror)
                    Toggle("Date stamp", isOn: $camera.stamp)
                    Toggle("Show each photo after taking it", isOn: $review)
                    Toggle("Remember my dials", isOn: $camera.remember)
                } header: {
                    Text("Photos")
                } footer: {
                    Text("Natural processing develops the RAW with little smoothing or sharpening, so real grain stays. Photos take a little longer, and may look slightly different from the viewfinder.")
                }
                if !saveProblem.isEmpty {
                    Section {
                        Text(saveProblem).font(.footnote.monospaced()).textSelection(.enabled)
                        Button("Open Clunk in iPhone Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    } header: {
                        Text("Last problem saving to Photos")
                    } footer: {
                        Text("Your shots are still in Clunk’s gallery. Open one and use the save button to try again.")
                    }
                }
                Section {
                    Picker("Video style", selection: $camera.reel) { ForEach(Reel.allCases) { Text($0.rawValue).tag($0) } }
                    Toggle("Camcorder date", isOn: $camera.tapeDate).disabled(!camera.reel.hasDate)
                    Toggle("Vintage sound", isOn: $camera.oldSound).disabled(camera.reel == .clean || camera.reel == .miniDV)
                } header: {
                    Text("Video")
                } footer: {
                    Text("In video mode, the top wheel changes the style unless you gave it another job. The right wheel sets how worn the tape or film is, how often MiniDV glitches, or how long lights trail on Tube TV. VHS and MiniDV can show the date.")
                }
                Section {
                    ForEach(imported) { Text($0.name) }
                        .onDelete { places in places.map { imported[$0].id }.forEach(camera.removeLUT) }
                    Button("Load a .cube LUT") { picking = true }
                } header: {
                    Text("My LUTs")
                } footer: {
                    Text("Any 3D .cube file, up to 64 points. Swipe one to delete it.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fullScreenCover(isPresented: $choosing) { BodyPicker() }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.data, .plainText]) { result in
                if case .success(let url) = result {
                    camera.loadLUT(url)
                    dismiss()
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func custom(_ i: Int) -> Binding<Color> {
        Binding {
            Skin.parse(customSkin)[i]
        } set: { color in
            var colors = Skin.parse(customSkin)
            colors[i] = color
            customSkin = Skin.write(colors)
        }
    }
}
