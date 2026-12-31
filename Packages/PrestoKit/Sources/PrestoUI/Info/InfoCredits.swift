import SwiftUI

/// Un grupo de los créditos de una canción: quien la interpreta, quien la escribe o quien la produce.
public struct CreditSection: Hashable, Sendable, Identifiable {
    public enum Kind: Hashable, Sendable {
        case performers, writers, production
        /// Uno que Presto no conoce, con el nombre que le da Apple si lo tiene.
        case other(String?)
    }

    /// Alguien que sale en ellos. No lleva a ninguna página: su identificador no es el de un artista.
    public struct Person: Hashable, Sendable {
        public var name: String
        /// Lo que hizo, ya en el idioma del usuario.
        public var roles: [String]

        public init(name: String, roles: [String] = []) {
            self.name = name
            self.roles = roles
        }
    }

    public var id: String
    public var kind: Kind
    public var people: [Person]

    public init(id: String, kind: Kind, people: [Person]) {
        self.id = id
        self.kind = kind
        self.people = people
    }

    var title: String {
        switch kind {
        case .performers: L10n.creditsPerformers.text
        case .writers: L10n.creditsWriters.text
        case .production: L10n.creditsProduction.text
        // Llega en mayúsculas, y VoiceOver podría deletrearlo.
        case .other(let name): name.map { $0.prefix(1).localizedUppercase + $0.dropFirst().localizedLowercase } ?? L10n.credits.text
        }
    }
}

/// Lo que ha contestado Apple al pedirle los créditos.
public enum CreditsAnswer: Hashable, Sendable {
    /// Vacío: esa canción no los tiene.
    case found([CreditSection])
    /// No se ha podido preguntar, y por qué.
    case failed(String)
}

/// Pide los créditos de una canción. Se puede repetir.
public typealias CreditsRequest = @MainActor () async -> CreditsAnswer

/// Los créditos dentro del panel de información: la silueta mientras llegan, los grupos, o por qué no están.
struct InfoCredits: View {
    let model: InfoModel

    /// Filas de la silueta: lo que suele tener el primer grupo.
    private static let placeholders = [("Nombre Apellido", "Voz"), ("Nombre de alguien", "Voz, guitarra"), ("Nombre", "Batería")]

    var body: some View {
        switch model.credits {
        case .none:
            EmptyView()
        case .loading:
            Section {
                ForEach(Self.placeholders, id: \.0) { name, role in
                    CreditRow(person: CreditSection.Person(name: name, roles: [role]))
                }
                .redacted(reason: .placeholder)
                .accessibilityHidden(true)
            } header: {
                CreditTitle(text: L10n.credits.text)
                    .accessibilityLabel("\(L10n.credits.text), \(L10n.loading.text)")
            }
        case .answered(.found(let sections)) where !sections.isEmpty:
            ForEach(sections) { section in
                Section {
                    ForEach(section.people, id: \.self) { CreditRow(person: $0) }
                } header: {
                    CreditTitle(text: section.title)
                }
            }
        case .answered(.found):
            Section { message(L10n.creditsEmpty.text) } header: { CreditTitle(text: L10n.credits.text) }
        case .answered(.failed(let reason)):
            Section {
                message(reason)
                Button { model.loadCredits() } label: { Label(L10n.retry.text, systemImage: "arrow.clockwise").prestoFont(.body) }
            } header: {
                CreditTitle(text: L10n.credits.text)
            }
        }
    }

    private func message(_ text: String) -> some View {
        Text(verbatim: text).prestoFont(.body).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct CreditTitle: View {
    let text: String

    var body: some View { Text(verbatim: text).prestoFont(.headline).accessibilityAddTraits(.isHeader) }
}

/// El nombre y, debajo, lo que hizo: hay quien hizo ocho cosas. VoiceOver lo lee junto.
private struct CreditRow: View {
    let person: CreditSection.Person

    var body: some View {
        let roles = person.roles.joined(separator: ", ")
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: person.name).prestoFont(.body).textSelection(.enabled)
            if !roles.isEmpty { Text(verbatim: roles).prestoFont(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(person.name)
        .accessibilityValue(roles)
    }
}
