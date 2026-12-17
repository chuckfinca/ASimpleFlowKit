#if os(iOS)
import SwiftUI

/// Presents a `NavigationCoordinator`'s stack: the top sheet and the top full-screen cover. When the person
/// swipes a sheet away the stack is popped to match; when any modal has gone, the coordinator's
/// after-dismissal work runs.
struct ModalStackPresenter<Destination: PresentableDestination, ModalContent: View>: ViewModifier {
    @ObservedObject var navigator: NavigationCoordinator<Destination>
    let modalContent: (Destination) -> ModalContent

    private func binding(for style: PresentationStyle) -> Binding<Destination?> {
        Binding(
            get: { navigator.modalStack.last(where: { $0.presentationStyle == style }) },
            set: {
                if $0 == nil, navigator.modalStack.last?.presentationStyle == style {
                    navigator.dismiss()
                }
            }
        )
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: binding(for: .sheet), onDismiss: navigator.executeOnDismissalQueue) { destination in
                modalContent(destination)
                    .environmentObject(navigator)
            }
            .fullScreenCover(item: binding(for: .fullScreenCover), onDismiss: navigator.executeOnDismissalQueue) { destination in
                modalContent(destination)
                    .environmentObject(navigator)
            }
    }
}

extension View {
    /// Presents the navigator's modals, built by `content`. Put it on the app's root view, once. The
    /// navigator is in each modal's environment; add whatever else modals need (environment objects, an
    /// error alert, since an alert on the root view can't show over a sheet) inside `content`.
    public func presentModalStack<Destination: PresentableDestination, ModalContent: View>(
        _ navigator: NavigationCoordinator<Destination>,
        @ViewBuilder content: @escaping (Destination) -> ModalContent
    ) -> some View {
        modifier(ModalStackPresenter(navigator: navigator, modalContent: content))
    }

    /// Presents the navigator's modals when each destination is its own view (`PresentableModal`).
    public func presentModalStack<Destination: PresentableDestination & View>(
        _ navigator: NavigationCoordinator<Destination>
    ) -> some View {
        modifier(ModalStackPresenter(navigator: navigator, modalContent: { $0 }))
    }
}
#endif
