// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import SwiftUI
import WidgetKit

@main
struct SpoolmanWidgetBundle: WidgetBundle {
    var body: some Widget {
        PinnedSpoolWidget()
        LowestSpoolsWidget()
    }
}
