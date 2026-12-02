import Foundation

/// Langue de l'interface : français si c'est la première langue de macOS, anglais sinon.
/// Pas de fichiers .strings : l'app est assemblée à la main (Scripts/build-app.sh) et chaque texte
/// garde ses deux versions côte à côte, vérifiées à la compilation.
/// Forçage pour tester : `defaults write com.ramage-ai.Ramage appLanguage en` (ou `fr`).
enum Lang {
    static let isFrench: Bool = {
        if let forced = UserDefaults.standard.string(forKey: "appLanguage") { return forced.hasPrefix("fr") }
        return (Locale.preferredLanguages.first ?? "fr").hasPrefix("fr")
    }()

    /// Code de la langue de l'interface, pour les consignes et les formats.
    static var code: String { isFrench ? "fr" : "en" }
}

/// Texte d'interface dans la langue de l'utilisateur.
@inline(__always)
func tr(_ french: String, _ english: String) -> String {
    Lang.isFrench ? french : english
}
