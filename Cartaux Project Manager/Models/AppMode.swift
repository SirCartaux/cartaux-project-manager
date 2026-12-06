import Foundation

/// NEU (Bibliothek-Feature, Phase 8): Umschalter zwischen dem bisherigen
/// Kunden-/Projekt-Modus und dem neuen, komplett unabhängigen
/// Bibliothek-Modus (Musik/Soundeffekte/Medien, siehe
/// MediaLibraryRootView). Lebt als `@State` in `ContentView` und wird als
/// `@Binding` an `SidebarView` durchgereicht, wo der zusätzliche
/// "Bibliothek"-Sidebar-Eintrag ihn umschaltet (siehe dort). Bewusst kein
/// dritter Fall/keine Erweiterbarkeit vorgesehen – die App hat exakt diese
/// zwei fachlich komplett getrennten Bereiche.
enum AppMode {
    case projectManager
    case library
}
