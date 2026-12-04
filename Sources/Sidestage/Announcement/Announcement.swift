// The seam between the local API and whatever shows announcements (rule 24).

import Foundation
import SidestageCore

/// A momentary message for one app (rule 24), validated by the API router.
struct Announcement: Equatable {
    let appID: AppID
    /// The message, 1-500 characters.
    let text: String
    /// How long the readable panel stays, 1-60 s.
    let seconds: TimeInterval
    /// Opened by a click on the panel or, afterwards, on the app's item.
    let open: URL?
}

/// Shows announcements, one at a time. When it is done showing one it sets the app's
/// `attention` status with source `announce` (rule 24) on the `StatusCenter`.
@MainActor
protocol AnnouncementPresenting: AnyObject {
    func present(_ announcement: Announcement)
}
