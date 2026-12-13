import Foundation

struct CachedAppSnapshot: Codable {
    var accounts: [Account] = []
    var transactions: [Transaction] = []
    var bills: [Bill] = []
    var recurringSummary: RecurringExpenseSummary = RecurringExpenseSummary()
    var stockPortfolio: StockPortfolioSummary = StockPortfolioSummary()
    var installments: [InstallmentPlan] = []
    var categories: [String] = AppConstants.defaultCategories
    var pendingOfflineTransactions: [PendingOfflineTransaction] = []
    var lastSyncedAt: String?
    var appModeRaw: String?
    var onboardingCompleted: Bool?
    var paymentMethods: [PaymentMethodItem]?
    var categoryRules: [String: String]?
}

final class LocalCacheStore {
    static let shared = LocalCacheStore()
    private let fileName = "hero_account_book_snapshot_v3.json"
    private let ioQueue = DispatchQueue(label: "com.hero.accountbook.localcache", qos: .utility)

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return dir.appendingPathComponent(fileName)
    }

    func load() -> CachedAppSnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return CachedAppSnapshot()
        }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(CachedAppSnapshot.self, from: data)
        } catch {
            return CachedAppSnapshot()
        }
    }

    func save(_ snapshot: CachedAppSnapshot) {
        let targetURL = fileURL
        ioQueue.async {
            do {
                let data = try JSONEncoder().encode(snapshot)
                try data.write(to: targetURL, options: [.atomic])
            } catch {
                // Silently ignore local disk write race errors
            }
        }
    }

    func clear() {
        let targetURL = fileURL
        ioQueue.async {
            try? FileManager.default.removeItem(at: targetURL)
        }
    }
}
