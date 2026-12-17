import ASimpleFlowKit

/// The destinations the tests present: an enum carrying each sheet's `finish`, as an app's would.
enum TestDestination: PresentableDestination {
    case consent(finish: @MainActor (Bool) -> Void)
    case signIn(finish: @MainActor (Bool) -> Void)
    case pages(needed: Int, finish: @MainActor (PagesChoice) -> Void)
    case info(String)

    var id: String {
        switch self {
        case .consent: "consent"
        case .signIn: "signIn"
        case .pages: "pages"
        case .info(let name): name
        }
    }

    var presentationStyle: PresentationStyle {
        switch self {
        case .signIn: .fullScreenCover
        default: .sheet
        }
    }
}

enum PagesChoice: Sendable, Equatable {
    case bought(Int)
    case notNow
}
