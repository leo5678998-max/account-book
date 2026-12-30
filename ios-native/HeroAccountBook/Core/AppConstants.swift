import SwiftUI

enum AppConstants {
    static let defaultServerURL = "https://hero-account-book-leo.fly.dev"
    static let appDisplayName = "英雄記帳"
    static let appVersion = "3.6.1 Native"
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
        static let lastForegroundInvoiceSyncTs = "hero.lastFgInvoiceSyncTs"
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

enum DS {
    enum Radius {
        static let sm: CGFloat = 8
        static let md: CGFloat = 10
        static let lg: CGFloat = 14
        static let xl: CGFloat = 16
    }

    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }
}

struct TactileButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    var haptic: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.82 : 1.0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct ThemePalette {
    let style: AppConstants.ThemeStyle

    var backgroundPrimary: Color {
        switch style {
        case .courage: return Color(red: 0.09, green: 0.07, blue: 0.12)
        case .midnight: return Color(.systemGroupedBackground)
        }
    }

    var cardBackground: Color {
        switch style {
        case .courage: return Color(red: 0.14, green: 0.11, blue: 0.19)
        case .midnight: return Color(.secondarySystemGroupedBackground)
        }
    }

    var elevatedSurface: Color {
        switch style {
        case .courage: return Color(red: 0.19, green: 0.15, blue: 0.25)
        case .midnight: return Color(.tertiarySystemGroupedBackground)
        }
    }

    var hairline: Color {
        switch style {
        case .courage: return Color(red: 0.85, green: 0.65, blue: 0.80).opacity(0.22)
        case .midnight: return Color(.separator)
        }
    }

    var cardBorder: Color {
        switch style {
        case .courage: return Color(red: 0.85, green: 0.65, blue: 0.80).opacity(0.18)
        case .midnight: return Color(.separator).opacity(0.4)
        }
    }

    var accent: Color {
        switch style {
        case .courage: return Color(red: 0.92, green: 0.42, blue: 0.66)
        case .midnight: return Color(.systemBlue)
        }
    }

    var secondaryAccent: Color {
        Color(.systemGreen)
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
        (isCourageTheme && courageActive) ? "閣樓上的電腦" : "專業 CFP 財務顧問"
    }

    func advisorLoadingText(courageActive: Bool) -> String {
        (isCourageTheme && courageActive) ? "電腦正在計算中..." : "正在分析您的財務指標..."
    }

    static let courageWelcomeMessage = "有什麼財務問題快問，少廢話，我直接給重點！"
    static let midnightWelcomeMessage = "已同步最新收支與淨資產，直接提問即可，我會直講重點。"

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
        isCourageTheme ? "閣樓上的電腦" : "AI 財務顧問"
    }

    var settingsVersionLabel: String {
        isCourageTheme ? "英雄記帳 iOS 原生版" : "智慧財務帳本 iOS 原生版"
    }
}

struct ThemeArtworkBadge: View {
    let style: AppConstants.ThemeStyle
    let courageImageName: String
    let modernSystemImage: String
    var size: CGFloat = 52
    var cornerRadius: CGFloat = 12
    var showBorder: Bool = false

    private var palette: ThemePalette { ThemePalette(style: style) }

    var body: some View {
        let clampedRadius = min(max(cornerRadius, DS.Radius.sm), DS.Radius.xl)
        if style == .courage {
            Image(courageImageName)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: clampedRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: clampedRadius, style: .continuous)
                        .stroke(palette.hairline.opacity(showBorder ? 0.5 : 0), lineWidth: 0.5)
                )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: clampedRadius, style: .continuous)
                    .fill(palette.elevatedSurface)
                Image(systemName: modernSystemImage)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundColor(palette.accent)
            }
            .frame(width: size, height: size)
        }
    }
}
