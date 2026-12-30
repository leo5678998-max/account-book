import SwiftUI
import Charts
import UIKit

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
    @State private var expandedMonths: Set<String> = []
    @FocusState private var isAdvisorInputFocused: Bool

    private var quickQuestions: [(label: String, prompt: String)] {
        [
            (
                label: "本月消費漏洞",
                prompt: store.palette.isCourageTheme
                    ? "直接指出我這個月最大的消費漏洞與改進重點"
                    : "直接指出這個月最該縮減的開銷項目與金額"
            ),
            (label: "存下一桶金", prompt: "以我目前的儲蓄率，多久能存到下一桶金？"),
            (label: "固定開銷健檢", prompt: "我的固定開銷佔收入比例是否健康？"),
            (label: "月底可花額度", prompt: "以本月目前收支來看，月底前安全可花預算還剩多少？")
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
            .onChange(of: mode) { _ in
                isAdvisorInputFocused = false
                DispatchQueue.main.async {
                    UIApplication.hideKeyboard()
                }
            }
            .onDisappear {
                isAdvisorInputFocused = false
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
            VStack(spacing: DS.Spacing.xl) {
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
            .padding(DS.Spacing.lg)
            .padding(.bottom, DS.Spacing.xl)
        }
        .refreshable {
            await store.loadTrends(months: selectedRangeMonths)
        }
    }

    private func kpiSummaryGrid(_ summary: TrendsSummary) -> some View {
        HStack(spacing: 0) {
            if store.isExpenseOnlyMode {
                kpiBox(title: "本月支出", value: Formatters.compactTWD(summary.current_month_expense), color: AppConstants.TransactionType.expense.tintColor)
                Divider().frame(height: 32)
                kpiBox(title: "月均支出", value: Formatters.compactTWD(summary.avg_monthly_expense), color: .primary)
                    .padding(.leading, DS.Spacing.md)
                Divider().frame(height: 32)
                kpiBox(title: "較上月增減", value: String(format: "%+.1f%%", summary.expense_mom_pct), color: summary.expense_mom_pct <= 0 ? Color(.systemGreen) : Color(.systemOrange))
                    .padding(.leading, DS.Spacing.md)
            } else {
                kpiBox(title: "月均收入", value: Formatters.compactTWD(summary.avg_monthly_income), color: AppConstants.TransactionType.income.tintColor)
                Divider().frame(height: 32)
                kpiBox(title: "月均支出", value: Formatters.compactTWD(summary.avg_monthly_expense), color: AppConstants.TransactionType.expense.tintColor)
                    .padding(.leading, DS.Spacing.md)
                Divider().frame(height: 32)
                kpiBox(title: "本月儲蓄率", value: String(format: "%.1f%%", summary.current_month_savings_rate), color: store.palette.accent)
                    .padding(.leading, DS.Spacing.md)
            }
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private func kpiBox(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundColor(.secondary)
            Text(value)
                .font(.headline.weight(.semibold).monospacedDigit())
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func incomeVsExpenseChartCard(_ items: [MonthlyTrendItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(store.isExpenseOnlyMode ? "各月消費支出趨勢" : "各月收支對比")
                    .font(.subheadline.weight(.bold))
                Spacer()
                HStack(spacing: 10) {
                    if !store.isExpenseOnlyMode {
                        chartLegendDot(title: "收入", color: AppConstants.TransactionType.income.tintColor)
                    }
                    chartLegendDot(title: "支出", color: AppConstants.TransactionType.expense.tintColor)
                }
            }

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
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private func chartLegendDot(title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundColor(.secondary)
        }
    }

    private func netWorthTrajectoryCard(_ items: [MonthlyTrendItem]) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            Text("月末資產水位走向")
                .font(.subheadline.weight(.semibold))

            Chart(items) { item in
                LineMark(
                    x: .value("月份", item.label),
                    y: .value("存款水位", item.end_balance)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(store.palette.accent)
                .lineStyle(StrokeStyle(lineWidth: 2.5))

                PointMark(
                    x: .value("月份", item.label),
                    y: .value("存款水位", item.end_balance)
                )
                .foregroundStyle(store.palette.accent)
            }
            .frame(height: 180)
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private func monthlyBreakdownCard(_ items: [MonthlyTrendItem]) -> some View {
        let latestMonthId = items.last?.month
        return VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Text("月份結餘明細")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("點擊月份展開支出拆解")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            ForEach(items.reversed()) { item in
                let isExpanded = expandedMonths.contains(item.month) || (expandedMonths.isEmpty && item.month == latestMonthId)
                let ledgerExp = item.ledger_expense ?? item.expense
                let recExp = item.recurring_estimated_expense ?? 0
                let statExp = item.statutory_deduction_expense ?? 0
                let hasExtraExpense = recExp > 0 || statExp > 0

                VStack(alignment: .leading, spacing: DS.Spacing.sm) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if expandedMonths.isEmpty, let latest = latestMonthId {
                                expandedMonths.insert(latest)
                            }
                            if expandedMonths.contains(item.month) {
                                expandedMonths.remove(item.month)
                            } else {
                                expandedMonths.insert(item.month)
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.secondary)
                                    .frame(width: 12)
                                Text(item.full_label)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundColor(.primary)
                                if hasExtraExpense {
                                    Text(statExp > 0 ? "含扣繳/預估" : "含固定預估")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                }
                                Spacer()
                                Text(Formatters.twd(item.net, showSign: true))
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .foregroundColor(item.net >= 0 ? Color(.systemGreen) : Color(.systemOrange))
                            }
                            HStack {
                                let incomeText: String = {
                                    if let est = item.estimated_salary_income, est > 0 {
                                        return "收 \(Formatters.compactTWD(item.income)) (含月薪 \(Formatters.compactTWD(est)))"
                                    }
                                    return "收 \(Formatters.compactTWD(item.income))"
                                }()
                                Text("\(incomeText) · 支 \(Formatters.compactTWD(item.expense))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundColor(.secondary)
                                Spacer()
                                if let top = item.top_categories.first {
                                    Text("\(top.category) \(Int(top.pct))%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if isExpanded {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("實際消費記錄支出（已扣退款）")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                Text(Formatters.twd(ledgerExp))
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundColor(.primary)
                            }

                            if recExp > 0 {
                                HStack {
                                    Text("未扣固定開銷預估")
                                        .font(.caption2)
                                        .foregroundColor(.orange)
                                    Spacer()
                                    Text(Formatters.twd(recExp))
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundColor(.orange)
                                }
                                if let recItems = item.recurring_estimated_items, !recItems.isEmpty {
                                    ForEach(recItems) { sub in
                                        HStack {
                                            Text("· \(sub.name)")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                            Spacer()
                                            Text(Formatters.twd(sub.amount))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundColor(.secondary)
                                        }
                                        .padding(.leading, 12)
                                    }
                                }
                            }

                            if statExp > 0 {
                                HStack {
                                    Text("薪資法定扣繳（勞健保／勞退／稅）")
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    Text(Formatters.twd(statExp))
                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                        .foregroundColor(.secondary)
                                }
                                if let statItems = item.statutory_deduction_items, !statItems.isEmpty {
                                    ForEach(statItems) { sub in
                                        HStack {
                                            Text("· \(sub.name)")
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                            Spacer()
                                            Text(Formatters.twd(sub.amount))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundColor(.secondary)
                                        }
                                        .padding(.leading, 12)
                                    }
                                }
                            }
                        }
                        .padding(.leading, 18)
                        .padding(.vertical, 4)
                    }

                    if item.month != items.first?.month {
                        Divider()
                    }
                }
            }
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    // MARK: - AI Advisor Chat View

    private var advisorChatContent: some View {
        VStack(spacing: 0) {
            // Compact Advisor Header Bar
            HStack(spacing: 12) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageComputer",
                    modernSystemImage: "brain.head.profile",
                    size: 40,
                    cornerRadius: 11,
                    showBorder: true
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.palette.advisorHeaderTitle(courageActive: store.courageAdvisorMode))
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                        Text("精簡重點模式 · 已同步即時收支快照")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                Spacer()
                if store.advisorMessages.count > 1 {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation {
                            store.resetAdvisorConversation()
                        }
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.secondary)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("重置對話")
                }
                if store.palette.isCourageTheme {
                    Toggle("", isOn: $store.courageAdvisorMode)
                        .labelsHidden()
                        .scaleEffect(0.85)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(store.palette.cardBackground)
            .overlay(
                Rectangle()
                    .fill(store.palette.cardBorder)
                    .frame(height: 0.5),
                alignment: .bottom
            )

            // Messages List
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 12) {
                        ForEach(store.advisorMessages) { msg in
                            advisorMessageBubble(msg)
                                .id(msg.id)
                        }

                        if isAskingAdvisor {
                            HStack(spacing: 10) {
                                ProgressView()
                                    .tint(store.palette.accent)
                                    .scaleEffect(0.85)
                                Text(store.palette.advisorLoadingText(courageActive: store.courageAdvisorMode))
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.secondary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(store.palette.cardBackground)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(store.palette.cardBorder, lineWidth: 1)
                                    )
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.trailing, 48)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
                }
                .onChange(of: store.advisorMessages.count) { _ in
                    if let lastId = store.advisorMessages.last?.id {
                        withAnimation(.easeOut(duration: 0.22)) {
                            proxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }

            // Quick-Ask Chips + Modern Pill Composer
            VStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickQuestions, id: \.label) { q in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                sendQuestion(q.prompt)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "sparkles")
                                        .font(.system(size: 10, weight: .bold))
                                    Text(q.label)
                                        .font(.caption.weight(.semibold))
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(store.palette.accent.opacity(0.14))
                                .foregroundColor(store.palette.accent)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(store.palette.accent.opacity(0.35), lineWidth: 0.8)
                                )
                            }
                            .disabled(isAskingAdvisor)
                        }
                    }
                    .padding(.horizontal, 14)
                }

                let canSend = !isAskingAdvisor && !questionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                HStack(alignment: .center, spacing: 8) {
                    TextField("問理財、預算或消費診斷...", text: $questionInput)
                        .focused($isAdvisorInputFocused)
                        .submitLabel(.send)
                        .onSubmit {
                            sendQuestion(questionInput)
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                                .fill(store.palette.elevatedSurface)
                        )

                    Button {
                        isAdvisorInputFocused = false
                        UIApplication.hideKeyboard()
                        sendQuestion(questionInput)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                            .background(canSend ? store.palette.accent : store.palette.elevatedSurface)
                            .foregroundColor(canSend ? .white : .secondary)
                            .clipShape(Circle())
                    }
                    .buttonStyle(TactileButtonStyle())
                    .disabled(!canSend)
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 8)
            .padding(.bottom, 10)
            .background(store.palette.cardBackground)
            .overlay(
                Rectangle()
                    .fill(store.palette.hairline.opacity(0.5))
                    .frame(height: 0.5),
                alignment: .top
            )
        }
        .dismissKeyboardOnTapOutside()
    }

    private func advisorMessageBubble(_ msg: AdvisorHistoryMessage) -> some View {
        let isUser = msg.role == "user"
        return HStack(alignment: .bottom, spacing: 8) {
            if isUser { Spacer(minLength: 42) }

            VStack(alignment: isUser ? .trailing : .leading, spacing: 6) {
                renderMarkdownText(msg.content)
                    .font(.subheadline)
                    .lineSpacing(4)
                    .foregroundColor(isUser ? .white : .primary)
                    .textSelection(.enabled)

                if !isUser && msg.content.count > 20 {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            UIPasteboard.general.string = msg.content
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            store.showBanner("已複製 AI 分析重點")
                        } label: {
                            Label("複製", systemImage: "doc.on.doc")
                                .font(.caption2.weight(.medium))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(TactileButtonStyle())
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .fill(isUser ? store.palette.accent : store.palette.cardBackground)
            )

            if !isUser { Spacer(minLength: 28) }
        }
    }

    private func renderMarkdownText(_ raw: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: raw,
            options: AttributedString.MarkdownParsingOptions(
                interpretedSyntax: .inlineOnlyPreservingWhitespace
            )
        ) {
            return Text(attributed)
        }
        return Text(raw)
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
