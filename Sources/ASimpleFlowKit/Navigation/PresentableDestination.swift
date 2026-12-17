public enum PresentationStyle: Sendable {
    case sheet
    case fullScreenCover
}

/// Something the `NavigationCoordinator` can put on screen. The app defines its own type, usually an enum
/// with a case per sheet that carries what the sheet needs, and maps it to a view in `presentModalStack`.
///
/// Two destinations with the same `id` are the same presentation to SwiftUI: replacing one with another of
/// the same id doesn't present anything new.
public protocol PresentableDestination: Identifiable {
    var presentationStyle: PresentationStyle { get }
}
