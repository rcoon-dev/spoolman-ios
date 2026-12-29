// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
import Testing
@testable import SpoolmanKit

@Suite struct WidgetSnapshotTests {
    let vendor = Vendor(id: 1, name: "ELEGOO")

    func spool(_ id: Int, remaining: Double?, initial: Double? = 1000, archived: Bool = false,
               color: String? = "FF0000", length: Double? = nil) -> Spool {
        var filament = Filament(id: id, name: "PLA \(id)", vendor: vendor, material: "PLA", weight: 1000)
        filament.colorHex = color
        return Spool(id: id, filament: filament, remainingWeight: remaining, initialWeight: initial,
                     remainingLength: length, archived: archived)
    }

    func snapshot(_ spools: [Spool]) -> WidgetSnapshot {
        WidgetSnapshot.make(serverID: "server-1", serverName: "Home", spools: spools,
                            now: Date(timeIntervalSince1970: 1_000_000))
    }

    @Test func entryCopiesDisplayData() {
        let entry = WidgetSpool(spool: spool(4, remaining: 812.5, color: "#ff0000", length: 270_000))
        #expect(entry.id == 4)
        #expect(entry.name == "ELEGOO - PLA 4")
        #expect(entry.filamentName == "PLA 4")
        #expect(entry.vendorName == "ELEGOO")
        #expect(entry.colorHex == "FF0000")
        #expect(entry.remainingWeight == 812.5)
        #expect(entry.remainingLength == 270_000)
        #expect(entry.percent == 81)
        #expect(WidgetText.remaining(entry) == "812.5 g")
        #expect(WidgetText.percent(entry) == "81%")
        #expect(WidgetText.length(entry) == "270 m")
    }

    @Test func unknownRemaining() {
        let entry = WidgetSpool(spool: spool(5, remaining: nil))
        #expect(entry.percent == nil)
        #expect(WidgetText.percent(entry) == "\u{2013}")
        #expect(WidgetText.remaining(entry) == "\u{2013}")
        #expect(WidgetText.length(entry) == nil)
    }

    @Test func lowestOrdersByShareThenWeightAndSkipsArchived() {
        let s = snapshot([
            spool(1, remaining: 900),
            spool(2, remaining: 100),
            spool(3, remaining: 50, archived: true),
            spool(4, remaining: 300, initial: 3000),  // 10%, heavier than #2 and #5
            spool(5, remaining: 100),
        ])
        let lowest = s.lowestSpools(limit: 3).map(\.id)
        #expect(lowest == [2, 5, 4])
    }

    @Test func lowestPutsUnknownShareAfterKnown() {
        var unknown = spool(6, remaining: 20, initial: nil)
        unknown.filament.weight = nil
        let s = snapshot([unknown, spool(7, remaining: 990), spool(8, remaining: nil)])
        #expect(s.lowestSpools(limit: 5).map(\.id) == [7, 6])
        #expect(s.lowestSpools(limit: 0).isEmpty)
    }

    @Test func pickerListsActiveFirst() {
        let s = snapshot([spool(1, remaining: 1, archived: true), spool(2, remaining: 1)])
        #expect(s.pickerSpools.map(\.id) == [2, 1])
        #expect(s.spool(1)?.archived == true)
        #expect(s.spool(99) == nil)
    }

    @Test func storeRoundTripAndSkipUnchanged() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetSnapshotStore(directory: dir)
        #expect(store.read() == nil)
        let first = snapshot([spool(1, remaining: 500)])
        #expect(try store.write(first) == true)
        #expect(store.read() == first)

        var later = first
        later.generatedAt = first.generatedAt.addingTimeInterval(60)
        #expect(try store.write(later) == false)
        #expect(store.read()?.generatedAt == first.generatedAt)

        later.generatedAt = first.generatedAt.addingTimeInterval(16 * 60)
        #expect(try store.write(later) == true)

        let changed = snapshot([spool(1, remaining: 400)])
        #expect(try store.write(changed) == true)
        #expect(store.read()?.spool(1)?.remainingWeight == 400)

        store.clear()
        #expect(store.read() == nil)
    }

    @Test func snapshotHasNoSecretsOrAddresses() throws {
        let store = WidgetSnapshotStore(directory: FileManager.default.temporaryDirectory)
        let data = try store.encode(snapshot([spool(1, remaining: 500)]))
        let text = String(decoding: data, as: UTF8.self)
        for key in ["password", "secret", "header", "address", "url", "http"] {
            #expect(!text.lowercased().contains(key))
        }
        #expect(text.contains("\"serverID\":\"server-1\""))
    }

    @Test func newerSchemaIsIgnored() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = WidgetSnapshotStore(directory: dir)
        var future = snapshot([spool(1, remaining: 5)])
        future.schemaVersion = WidgetSnapshot.currentSchemaVersion + 1
        try store.write(future)
        #expect(store.read() == nil)
        try Data("not json".utf8).write(to: store.url)
        #expect(store.read() == nil)
    }

    @Test func stalenessAndUpdatedText() {
        let t0 = Date(timeIntervalSince1970: 0)
        #expect(!WidgetText.isStale(generatedAt: t0, now: t0.addingTimeInterval(5 * 3600)))
        #expect(WidgetText.isStale(generatedAt: t0, now: t0.addingTimeInterval(6 * 3600)))
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(30)) == "Updated just now")
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(5 * 60)) == "Updated 5 min ago")
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(3 * 3600)) == "Updated 3 hr ago")
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(25 * 3600)) == "Updated 1 day ago")
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(72 * 3600)) == "Updated 3 days ago")
        #expect(WidgetText.updated(generatedAt: t0, now: t0.addingTimeInterval(-50)) == "Updated just now")
        #expect(WidgetText.updatedShort(generatedAt: t0, now: t0.addingTimeInterval(5 * 60)) == "5m")
        #expect(WidgetText.updatedShort(generatedAt: t0, now: t0.addingTimeInterval(3 * 3600)) == "3h")
        #expect(WidgetText.updatedShort(generatedAt: t0, now: t0.addingTimeInterval(50 * 3600)) == "2d")
    }

    @Test func deepLinks() {
        let server = "6F1C2D3E-0000-4000-8000-000000000001"
        let url = SpoolDeepLink.url(spoolID: 12, serverID: server)
        #expect(url.absoluteString == "spoolman://spool/12?server=\(server)")
        #expect(SpoolDeepLink.parse(url) == SpoolDeepLink.Target(spoolID: 12, serverID: server))
        #expect(SpoolDeepLink.parse(URL(string: "SPOOLMAN://spool/7")!) == SpoolDeepLink.Target(spoolID: 7))
        #expect(SpoolDeepLink.parse(SpoolDeepLink.url(spoolID: 3, serverID: nil))?.serverID == nil)
        #expect(SpoolDeepLink.parse(URL(string: "spoolman://spool/0")!) == nil)
        #expect(SpoolDeepLink.parse(URL(string: "spoolman://spool/abc")!) == nil)
        #expect(SpoolDeepLink.parse(URL(string: "spoolman://spool/1/2")!) == nil)
        #expect(SpoolDeepLink.parse(URL(string: "https://spool/1")!) == nil)
        #expect(SpoolDeepLink.parse(SpoolDeepLink.listURL) == nil)
        #expect(SpoolDeepLink.isListURL(SpoolDeepLink.listURL))
        #expect(!SpoolDeepLink.isListURL(url))
    }

    @Test func appGroupIdentifierFromInfo() {
        // No Info.plist key in the test bundle, and no Darwin container on Linux.
        #expect(SharedContainer.appGroupIdentifier(in: Bundle(for: BundleToken.self)) == nil
                || SharedContainer.appGroupIdentifier(in: Bundle(for: BundleToken.self))?.isEmpty == false)
        #if !canImport(Darwin)
        #expect(SharedContainer.snapshotURL() == nil)
        #endif
    }

    @Test func reloadThrottle() {
        var throttle = WidgetReloadThrottle(minimumInterval: 10)
        let t0 = Date(timeIntervalSince1970: 100)
        #expect(throttle.delay(now: t0) == 0)
        var allowed = throttle.shouldReload(now: t0)
        #expect(allowed)
        allowed = throttle.shouldReload(now: t0.addingTimeInterval(4))
        #expect(!allowed)
        #expect(throttle.delay(now: t0.addingTimeInterval(4)) == 6)
        allowed = throttle.shouldReload(now: t0.addingTimeInterval(10))
        #expect(allowed)
        allowed = throttle.shouldReload(now: t0)  // clock went backwards
        #expect(allowed)
    }
}

private final class BundleToken {}
