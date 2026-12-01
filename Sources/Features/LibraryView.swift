import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var taste: TasteStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 35) {
                Text("Mi lista").font(.largeTitle.bold()).padding(.horizontal, 64)
                if taste.history.isEmpty && taste.profile.favoriteItems.isEmpty {
                    ContentUnavailableView("Tu lista está vacía", systemImage: "bookmark",
                                           description: Text("Reproduce un título o guárdalo desde su ficha."))
                }
                MediaRail(title: "Favoritos", items: taste.profile.favoriteItems)
                HistoryRail(title: "Historial", records: taste.history)
                MediaRail(title: "Vistas", items: taste.profile.watchedItems)
            }
            .padding(.vertical, 52)
        }
        .background(TVTheme.background)
    }
}
