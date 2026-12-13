import SwiftUI
import Charts

struct TrendsAndAdvisorView: View {
    @EnvironmentObject var store: AppStore
    let onOpenSettings: () -> Void

    enum SubViewMode: String, CaseIterable {
        case charts = "財務趨勢報表"
        case advisor = "AI 財務顧問"

        func title(for palette: ThemePalette) -> String {
            switch self {
            case .charts: return rawValue
            case .advisor: return palette.advisorTabTitle
            }
        }
    }

    @State private var mode: SubViewMode = .charts
    @State private var selectedRangeMonths: Int = 6
    @State private var questionInput: String = ""
    @State private var isAskingAdvisor = false

    private var quickQuestions: [String] {
        [
            store.palette.isCourageTheme
                ? "幫我毒舌檢視這個月的消費漏洞！"
                : "幫我檢視這個月有哪些可優化的支出項目？",
            "以我目前的儲蓄率，多久能存到下一桶金？",
            "評估我的固定開銷佔收入比例是否健康？"
        ]
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("模式", selection: $mode) {
                    ForEach(SubViewMode.allCases, id: \.self) { m in
                        Text(m.title(for: store.palette)).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                if mode == .charts {
                    chartsScrollContent
                } else {
                    advisorChatContent
                }
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(mode == .charts ? "財務趨勢分析" : store.palette.advisorTabTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape.fill")
                    }
                }
            }
        }
    }

    // MARK: - Charts View

    private var chartsScrollContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    Text("統計區間")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Picker("區間", selection: $selectedRangeMonths) {
                        Text("近 6 個月").tag(6)
                        Text("近 12 個月").tag(12)
                        Text("近 24 個月").tag(24)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }
                .onChange(of: selectedRangeMonths) { newMonths in
                    Task { await store.loadTrends(months: newMonths) }
                }

                if let trends = store.monthlyTrends {
                    kpiSummaryGrid(trends.summary)
                    incomeVsExpenseChartCard(trends.months_data)
                    if !store.isExpenseOnlyMode {
                        netWorthTrajectoryCard(trends.months_data)
                    }
                    monthlyBreakdownCard(trends.months_data)
                } else {
                    ProgressView("載入雲端統計報表中...")
                        .padding(.vertical, 40)
                }
            }
            .padding(16)
            .padding(.bottom, 24)
        }
        .refreshable {
            await store.loadTrends(months: selectedRangeMonths)
        }
    }

    private func kpiSummaryGrid(_ summary: TrendsSummary) -> some View {
        HStack(spacing: 10) {
            if store.isExpenseOnlyMode {
                kpiBox(title: "本月支出", value: Formatters.compactTWD(summary.current_month_expense), color: AppConstants.TransactionType.expense.tintColor)
                kpiBox(title: "月均支出", value: Formatters.compactTWD(summary.avg_monthly_expense), color: store.palette.accent)
                kpiBox(title: "較上月增減", value: String(format: "%+.1f%%", summary.expense_mom_pct), color: summary.expense_mom_pct <= 0 ? store.palette.secondaryAccent : .orange)
            } else {
                kpiBox(title: "月均收入", value: Formatters.compactTWD(summary.avg_monthly_income), color: AppConstants.TransactionType.income.tintColor)
                kpiBox(title: "月均支出", value: Formatters.compactTWD(summary.avg_monthly_expense), color: AppConstants.TransactionType.expense.tintColor)
                kpiBox(title: "本月儲蓄率", value: String(format: "%.1f%%", summary.current_month_savings_rate), color: store.palette.secondaryAccent)
            }
        }
    }

    private func kpiBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func incomeVsExpenseChartCard(_ items: [MonthlyTrendItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.isExpenseOnlyMode ? "各月消費支出趨勢" : "各月收支對比")
                .font(.subheadline.weight(.bold))

            Chart {
                ForEach(items) { item in
                    if !store.isExpenseOnlyMode {
                        BarMark(
                            x: .value("月份", item.label),
                            y: .value("金額", item.income)
                        )
                        .foregroundStyle(AppConstants.TransactionType.income.tintColor)
                        .position(by: .value("類別", "收入"))
                    }

                    BarMark(
                        x: .value("月份", item.label),
                        y: .value("金額", item.expense)
                    )
                    .foregroundStyle(AppConstants.TransactionType.expense.tintColor)
                    .position(by: .value("類別", "支出"))
                }
            }
            .frame(height: 200)
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func netWorthTrajectoryCard(_ items: [MonthlyTrendItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("月末資產水位走向")
                .font(.subheadline.weight(.bold))

            Chart(items) { item in
                LineMark(
                    x: .value("月份", item.label),
                    y: .value("存款水位", item.end_balance)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(store.palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 3))

                PointMark(
                    x: .value("月份", item.label),
                    y: .value("存款水位", item.end_balance)
                )
                .foregroundStyle(store.palette.secondaryAccent)
            }
            .frame(height: 180)
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func monthlyBreakdownCard(_ items: [MonthlyTrendItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("月份結餘明細")
                .font(.subheadline.weight(.bold))

            ForEach(items.reversed()) { item in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(item.full_label)
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(Formatters.twd(item.net, showSign: true))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(item.net >= 0 ? store.palette.secondaryAccent : .orange)
                    }
                    HStack {
                        let incomeText: String = {
                            if let est = item.estimated_salary_income, est > 0 {
                                return "收 \(Formatters.compactTWD(item.income)) (含預估月薪 \(Formatters.compactTWD(est)))"
                            }
                            return "收 \(Formatters.compactTWD(item.income))"
                        }()
                        Text("\(incomeText) · 支 \(Formatters.compactTWD(item.expense))")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Spacer()
                        if let top = item.top_categories.first {
                            Text("最大開銷：\(top.category) (\(Int(top.pct))%)")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    Divider().background(Color.white.opacity(0.08))
                }
            }
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - AI Advisor Chat View

    private var advisorChatContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageComputer",
                    modernSystemImage: "brain.head.profile",
                    size: 44,
                    cornerRadius: 10
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.palette.advisorHeaderTitle(courageActive: store.courageAdvisorMode))
                        .font(.subheadline.weight(.bold))
                    Text("自動結合您雲端真實淨資產與收支快照量化分析")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
                if store.palette.isCourageTheme {
                    Toggle("", isOn: $store.courageAdvisorMode)
                        .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(store.palette.cardBackground)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickQuestions, id: \.self) { q in
                                    Button {
                                        sendQuestion(q)
                                    } label: {
                                        Text(q)
                                            .font(.caption)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(store.palette.cardBackground)
                                            .foregroundColor(store.palette.accent)
                                            .clipShape(Capsule())
                                    }
                                    .disabled(isAskingAdvisor)
                                }
                            }
                        }

                        ForEach(store.advisorMessages) { msg in
                            HStack {
                                if msg.role == "user" { Spacer(minLength: 40) }
                                Text(msg.content)
                                    .font(.subheadline)
                                    .padding(12)
                                    .background(msg.role == "user" ? store.palette.accent : store.palette.cardBackground)
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                if msg.role != "user" { Spacer(minLength: 40) }
                            }
                            .id(msg.id)
                        }

                        if isAskingAdvisor {
                            HStack {
                                ProgressView()
                                    .padding(.trailing, 6)
                                Text(store.palette.advisorLoadingText(courageActive: store.courageAdvisorMode))
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                        }
                    }
                    .padding(16)
                }
                .onChange(of: store.advisorMessages.count) { _ in
                    if let lastId = store.advisorMessages.last?.id {
                        withAnimation {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                TextField("詢問理財建議、購屋預算或收支診斷...", text: $questionInput)
                    .textFieldStyle(.roundedBorder)
                Button {
                    sendQuestion(questionInput)
                } label: {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 16, weight: .bold))
                        .padding(10)
                        .background(store.palette.accent)
                        .foregroundColor(.white)
                        .clipShape(Circle())
                }
                .disabled(isAskingAdvisor || questionInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(store.palette.cardBackground)
        }
        .dismissKeyboardOnTapOutside()
    }

    private func sendQuestion(_ q: String) {
        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAskingAdvisor else { return }
        questionInput = ""
        isAskingAdvisor = true
        Task {
            await store.askAdvisor(trimmed)
            isAskingAdvisor = false
        }
    }
}
