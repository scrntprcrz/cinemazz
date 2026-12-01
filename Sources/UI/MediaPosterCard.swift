import SwiftUI

struct MediaPosterCard: View {
    let media: MediaItem
    var width: CGFloat = 220

    var body: some View {
        let genres = media.genreIDs.first.map(MediaGenres.name)
        let caption = [media.year, genres ?? (media.kind == .movie ? "Película" : "Serie")]
            .filter { !$0.isEmpty }.joined(separator: " · ")
        TVPosterLink(media: media, destination: media, width: width, caption: caption)
    }
}

struct TVPosterLink<Value: Hashable>: View {
    let media: MediaItem
    let destination: Value
    let width: CGFloat
    let caption: String

    var body: some View {
        NavigationLink(value: destination) {
            Poster(media: media, width: width, caption: caption)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("poster-" + (media.imdbID ?? media.id))
    }

    private struct Poster: View {
        let media: MediaItem
        let width: CGFloat
        let caption: String
        @Environment(\.isFocused) private var focused

        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                ZStack {
                    TVTheme.panel
                    if let url = media.posterURL {
                        AsyncImage(url: url) { phase in
                            if let image = phase.image { image.resizable().scaledToFill() }
                            else { placeholder }
                        }
                    } else if media.id == MediaItem.sample.id, let art = PublicArtwork.bunny {
                        Image(uiImage: art).resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
                .frame(width: width, height: width * 1.30)
                .clipShape(.rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text(media.title).font(.headline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.86)
                    Text(caption).font(.caption).lineLimit(1).opacity(0.72)
                }
                .foregroundStyle(focused ? Color.black : Color.white)
                .padding(.horizontal, 9).padding(.bottom, 9)
            }
            .frame(width: width, alignment: .leading)
            .background(focused ? Color.white : .clear, in: RoundedRectangle(cornerRadius: 12))
            .overlay { if focused { RoundedRectangle(cornerRadius: 12).strokeBorder(.white, lineWidth: 4) } }
            .animation(.easeOut(duration: 0.16), value: focused)
        }

        private var placeholder: some View {
            Image(systemName: "film").font(.title2).foregroundStyle(.secondary)
        }
    }
}
