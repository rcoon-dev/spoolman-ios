// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Testing
@testable import SpoolmanKit

struct SpoolmanKitTests {
    @Test func constants() {
        #expect(!SpoolmanKit.version.isEmpty)
        #expect(SpoolmanKit.defaultPort == 7912)
        #expect(SpoolmanKit.apiPath == "/api/v1")
    }
}
