import SwiftUI

struct TasteQuestionsView: View {
    @EnvironmentObject private var settings: SettingsStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("¿Qué veo hoy?").font(.largeTitle.bold())
                choices("¿Película o serie?", values: ["Cualquiera", "Película", "Serie"], selection: $settings.viewingContext.kind)
                choices("¿Qué te apetece?", values: ["Lo que encaje conmigo", "Algo ligero y divertido", "Misterio y suspense", "Acción e intensidad"], selection: $settings.viewingContext.mood)
                choices("¿Algo conocido o diferente?", values: ["Mis gustos habituales", "Quiero descubrir algo diferente"], selection: $settings.viewingContext.discovery)
                Button("Ver mis recomendaciones") { dismiss() }.buttonStyle(TVButtonStyle())
                    .accessibilityIdentifier("show-taste-results")
            }.padding(65)
        }.background(Color.black)
    }
    private func choices(_ title: String, values: [String], selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            ForEach(values, id: \.self) { value in
                Button { selection.wrappedValue = value } label: {
                    HStack { Text(value); Spacer(); if selection.wrappedValue == value { Image(systemName: "checkmark.circle.fill") } }
                }.buttonStyle(TVButtonStyle(selected: selection.wrappedValue == value))
            }
        }
    }
}
