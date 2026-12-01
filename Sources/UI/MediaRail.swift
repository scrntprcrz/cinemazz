import SwiftUI

struct MediaRail: View {
    let title: String
    let items: [MediaItem]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 18) {
                Text(title)
                    .font(.title2.bold())
                    .padding(.horizontal, 60)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 28) {
                        ForEach(items) { item in
                            MediaPosterCard(media: item)
                        }
                    }
                    .padding(.horizontal, 60)
                    .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)
                .accessibilityIdentifier("catalog-" + title)
            }
        }
    }
}
