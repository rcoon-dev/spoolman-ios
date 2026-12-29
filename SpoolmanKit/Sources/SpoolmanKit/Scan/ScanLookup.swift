// Spoolman for iOS. Copyright (c) 2026 Shikkie. Personal use and modification allowed;
// no redistribution of modified versions; revenue-generating use needs a license. See LICENSE.

import Foundation

/// The outcome of looking a scanned code up on the current server.
public enum ScanOutcome: Equatable, Sendable {
    case spool(Spool)
    /// The label names a spool that isn't on this server (deleted, or from another server).
    case spoolMissing(Int)
    case filament(Filament)
    case filamentMissing(Int)
    /// A label URL that names another host or base path. Nothing was looked up yet.
    case otherServer(ScanTarget, label: LabelLocation)
    /// Filaments whose article number matches the barcode; empty when none does.
    case articleMatches(ProductBarcode, [Filament])
    case unknown(String)
    case failed(SpoolmanError)
}

/// Looks scanned codes up on one server.
public struct ScanLookup: Sendable {
    public let client: SpoolmanClient

    public init(client: SpoolmanClient) {
        self.client = client
    }

    /// Looks up a code scanned to open a spool or filament.
    ///
    /// A label URL for another server stops at `.otherServer` unless `allowOtherServer` is set
    /// (the user chose to look the ID up here anyway).
    public func resolve(_ code: ScannedCode, allowOtherServer: Bool = false) async -> ScanOutcome {
        switch code {
        case .label(let target, let location):
            if let location, !allowOtherServer, LabelCode.isDifferentServer(location, than: client.address) {
                return .otherServer(target, label: location)
            }
            return await lookUp(target)
        case .product(let barcode):
            return await matchArticle(barcode)
        case .unknown(let text):
            return .unknown(text)
        }
    }

    /// Fetches the spool or filament a label names.
    public func lookUp(_ target: ScanTarget) async -> ScanOutcome {
        do {
            switch target {
            case .spool(let id):
                return .spool(try await client.spool(id))
            case .filament(let id):
                return .filament(try await client.filament(id))
            }
        } catch {
            let mapped = SpoolmanError.from(transport: error)
            guard case .notFound = mapped else { return .failed(mapped) }
            switch target {
            case .spool(let id): return .spoolMissing(id)
            case .filament(let id): return .filamentMissing(id)
            }
        }
    }

    /// Filaments whose `article_number` is the barcode.
    ///
    /// Every filament is read and compared here. Spoolman's `article_number` filter is a
    /// partial search on the stored text, so it misses an article number saved with spaces or
    /// hyphens, or without the leading zero a UPC-A scan of an EAN-13 carries.
    public func matchArticle(_ barcode: ProductBarcode) async -> ScanOutcome {
        do {
            let all = try await client.filaments().items
            return .articleMatches(barcode, ArticleMatch.matches(barcode.digits, in: all))
        } catch {
            return .failed(SpoolmanError.from(transport: error))
        }
    }

    /// What a code scanned while adding a spool means for the filament choice.
    public func resolveForNewSpool(_ code: ScannedCode, allowOtherServer: Bool = false) async -> NewSpoolScan {
        switch code {
        case .product(let barcode):
            switch await matchArticle(barcode) {
            case .articleMatches(let barcode, let matches): return .article(barcode, matches)
            case .failed(let error): return .failed(error)
            default: return .article(barcode, [])
            }
        case .label(.filament(let id), _):
            switch await resolve(code, allowOtherServer: allowOtherServer) {
            case .filament(let filament): return .filament(filament)
            case .filamentMissing: return .filamentMissing(id)
            case .otherServer(let target, let label): return .otherServer(target, label: label)
            case .failed(let error): return .failed(error)
            default: return .filamentMissing(id)
            }
        case .label(.spool(let id), _):
            switch await resolve(code, allowOtherServer: allowOtherServer) {
            case .spool(let spool): return .filament(spool.filament)
            case .spoolMissing: return .spoolMissing(id)
            case .otherServer(let target, let label): return .otherServer(target, label: label)
            case .failed(let error): return .failed(error)
            default: return .spoolMissing(id)
            }
        case .unknown(let text):
            return .unknown(text)
        }
    }
}

/// The outcome of scanning while adding a spool.
public enum NewSpoolScan: Equatable, Sendable {
    /// A filament label, or a spool label whose spool's filament is used.
    case filament(Filament)
    case filamentMissing(Int)
    case spoolMissing(Int)
    case otherServer(ScanTarget, label: LabelLocation)
    case article(ProductBarcode, [Filament])
    case unknown(String)
    case failed(SpoolmanError)
}

/// Compares article numbers with scanned barcodes.
public enum ArticleMatch {
    /// Whether an article number names the same product as a scanned code.
    public static func matches(_ articleNumber: String?, code: String) -> Bool {
        guard let articleNumber else { return false }
        let article = ProductBarcode.compact(articleNumber)
        let scanned = ProductBarcode.compact(code)
        guard !article.isEmpty, !scanned.isEmpty else { return false }
        if article.lowercased() == scanned.lowercased() { return true }
        if let a = ProductBarcode.gtin14(article), let b = ProductBarcode.gtin14(scanned) {
            return a == b
        }
        return false
    }

    /// The filaments whose article number matches, in the order given.
    public static func matches(_ code: String, in filaments: [Filament]) -> [Filament] {
        filaments.filter { matches($0.articleNumber, code: code) }
    }
}
