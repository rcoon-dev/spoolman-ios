// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import SpoolmanKit

struct AddressTests {
    @Test func bareHostGetsDefaultPort() throws {
        let address = try ServerAddress("192.168.1.20")
        #expect(address.baseURL.absoluteString == "http://192.168.1.20:7912")
        #expect(address.apiURL.absoluteString == "http://192.168.1.20:7912/api/v1")
        #expect(address.description == "192.168.1.20:7912")
    }

    @Test func keepsExplicitPortAndBasePath() throws {
        let address = try ServerAddress("https://Home.Example.com/spoolman/")
        #expect(address.baseURL.absoluteString == "https://home.example.com/spoolman")
        #expect(address.url(["spool", "12"]).absoluteString == "https://home.example.com/spoolman/api/v1/spool/12")
        #expect(address.isHTTPS)
    }

    @Test func stripsPastedAPIPath() throws {
        #expect(try ServerAddress("http://spoolbox:7912/api/v1/").baseURL.absoluteString == "http://spoolbox:7912")
        #expect(try ServerAddress("http://spoolbox:7912/sm/api/v1/docs").baseURL.absoluteString == "http://spoolbox:7912/sm")
    }

    @Test func rejectsBadInput() {
        #expect(throws: ServerAddress.Problem.empty) { try ServerAddress("  ") }
        #expect(throws: ServerAddress.Problem.notHTTP) { try ServerAddress("ftp://x") }
        #expect(throws: ServerAddress.Problem.hasCredentials) { try ServerAddress("http://u:p@x") }
    }

    @Test func queryEncoding() throws {
        let address = try ServerAddress("http://x.test:7912")
        let url = address.url(["spool"], query: [URLQueryItem(name: "filament.material", value: "PLA+")])
        #expect(url.absoluteString == "http://x.test:7912/api/v1/spool?filament.material=PLA%2B")
    }

    @Test func codableRoundTrip() throws {
        let address = try ServerAddress("http://spoolman.example.ts.net:7912")
        let data = try JSONEncoder().encode(address)
        #expect(try JSONDecoder().decode(ServerAddress.self, from: data) == address)
    }
}

struct TransportSecurityTests {
    @Test func classifiesHosts() throws {
        #expect(TransportSecurity(try ServerAddress("https://spoolman.example.com")) == .encrypted)
        #expect(TransportSecurity(try ServerAddress("192.168.1.17")) == .plainHTTP)
        #expect(TransportSecurity(try ServerAddress("http://printer.local:7912")) == .plainHTTP)
        #expect(TransportSecurity(try ServerAddress("spoolbox")) == .plainHTTP)
        #expect(TransportSecurity(try ServerAddress("spoolman.home.arpa")) == .blocked)
        #expect(TransportSecurity(try ServerAddress("spoolman.example.ts.net")) == .tailscale)
        #expect(TransportSecurity(try ServerAddress("100.101.102.103")) == .tailscale)
        #expect(TransportSecurity(try ServerAddress("http://spoolman.example.com")) == .blocked)
        #expect(TransportSecurity(try ServerAddress("http://[fe80::1]:7912")) == .plainHTTP)
    }

    @Test func warnings() throws {
        #expect(TransportSecurity.encrypted.warning == nil)
        #expect(TransportSecurity.plainHTTP.warning?.contains("Not encrypted") == true)
        #expect(TransportSecurity.blocked.isAllowed == false)
        #expect(TransportSecurity.ipv4("100.200.1.1") != nil)
        #expect(!TransportSecurity.isTailscale("100.200.1.1"))
    }
}

struct ProxyAuthTests {
    @Test func basicHeader() throws {
        let credentials = try #require(ProxyCredentials.make(.basic(username: "proxyuser"), secret: "p@ss:word"))
        #expect(credentials.name == "Authorization")
        #expect(credentials.value == "Basic " + Data("proxyuser:p@ss:word".utf8).base64EncodedString())
    }

    @Test func customHeader() throws {
        let credentials = try #require(ProxyCredentials.make(.header(name: "X-Api-Key"), secret: "abc"))
        #expect(credentials == ProxyCredentials(name: "X-Api-Key", value: "abc"))
        #expect(ProxyCredentials.make(.header(name: "Host"), secret: "x") == nil)
        #expect(ProxyCredentials.make(.header(name: "Bad Header"), secret: "x") == nil)
        #expect(ProxyCredentials.make(.header(name: "X-Api-Key"), secret: "") == nil)
        #expect(ProxyCredentials.make(.none, secret: "x") == nil)
    }

    @Test func authIsCodable() throws {
        for auth in [ProxyAuth.none, .basic(username: "u"), .header(name: "Authorization")] {
            let data = try JSONEncoder().encode(auth)
            #expect(try JSONDecoder().decode(ProxyAuth.self, from: data) == auth)
        }
    }
}

struct ClientTests {
    func fixture(_ name: String) -> String {
        String(decoding: (try? Fixture.data(name)) ?? Data(), as: UTF8.self)
    }

    @Test func listsSpoolsWithQueryAndTotal() async throws {
        let spools = fixture("spools")
        let stub = StubServer { _ in .jsonHeaders(200, spools, ["X-Total-Count": "3"]) }
        var query = SpoolQuery(allowArchived: true, sort: "id:desc")
        query.material = "PLA"
        let page = try await stub.client().spools(query)
        #expect(page.items.count == 3)
        #expect(page.totalCount == 3)
        let seen = try #require(stub.requests.first)
        #expect(seen.method == "GET")
        #expect(seen.target == "/api/v1/spool?allow_archived=true&filament.material=PLA&sort=id:desc")
        #expect(seen.headers["Accept"] == "application/json")
    }

    @Test func basePathIsKept() async throws {
        let info = fixture("info")
        let stub = StubServer { _ in .json(200, info) }
        _ = try await stub.client(path: "/spoolman").info()
        #expect(stub.requests.first?.target == "/spoolman/api/v1/info")
    }

    @Test func sendsCredentialsOnlyAsHeader() async throws {
        let info = fixture("info")
        let stub = StubServer { _ in .json(200, info) }
        let client = stub.client(credentials: ProxyCredentials(name: "X-Api-Key", value: "s3cret"))
        _ = try await client.info()
        let seen = try #require(stub.requests.first)
        #expect(seen.headers["X-Api-Key"] == "s3cret")
        #expect(!seen.target.contains("s3cret"))
    }

    @Test func useAndMeasureBodies() async throws {
        let spool = fixture("spool")
        let stub = StubServer { _ in .json(200, spool) }
        let client = stub.client()
        _ = try await client.use(1, .weight(12.5))
        _ = try await client.use(1, .length(1000))
        _ = try await client.measure(1, grossWeight: 990)
        let seen = stub.requests
        #expect(seen.map(\.method) == ["PUT", "PUT", "PUT"])
        #expect(seen.map(\.target) == ["/api/v1/spool/1/use", "/api/v1/spool/1/use", "/api/v1/spool/1/measure"])
        #expect(String(decoding: seen[0].body, as: UTF8.self) == #"{"use_weight":12.5}"#)
        #expect(String(decoding: seen[1].body, as: UTF8.self) == #"{"use_length":1000}"#)
        #expect(String(decoding: seen[2].body, as: UTF8.self) == #"{"weight":990}"#)
        #expect(seen[0].headers["Content-Type"] == "application/json")
    }

    @Test func createPatchArchiveDelete() async throws {
        let spool = fixture("spool")
        let deleted = fixture("spool_deleted")
        let stub = StubServer { seen in seen.method == "DELETE" ? .json(200, deleted) : .json(200, spool) }
        let client = stub.client()
        _ = try await client.createSpool(SpoolCreate(filamentID: 1))
        _ = try await client.setArchived(1, true)
        try await client.deleteSpool(1)
        let seen = stub.requests
        #expect(seen.map(\.method) == ["POST", "PATCH", "DELETE"])
        #expect(String(decoding: seen[1].body, as: UTF8.self) == #"{"archived":true}"#)
        #expect(seen[2].target == "/api/v1/spool/1")
    }

    @Test func catalogRoutes() async throws {
        let stub = StubServer { seen in
            switch seen.target {
            case let t where t.hasPrefix("/api/v1/filament"): return .json(200, "[]")
            case let t where t.hasPrefix("/api/v1/vendor"): return .json(200, "[]")
            case "/api/v1/setting/currency": return .json(200, #"{"value":"\"USD\"","is_set":true,"type":"string"}"#)
            case "/api/v1/field/spool": return .json(200, "[]")
            default: return .json(200, #"["a"]"#)
            }
        }
        let client = stub.client()
        var query = FilamentQuery(sort: "name:asc")
        query.vendorIDs = [1, 2]
        _ = try await client.filaments(query)
        _ = try await client.vendors()
        #expect(try await client.currency() == "USD")
        #expect(try await client.materials() == ["a"])
        #expect(try await client.locations() == ["a"])
        #expect(try await client.lotNumbers() == ["a"])
        _ = try await client.extraFields("spool")
        let targets = stub.requests.map(\.target)
        #expect(targets.contains("/api/v1/filament?vendor.id=1,2&sort=name:asc"))
        #expect(targets.contains("/api/v1/vendor?sort=name:asc"))
        #expect(targets.contains("/api/v1/lot-number"))
    }

    @Test func mapsSpoolmanErrors() async throws {
        let notFound = fixture("error_404")
        let invalid = fixture("error_422")
        let inUse = fixture("error_filament_in_use")
        let stub = StubServer { seen in
            switch seen.target {
            case "/api/v1/spool/999999": return .json(404, notFound)
            case "/api/v1/spool": return .json(422, invalid)
            default: return .json(403, inUse)
            }
        }
        let client = stub.client()
        await #expect(throws: SpoolmanError.notFound("No spool with ID 999999 found.")) {
            _ = try await client.spool(999999)
        }
        await #expect(throws: SpoolmanError.validation("filament_id: Field required")) {
            _ = try await client.createSpool(SpoolCreate(filamentID: 0))
        }
        do {
            _ = try await client.filament(1)
            Issue.record("expected a refusal")
        } catch let error as SpoolmanError {
            guard case .refused(let detail) = error else { Issue.record("got \(error)"); return }
            #expect(detail.hasPrefix("Failed to delete filament"))
        }
    }

    @Test func proxyResponsesMeanCredentials() async throws {
        let stub = StubServer { seen in
            switch seen.target {
            case "/api/v1/info": return .typed(401, "text/html", "<html>Unauthorized</html>")
            case "/api/v1/health": return .typed(403, "text/html", "<!DOCTYPE html><title>Forbidden</title>")
            case "/api/v1/spool": return .redirect(302, "https://auth.example.com/login")
            default: return .typed(200, "text/html", "<!doctype html><form><input type=\"password\"></form>")
            }
        }
        let client = stub.client()
        await #expect(throws: SpoolmanError.needsCredentials) { _ = try await client.info() }
        await #expect(throws: SpoolmanError.needsCredentials) { _ = try await client.health() }
        await #expect(throws: SpoolmanError.needsCredentials) { _ = try await client.spools() }
        await #expect(throws: SpoolmanError.needsCredentials) { _ = try await client.vendors() }
    }

    @Test func otherAppsAreNotSpoolman() async throws {
        let stub = StubServer { seen in
            seen.target == "/api/v1/info"
                ? .json(200, #"{"name":"something else"}"#)
                : .typed(404, "text/plain", "Not Found")
        }
        let client = stub.client()
        await #expect(throws: SpoolmanError.notSpoolman) { _ = try await client.info() }
        await #expect(throws: SpoolmanError.notSpoolman) { _ = try await client.health() }
    }

    @Test func transportErrors() async throws {
        let stub = StubServer { _ in .fail(.cannotConnectToHost) }
        await #expect(throws: SpoolmanError.unreachable("Nothing is listening at that address.")) {
            _ = try await stub.client().info()
        }
        #expect(SpoolmanError.from(transport: URLError(.appTransportSecurityRequiresSecureConnection)) == .insecureHTTP)
        #expect(SpoolmanError.from(transport: URLError(.serverCertificateUntrusted)) == .untrustedCertificate)
        #expect(SpoolmanError.from(transport: CancellationError()) == .cancelled)
    }

    @Test func messagesNeverEchoSecrets() {
        let all: [SpoolmanError] = [.needsCredentials, .refused(""), .notFound(""), .validation("x"),
                                    .server(500, ""), .unreachable("r"), .insecureHTTP,
                                    .untrustedCertificate, .decoding("T"), .notSpoolman,
                                    .invalidAddress, .cancelled]
        for error in all { #expect(!error.userMessage.isEmpty) }
        #expect(SpoolmanError.validation("Only specify either use_weight or use_length.").userMessage
                == "Spoolman rejected the request: Only specify either use_weight or use_length.")
    }
}
