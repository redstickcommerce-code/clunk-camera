import SwiftUI

/// Chooses the camera body's colour. Opens the first time Clunk runs, and from Settings.
struct BodyPicker: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skin") private var skinID = "Raspberry"
    @AppStorage(Skin.customKey) private var customSkin = ""

    private var skins: [Skin] { Skin.all + (customSkin.isEmpty ? [] : [Skin.named(Skin.customID, custom: customSkin)]) }

    var body: some View {
        let skin = Skin.named(skinID, custom: customSkin)
        VStack(spacing: 0) {
            Text("Choose\nYour Camera").font(.system(size: 42, weight: .black, design: .rounded))
                .multilineTextAlignment(.center).foregroundStyle(.white)
                .padding(.top, 48)
            Spacer(minLength: 12)
            CameraPortrait(skin: skin).padding(.horizontal, 46)
            Spacer(minLength: 12)
            cards
            Button {
                Haptics.shutterFire()
                dismiss()
            } label: {
                Text("Pick Up").font(.system(size: 21, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .frame(width: 194, height: 63).background(.white.opacity(0.22), in: Capsule())
            }
            .padding(.top, 34).padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RadialGradient(colors: [Color(white: 0.24), .black], center: .center, startRadius: 30, endRadius: 430).ignoresSafeArea()
        }
        .animation(.snappy(duration: 0.25), value: skinID)
    }

    private var cards: some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(skins.enumerated()), id: \.element.id) { i, skin in
                        let on = skin.id == skinID
                        Button {
                            Haptics.key()
                            skinID = skin.id
                            withAnimation { scroller.scrollTo(skin.id, anchor: .center) }
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Spacer()
                                Text("No. \(i + 1)").font(.system(size: 21, weight: .black, design: .rounded))
                                Text(skin.id).font(.system(size: 15, weight: .medium, design: .rounded))
                            }
                            .foregroundStyle(skin.pop)
                            .padding(14).frame(width: 156, height: 110, alignment: .bottomLeading)
                            .background(skin.body.shaded(-0.1), in: RoundedRectangle(cornerRadius: 18))
                            .overlay { if on { RoundedRectangle(cornerRadius: 18).strokeBorder(.white, lineWidth: 5) } }
                            .rotationEffect(.degrees(on ? -5 : 0))
                        }
                        .id(skin.id)
                        .accessibilityLabel(skin.id).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 117).padding(.vertical, 14)
            }
            .onAppear { scroller.scrollTo(skinID, anchor: .center) }
        }
        .frame(height: 138)
    }
}

/// The front of the camera, drawn in a body's colours.
private struct CameraPortrait: View {
    let skin: Skin

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack {
                RoundedRectangle(cornerRadius: h * 0.13).fill(skin.deep)
                // Top plate.
                UnevenRoundedRectangle(topLeadingRadius: h * 0.13, topTrailingRadius: h * 0.13)
                    .fill(LinearGradient(colors: [skin.lit, skin.body], startPoint: .top, endPoint: .bottom))
                    .frame(height: h * 0.34).frame(maxHeight: .infinity, alignment: .top)
                // Shutter button and two wheels along the top.
                Capsule().fill(skin.key).frame(width: w * 0.15, height: h * 0.09).position(x: w * 0.2, y: -h * 0.03)
                RoundedRectangle(cornerRadius: 4).fill(skin.pop).frame(width: w * 0.12, height: h * 0.07).position(x: w * 0.84, y: -h * 0.02)
                // Viewfinder window.
                RoundedRectangle(cornerRadius: 6).fill(.black).frame(width: w * 0.16, height: h * 0.18)
                    .overlay { RoundedRectangle(cornerRadius: 3).fill(Color(hex: 0x3C6E80)).padding(6) }
                    .position(x: w * 0.83, y: h * 0.19)
                lens.frame(width: h * 0.82, height: h * 0.82).position(x: w * 0.47, y: h * 0.54)
            }
            .shadow(color: .black.opacity(0.7), radius: 22, y: 20)
        }
        .aspectRatio(1.75, contentMode: .fit)
        .accessibilityHidden(true)
    }

    private var lens: some View {
        GeometryReader { geo in
            let d = geo.size.width
            ZStack {
                Circle().fill(skin.pop.shaded(-0.35)).offset(y: d * 0.03)
                Circle().fill(skin.pop)
                Circle().strokeBorder(skin.pop.shaded(-0.3), style: StrokeStyle(lineWidth: d * 0.05, dash: [d * 0.035]))
                Circle().fill(Color(white: 0.1)).padding(d * 0.11)
                Circle().strokeBorder(Color(white: 0.2), lineWidth: d * 0.02).padding(d * 0.2)
                Circle().fill(RadialGradient(colors: [Color(hex: 0x5D8FD0), Color(hex: 0x2B1E55), .black], center: .init(x: 0.38, y: 0.32),
                                             startRadius: 1, endRadius: d * 0.26)).padding(d * 0.28)
                Ellipse().fill(.white.opacity(0.65)).frame(width: d * 0.11, height: d * 0.06).rotationEffect(.degrees(-35))
                    .offset(x: -d * 0.09, y: -d * 0.11)
            }
        }
    }
}
