import SwiftUI

enum AppConstants {
    static let defaultServerURL = "https://hero-account-book-leo.fly.dev"
    static let appDisplayName = "英雄記帳"
    static let appVersion = "3.5.6 Native"
    static let oauthCallbackScheme = "heroaccountbook"

    enum StorageKeys {
        static let serverURL = "hero.serverURL"
        static let accessToken = "hero.accessToken"
        static let currentUsername = "hero.currentUsername"
        static let currentDisplayName = "hero.currentDisplayName"
        static let themeStyle = "hero.themeStyle"
        static let courageAdvisorMode = "hero.courageAdvisorMode"
        static let appUsageMode = "hero.appUsageMode"
        static let onboardingCompleted = "hero.onboardingCompleted"
    }

    enum AppUsageMode: String, CaseIterable, Identifiable, Codable {
        case expenseOnly = "EXPENSE_ONLY"
        case fullAsset = "FULL_ASSET"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .expenseOnly: return "單純記錄支出"
            case .fullAsset: return "詳細監控資產"
            }
        }

        var subtitle: String {
            switch self {
            case .expenseOnly:
                return "專注記錄日常消費與分類統計，不需管理帳戶存款、月薪或股票資產"
            case .fullAsset:
                return "完整追蹤各家銀行活存、每月薪資、固定開銷、信用卡帳單與台美股淨值"
            }
        }

        var iconName: String {
            switch self {
            case .expenseOnly: return "bolt.heart.fill"
            case .fullAsset: return "chart.pie.fill"
            }
        }
    }

    static let paymentMethodIconOptions: [(label: String, icon: String)] = [
        ("信用卡", "creditcard.fill"),
        ("行動條碼", "qrcode.viewfinder"),
        ("Apple Pay", "creditcard.and.123"),
        ("現金鈔票", "banknote.fill"),
        ("感應支付", "wave.3.right.circle.fill"),
        ("銀行扣款", "building.columns.fill"),
        ("電子票證", "tram.fill"),
        ("網購錢包", "bag.fill")
    ]

    enum TransactionType: String, CaseIterable, Identifiable, Codable {
        case expense = "EXPENSE"
        case income = "INCOME"
        case transfer = "TRANSFER"
        case refund = "REFUND"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .expense: return "支出"
            case .income: return "收入"
            case .transfer: return "轉帳"
            case .refund: return "退款"
            }
        }

        var iconName: String {
            switch self {
            case .expense: return "arrow.up.right.circle.fill"
            case .income: return "arrow.down.left.circle.fill"
            case .transfer: return "arrow.left.arrow.right.circle.fill"
            case .refund: return "arrow.uturn.backward.circle.fill"
            }
        }

        var tintColor: Color {
            switch self {
            case .expense: return Color(red: 0.96, green: 0.40, blue: 0.52)
            case .income: return Color(red: 0.20, green: 0.83, blue: 0.60)
            case .transfer: return Color(red: 0.38, green: 0.65, blue: 0.98)
            case .refund: return Color(red: 0.98, green: 0.75, blue: 0.24)
            }
        }
    }

    enum AccountType: String, CaseIterable, Identifiable, Codable {
        case savings = "SAVINGS"
        case credit = "CREDIT"
        case cash = "CASH"
        case investment = "INVESTMENT"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .savings: return "銀行活存"
            case .credit: return "信用卡"
            case .cash: return "現金錢包"
            case .investment: return "投資帳戶"
            }
        }

        var iconName: String {
            switch self {
            case .savings: return "building.columns.fill"
            case .credit: return "creditcard.fill"
            case .cash: return "banknote.fill"
            case .investment: return "chart.line.uptrend.xyaxis"
            }
        }
    }

    enum BillStatus {
        static let pending = "PENDING"
        static let paid = "PAID"
        static let verified = "VERIFIED"
    }

    enum StatementMatchStatus {
        static let exactMatch = "EXACT_MATCH"
        static let amountDiff = "AMOUNT_DIFF"
        static let missingInLedger = "MISSING_IN_LEDGER"
    }

    enum RecurringFrequency {
        static let monthly = "MONTHLY"
        static let yearly = "YEARLY"
    }

    enum DocumentType {
        static let expenseReceipt = "EXPENSE_RECEIPT"
        static let creditCardBill = "CREDIT_CARD_BILL"
        static let salarySlip = "SALARY_SLIP"
    }

    enum ThemeStyle: String, CaseIterable, Identifiable {
        case courage = "courage"
        case midnight = "midnight"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .courage: return "膽小狗英雄（暗黑紫粉）"
            case .midnight: return "極簡深邃藍（商務現代）"
            }
        }
    }

    static let supportedCurrencies = ["TWD", "USD", "JPY", "EUR", "CNY", "HKD", "KRW"]

    static let defaultCategories: [String] = [
        "飲食", "日常採買", "交通", "娛樂", "購物",
        "醫療", "居住", "水電瓦斯", "通訊網路", "保險",
        "教育學習", "投資理財", "旅遊", "薪資", "獎金", "其他"
    ]

    static func categoryIcon(for category: String) -> String {
        if category.contains("飲") || category.contains("餐") || category.contains("食") { return "fork.knife" }
        if category.contains("採買") || category.contains("超商") || category.contains("日用") { return "cart.fill" }
        if category.contains("交") || category.contains("車") || category.contains("油") { return "tram.fill" }
        if category.contains("娛") || category.contains("遊戲") || category.contains("影") { return "gamecontroller.fill" }
        if category.contains("購") || category.contains("衣") || category.contains("百貨") { return "bag.fill" }
        if category.contains("醫") || category.contains("藥") || category.contains("健保") { return "cross.case.fill" }
        if category.contains("居") || category.contains("房") || category.contains("租") { return "house.fill" }
        if category.contains("水電") || category.contains("瓦斯") { return "bolt.fill" }
        if category.contains("通訊") || category.contains("網路") || category.contains("電信") { return "wifi" }
        if category.contains("保") { return "shield.checkered" }
        if category.contains("教") || category.contains("書") { return "book.fill" }
        if category.contains("投") || category.contains("股") { return "chart.bar.fill" }
        if category.contains("旅") { return "airplane" }
        if category.contains("薪") || category.contains("獎") { return "dollarsign.circle.fill" }
        return "tag.fill"
    }
}

struct ThemePalette {
    let style: AppConstants.ThemeStyle

    var backgroundPrimary: Color {
        switch style {
        case .courage: return Color(red: 0.11, green: 0.08, blue: 0.14)
        case .midnight: return Color(red: 0.06, green: 0.09, blue: 0.16)
        }
    }

    var cardBackground: Color {
        switch style {
        case .courage: return Color(red: 0.17, green: 0.12, blue: 0.21)
        case .midnight: return Color(red: 0.11, green: 0.15, blue: 0.24)
        }
    }

    var cardBorder: Color {
        switch style {
        case .courage: return Color(red: 0.93, green: 0.45, blue: 0.67).opacity(0.26)
        case .midnight: return Color(red: 0.38, green: 0.65, blue: 0.98).opacity(0.22)
        }
    }

    var accent: Color {
        switch style {
        case .courage: return Color(red: 0.93, green: 0.38, blue: 0.64)
        case .midnight: return Color(red: 0.28, green: 0.58, blue: 0.98)
        }
    }

    var secondaryAccent: Color {
        switch style {
        case .courage: return Color(red: 0.62, green: 0.89, blue: 0.36)
        case .midnight: return Color(red: 0.20, green: 0.83, blue: 0.60)
        }
    }

    var isCourageTheme: Bool {
        style == .courage
    }

    var appTitle: String {
        isCourageTheme ? "英雄記帳" : "智慧財務帳本"
    }

    var advisorTabTitle: String {
        isCourageTheme ? "閣樓老電腦 AI" : "AI 財務顧問"
    }

    func advisorHeaderTitle(courageActive: Bool) -> String {
        (isCourageTheme && courageActive) ? "閣樓上的傲嬌毒舌老電腦" : "專業 CFP 財務顧問"
    }

    func advisorLoadingText(courageActive: Bool) -> String {
        (isCourageTheme && courageActive) ? "老電腦正在噼啪敲打鍵盤計算中..." : "正在分析您的財務指標..."
    }

    static let courageWelcomeMessage = "哼！本大爺是閣樓上的全知電腦。你的每一筆存款與亂花錢紀錄都在我的掌握之中，想問什麼財務問題就快敲鍵盤吧，小笨狗！"
    static let midnightWelcomeMessage = "您好，我是您的 AI 財務顧問。我已同步您雲端即時的淨資產、收支明細與現金流數據，歡迎隨時提問或點擊上方建議問題進行財務健檢。"

    var advisorWelcomeMessage: String {
        isCourageTheme ? Self.courageWelcomeMessage : Self.midnightWelcomeMessage
    }

    var emptyTransactionsText: String {
        isCourageTheme ? "「咦？英雄找遍了地板，還沒看到交易紀錄！」" : "尚無任何交易紀錄，點擊右上角或下方按鈕即可快速記帳。"
    }

    var emptyFilteredTransactionsText: String {
        isCourageTheme ? "「咦？英雄找遍了地板，沒看到符合條件的交易！」" : "沒有符合篩選條件的交易紀錄。"
    }

    var onboardingWelcomeTitle: String {
        isCourageTheme ? "歡迎使用英雄記帳" : "歡迎使用智慧財務帳本"
    }

    var onboardingStep5AdvisorMention: String {
        isCourageTheme ? "閣樓老電腦顧問" : "AI 財務顧問"
    }

    var settingsVersionLabel: String {
        isCourageTheme ? "英雄記帳 iOS 原生版" : "智慧財務帳本 iOS 原生版"
    }
}

struct ThemeArtworkBadge: View {
    let style: AppConstants.ThemeStyle
    let courageImageName: String
    let modernSystemImage: String
    var size: CGFloat = 60
    var cornerRadius: CGFloat = 16
    var showBorder: Bool = false

    private var palette: ThemePalette { ThemePalette(style: style) }

    var body: some View {
        if style == .courage {
            Image(courageImageName)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(palette.accent.opacity(showBorder ? 0.65 : 0), lineWidth: showBorder ? 1.5 : 0)
                )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [palette.accent.opacity(0.28), palette.secondaryAccent.opacity(0.18)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: modernSystemImage)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [palette.accent, palette.secondaryAccent],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(palette.cardBorder, lineWidth: 1.2)
            )
        }
    }
}
