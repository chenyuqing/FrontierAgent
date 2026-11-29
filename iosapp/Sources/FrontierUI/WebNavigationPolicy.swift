import Foundation
import FrontierCore

package enum WebNavigationPolicy: Equatable {
    case allow, ignore, rejectMainPage

    package static func decide(url: URL?, mainFrame: Bool?) -> Self {
        // A nil target is a new window, not the document being read.
        guard let mainFrame else { return .ignore }
        guard let url else { return mainFrame ? .rejectMainPage : .ignore }
        if !mainFrame, ["about:blank", "about:srcdoc"].contains(url.absoluteString) { return .allow }
        if (try? Endpoint.web(url.absoluteString)) != nil { return .allow }
        // Advertising, analytics and app links inside a frame cannot fail the main read.
        return mainFrame ? .rejectMainPage : .ignore
    }
}
