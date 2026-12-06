import SwiftUI
import AppKit

/// Die Meme-Karte: ein Foto, zwei Zeilen, ein Rahmen – und die
/// Möglichkeit, das Ganze als PNG zu behalten.
struct DelightMemeView: View {
    let show: DelightShow
    @State private var engine = DelightEngine.shared
    @State private var photo: DelightPhotoAsset?
    @State private var isLoadingPhoto = false
    @State private var nonce = ""
    @State private var saved = false

    private var item: DelightItem { show.item }
    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#F4EBD9") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }
    private var photosEnabled: Bool { AppSettingsStore.shared.data.delight.downloadPhotos }
    private var photoSource: DelightPhotoSource { AppSettingsStore.shared.data.delight.photoSource }

    var body: some View {
        VStack(spacing: 0) {
            photoArea
                .frame(width: 392, height: 430)
                .clipped()
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .strokeBorder(.white.opacity(0.45), lineWidth: 1)
                        .padding(7)
                )

            footer
                .frame(width: 392)
                .background(paper)
        }
        .background(paper)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(ink.opacity(0.10), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 26, x: 0, y: 14)
        .rotationEffect(.degrees(-1.1))
        .overlay(alignment: .top) {
            tape
                .offset(y: -9)
        }
        .task(id: "\(item.id.uuidString)|\(nonce)") {
            await loadPhoto()
        }
        .accessibilityElement(children: .contain)
    }

    // MARK: Foto

    private var photoArea: some View {
        ZStack {
            DelightMemeArtwork(item: item)
                .opacity(photo == nil ? 1 : 0)

            if let photo {
                Image(nsImage: photo.image)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.56), location: 0),
                    .init(color: .black.opacity(0.12), location: 0.28),
                    .init(color: .clear, location: 0.48),
                    .init(color: .black.opacity(0.16), location: 0.68),
                    .init(color: .black.opacity(0.64), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom)

            VStack {
                memeCaption(item.memeTop)
                Spacer(minLength: 12)
                memeCaption(item.memeBottom)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)

            if isLoadingPhoto {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                    .padding(8)
                    .background(Circle().fill(.black.opacity(0.35)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ink)
        .animation(.easeOut(duration: 0.35), value: photo != nil)
    }

    private func memeCaption(_ text: String?) -> some View {
        Text((text ?? "").uppercased())
            .font(.system(size: 27, weight: .black, design: .default))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .minimumScaleFactor(0.34)
            .allowsTightening(true)
            .shadow(color: .black.opacity(0.95), radius: 0, x: 2, y: 2)
            .shadow(color: .black.opacity(0.65), radius: 7, x: 0, y: 3)
            // Feste Breite statt `maxWidth`: Ohne diese Grenze bekam der
            // Text in der ZStack-Layoutrunde die Fensterbreite angeboten
            // und lief links und rechts aus der Karte heraus.
            .frame(width: 356)
    }

    // MARK: Fuß

    private var footer: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                DelightKindChip(kind: .meme, accent: accent, ink: ink, source: item.source)
                Spacer(minLength: 4)
                Text(photo?.attribution ?? "Illustration: Kritz")
                    .font(.system(size: 8.5))
                    .foregroundStyle(ink.opacity(0.46))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(photo?.licenseURL ?? "Bildnachweis")
            }

            HStack(spacing: 2) {
                DelightIconButton(
                    systemName: engine.isFavorite(item) ? "heart.fill" : "heart",
                    help: engine.isFavorite(item) ? "Aus der Merkliste entfernen" : "Merken",
                    tint: engine.isFavorite(item) ? Color(hex: "#D1495B") : ink,
                    size: 25) {
                        engine.toggleFavorite(item)
                    }
                DelightIconButton(
                    systemName: saved ? "checkmark.circle.fill" : "arrow.down.circle",
                    help: "Als PNG in „Downloads“ speichern",
                    tint: saved ? Color(hex: "#3D9970") : ink,
                    size: 25) {
                        engine.saveMeme(item, photo: photo)
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { saved = true }
                        Task {
                            try? await Task.sleep(for: .seconds(2))
                            withAnimation(.easeOut(duration: 0.2)) { saved = false }
                        }
                    }
                DelightIconButton(
                    systemName: "doc.on.clipboard",
                    help: "Bild in die Zwischenablage kopieren",
                    tint: ink,
                    size: 25) {
                        engine.copyMeme(item, photo: photo)
                    }
                if photosEnabled {
                    DelightIconButton(
                        systemName: "dice",
                        help: "Anderes Foto würfeln",
                        tint: ink,
                        size: 25) {
                            nonce = UUID().uuidString
                        }
                }
                DelightIconButton(
                    systemName: "speaker.wave.2",
                    help: "Von Kritz vorlesen lassen",
                    tint: ink,
                    size: 25) {
                        engine.speak(item)
                    }
                Spacer()
                DelightIconButton(
                    systemName: "xmark",
                    help: "Schließen",
                    tint: ink,
                    size: 25) {
                        engine.dismiss()
                    }
            }
        }
        .padding(.horizontal, 13)
        .padding(.top, 10)
        .padding(.bottom, 11)
    }

    private var tape: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [.white.opacity(0.55), .white.opacity(0.28)],
                    startPoint: .top,
                    endPoint: .bottom)
            )
            .frame(width: 92, height: 20)
            .rotationEffect(.degrees(-4))
            .overlay(
                RoundedRectangle(cornerRadius: 1.5)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
    }

    // MARK: Laden

    private func loadPhoto() async {
        guard photosEnabled else {
            photo = nil
            return
        }
        if let cached = DelightPhotoProvider.shared.cachedPhoto(
            query: item.imageQuery ?? "creative studio",
            seed: item.id.uuidString,
            nonce: nonce,
            source: photoSource) {
            photo = cached
            return
        }
        isLoadingPhoto = true
        let loaded = await DelightPhotoProvider.shared.loadPhoto(
            query: item.imageQuery ?? "creative studio",
            seed: item.id.uuidString,
            nonce: nonce,
            source: photoSource)
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.35)) {
            photo = loaded
        }
        isLoadingPhoto = false
    }
}

// MARK: - Lokale Illustration

/// Wenn kein Foto geladen werden kann (offline, Fotos ausgeschaltet oder
/// keine Treffer), zeichnet Kritz selbst: Farbflächen, ein großer
/// Emoji-Stempel und ein paar Kritzelstriche. Das sieht bewusst nach
/// Plakat aus, nicht nach kaputtem Bild.
struct DelightMemeArtwork: View {
    let item: DelightItem

    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#F4EBD9") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                LinearGradient(
                    colors: [paper, accent.opacity(0.82), ink.opacity(0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing)

                Circle()
                    .fill(paper.opacity(0.35))
                    .frame(width: w * 0.62, height: w * 0.62)
                    .offset(x: -w * 0.28, y: -h * 0.14)

                RoundedRectangle(cornerRadius: w * 0.10, style: .continuous)
                    .stroke(.white.opacity(0.25), lineWidth: max(2, w * 0.012))
                    .frame(width: w * 0.72, height: h * 0.46)
                    .rotationEffect(.degrees(-8))

                Circle()
                    .stroke(.white.opacity(0.20), lineWidth: max(2, w * 0.01))
                    .frame(width: w * 0.44, height: w * 0.44)
                    .offset(x: w * 0.30, y: h * 0.22)

                Canvas { context, size in
                    for index in 0..<22 {
                        var random = DelightRandom(seed: "\(item.id.uuidString)-\(index)")
                        let x = random.double() * size.width
                        let y = random.double() * size.height
                        let radius = 0.6 + random.double() * 1.8
                        context.fill(
                            Path(ellipseIn: CGRect(x: x, y: y, width: radius, height: radius)),
                            with: .color(.white.opacity(0.18)))
                    }
                }

                VStack(spacing: 8) {
                    Text(item.emojis.isEmpty ? "✨" : item.emojis.prefix(2).joined())
                        .font(.system(size: min(w, h) * 0.20))
                        .shadow(color: .black.opacity(0.25), radius: 8, y: 5)
                    Text("KRITZ")
                        .font(.system(size: min(w, h) * 0.055, weight: .black))
                        .tracking(4)
                        .foregroundStyle(.white.opacity(0.65))
                }
                .offset(y: -h * 0.04)
            }
        }
    }
}

// MARK: - Exportkarte

/// Die Fassung, die als PNG in „Downloads“ landet: 1080 × 1350, mit
/// Bildnachweis und ohne Bedienelemente. Bewusst dieselbe Gestaltung wie
/// auf dem Bildschirm, nur größer – ein gespeichertes Meme soll nicht wie
/// ein Screenshot aussehen.
struct MemeExportCard: View {
    let item: DelightItem
    let photo: DelightPhotoAsset?

    private var palette: [Color] { item.paletteColors }
    private var paper: Color { palette.first ?? Color(hex: "#F4EBD9") }
    private var accent: Color { palette.count > 1 ? palette[1] : .orange }
    private var ink: Color { palette.count > 2 ? palette[2] : .black }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                DelightMemeArtwork(item: item)

                if let photo {
                    Image(nsImage: photo.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 1080, height: 1080)
                        .clipped()
                }

                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.60), location: 0),
                        .init(color: .black.opacity(0.10), location: 0.30),
                        .init(color: .clear, location: 0.50),
                        .init(color: .black.opacity(0.18), location: 0.70),
                        .init(color: .black.opacity(0.68), location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom)

                VStack {
                    caption(item.memeTop)
                    Spacer(minLength: 20)
                    caption(item.memeBottom)
                }
                .padding(.horizontal, 54)
                .padding(.vertical, 48)
            }
            .frame(width: 1080, height: 1080)
            .clipped()

            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Text("KRITZ")
                        .font(.system(size: 26, weight: .black))
                        .tracking(3)
                        .foregroundStyle(accent)
                    Rectangle()
                        .fill(ink.opacity(0.18))
                        .frame(width: 1, height: 22)
                    Text(item.kind.title.uppercased())
                        .font(.system(size: 17, weight: .semibold))
                        .tracking(1.5)
                        .foregroundStyle(ink.opacity(0.55))
                    Spacer()
                    Text(item.createdAt.formatted(
                        .dateTime.day().month(.abbreviated).year()
                            .locale(Locale(identifier: "de_DE"))))
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(ink.opacity(0.42))
                }

                Text(item.body)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(ink.opacity(0.82))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(photo?.attribution ?? "Illustration: Kritz, der Kritzelgeist")
                            .font(.system(size: 15))
                            .foregroundStyle(ink.opacity(0.42))
                        if let licenseURL = photo?.licenseURL, !licenseURL.isEmpty {
                            Text(licenseURL)
                                .font(.system(size: 11))
                                .foregroundStyle(ink.opacity(0.30))
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text("Ein Alltagsversüßer aus Cartaux Project Manager")
                        .font(.system(size: 15))
                        .foregroundStyle(ink.opacity(0.36))
                }
            }
            .padding(.horizontal, 54)
            .padding(.top, 28)
            .padding(.bottom, 32)
            .frame(width: 1080, height: 270, alignment: .topLeading)
            .background(paper)
        }
        .frame(width: 1080, height: 1350)
        .background(paper)
    }

    private func caption(_ text: String?) -> some View {
        Text((text ?? "").uppercased())
            .font(.system(size: 74, weight: .black))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .lineLimit(4)
            .minimumScaleFactor(0.32)
            .allowsTightening(true)
            .shadow(color: .black.opacity(0.95), radius: 0, x: 4, y: 4)
            .shadow(color: .black.opacity(0.65), radius: 16, y: 6)
            .frame(width: 972)
    }
}
