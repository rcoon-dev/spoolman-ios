// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import Spoolman

struct SpoolmanAppTests {
    @Test func bundleIdentifierIsSet() {
        #expect(Bundle.main.bundleIdentifier?.isEmpty == false)
    }
}
