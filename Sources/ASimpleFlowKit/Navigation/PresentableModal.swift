import SwiftUI

/// A ready-made destination: any view, type-erased, with an id and a style. Use it as
/// `NavigationCoordinator<PresentableModal>` when an app doesn't want its own destination type.
public struct PresentableModal: View, PresentableDestination, Equatable {
    public let id: String
    public let presentationStyle: PresentationStyle
    /// Not used by the kit; carried for the app's own view.
    public let dynamicHeight: CGFloat?
    private let _view: AnyView

    nonisolated public static func == (lhs: PresentableModal, rhs: PresentableModal) -> Bool {
        lhs.id == rhs.id
    }

    public init<V: View>(id: String, presentationStyle: PresentationStyle, view: V, dynamicHeight: CGFloat? = nil) {
        self.id = id
        self.presentationStyle = presentationStyle
        self._view = AnyView(view)
        self.dynamicHeight = dynamicHeight
    }

    public var body: some View {
        _view
    }
}
