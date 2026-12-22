import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var store: AppStore
    let onAddTransaction: () -> Void
    let onOpenAIScanner: () -> Void
    let onOpenSettings: () -> Void
    let onEditTransaction: (Transaction) -> Void
    let onSwitchTab: (MainTab) -> Void

    private func toggleAssetsVisibility() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        withAnimation(.easeInOut(duration: 0.2)) {
            store.isAssetsRevealed.toggle()
        }
    }

    private func maskedBalance(currency: String = "TWD") -> String {
        currency.uppercased() == "TWD" ? "NT$ •••••" : "\(currency.uppercased()) •••••"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if store.currentUser?.isGuestAccount == true {
                        guestUpgradeBannerCard
                    }
                    if store.isExpenseOnlyMode {
                        expenseOnlyHeroCard
                        quickActionsRow
                        if !store.pendingOfflineTransactions.isEmpty {
                            offlineQueueCard
                        }
                        expenseTopCategoriesCard
                        recentTransactionsCard
                    } else {
                        heroNetWorthCard
                        quickActionsRow
                        currentMonthSummaryCard
                        if !store.pendingOfflineTransactions.isEmpty {
                            offlineQueueCard
                        }
                        accountsSnapshotCard
                        recentTransactionsCard
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(store.palette.appTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.isOnline ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(store.isSyncing ? "同步中" : (store.isOnline ? "雲端已連線" : "離線快取"))
                            .font(.caption2.weight(.semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.07))
                    .clipShape(Capsule())
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack(spacing: 12) {
                        Button {
                            Task { await store.refreshAll(silent: false) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape.fill")
                                .font(.system(size: 15, weight: .semibold))
                        }
                    }
                }
            }
            .refreshable {
                await store.refreshAll(silent: false)
            }
        }
    }

    // MARK: - Subviews

    private var guestUpgradeBannerCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.badge.shield.checkmark.fill")
                .font(.title3)
                .foregroundColor(store.palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("目前為 Guest 訪客體驗帳本")
                    .font(.caption.weight(.bold))
                Text("綁定 Gmail 即可永久保存紀錄並跨裝置同步")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 4)
            Button {
                Task { await store.signInWithGoogle(bindCurrentLedger: true) }
            } label: {
                Text("綁定 Gmail")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(store.isSigningInWithGoogle)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(store.palette.accent.opacity(0.45), lineWidth: 1)
                )
        )
    }

    private var expenseOnlyHeroCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageCash",
                    modernSystemImage: "chart.pie.fill",
                    size: 60,
                    cornerRadius: 16,
                    showBorder: true
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月累積總支出 (\(store.currentMonthKey))")
                        .font(.caption)
                        .foregroundColor(.white.opacity(0.75))
                    Text(Formatters.twd(store.currentMonthExpense))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(store.lastSyncedText)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }

            Divider().background(Color.white.opacity(0.15))

            HStack(spacing: 12) {
                metricPill(title: "今日消費", value: Formatters.twd(store.todayExpense), color: AppConstants.TransactionType.expense.tintColor)
                metricPill(title: "本月筆數", value: "\(store.currentMonthExpenseCount) 筆", color: store.palette.secondaryAccent)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            store.palette.cardBackground,
                            store.palette.accent.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var expenseTopCategoriesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("本月前三大開銷分類", systemImage: "chart.bar.fill")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onSwitchTab(.trends)
                } label: {
                    Text("詳細圖表 ›")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.accent)
                }
            }

            let topCats = store.currentMonthTopCategories
            if topCats.isEmpty {
                Text("本月尚無支出紀錄")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(topCats, id: \.category) { item in
                    VStack(spacing: 5) {
                        HStack {
                            Label(item.category, systemImage: AppConstants.categoryIcon(for: item.category))
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Text("\(Formatters.twd(item.amount)) (\(Int(item.pct))%)")
                                .font(.caption.weight(.bold))
                        }
                        ProgressView(value: min(max(item.pct / 100.0, 0), 1))
                            .tint(store.palette.accent)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var heroNetWorthCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 14) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageCash",
                    modernSystemImage: "building.columns.fill",
                    size: 60,
                    cornerRadius: 16,
                    showBorder: true
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(store.currentUser.map { "\($0.effectiveName) 的總淨資產" } ?? "個人總淨資產")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                        Button {
                            toggleAssetsVisibility()
                        } label: {
                            Image(systemName: store.isAssetsRevealed ? "eye.fill" : "eye.slash.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.8))
                                .padding(4)
                                .background(Color.white.opacity(0.08))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    Text(store.isAssetsRevealed ? Formatters.twd(store.netWorth) : "NT$ ••••••")
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(store.isAssetsRevealed ? "\(store.lastSyncedText) · 點眼睛或長按隱藏" : "點眼睛或長按卡片顯示資產")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
            }

            Divider().background(Color.white.opacity(0.15))

            HStack(spacing: 12) {
                metricPill(
                    title: "活存與現金",
                    value: store.isAssetsRevealed ? Formatters.compactTWD(store.liquidCashBalance) : "•••••",
                    color: store.palette.secondaryAccent
                )
                metricPill(
                    title: "台美股市值",
                    value: store.isAssetsRevealed ? Formatters.twd(store.stockPortfolio.total_market_value_twd) : "•••••",
                    color: .cyan,
                    subtitle: store.stockPortfolio.holdings.isEmpty
                        ? nil
                        : (store.isAssetsRevealed
                            ? "損益 \(Formatters.twd(store.stockPortfolio.total_unrealized_pnl_twd, showSign: true))"
                            : "損益 ••••"),
                    subtitleColor: !store.isAssetsRevealed
                        ? .secondary
                        : (store.stockPortfolio.total_unrealized_pnl_twd >= 0
                            ? Color(red: 0.96, green: 0.40, blue: 0.52)
                            : Color(red: 0.20, green: 0.83, blue: 0.60))
                )
                metricPill(title: "待核對帳單", value: "\(store.pendingBillsCount) 張", color: store.pendingBillsCount > 0 ? Color.orange : .green)
            }
        }
        .padding(18)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.35) {
            toggleAssetsVisibility()
        }
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            store.palette.cardBackground,
                            store.palette.accent.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private func metricPill(
        title: String,
        value: String,
        color: Color,
        subtitle: String? = nil,
        subtitleColor: Color = .secondary
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.white.opacity(0.65))
            Text(value)
                .font(.subheadline.weight(.bold))
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(subtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.black.opacity(0.22))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var quickActionsRow: some View {
        HStack(spacing: 10) {
            quickActionButton(
                title: "手動記帳",
                subtitle: "極速收支轉帳",
                icon: "plus.circle.fill",
                tint: store.palette.accent,
                action: onAddTransaction
            )
            quickActionButton(
                title: "AI 掃單據",
                subtitle: "發票/帳單辨識",
                icon: "doc.viewfinder.fill",
                tint: .purple,
                action: onOpenAIScanner
            )
            quickActionButton(
                title: "抓電子帳單",
                subtitle: "IMAP 信箱核對",
                icon: "envelope.badge.fill",
                tint: .teal
            ) {
                Task { await store.syncGmailBills() }
            }
        }
    }

    private func quickActionButton(title: String, subtitle: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(tint)
                Text(title)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(store.palette.cardBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(store.palette.cardBorder, lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var currentMonthSummaryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("本月收支概況 (\(store.currentMonthKey))", systemImage: "calendar")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                Spacer()
                Button {
                    onSwitchTab(.trends)
                } label: {
                    Text("趨勢圖表 ›")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.accent)
                }
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("本月支出")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthExpense))
                        .font(.headline.weight(.bold))
                        .foregroundColor(AppConstants.TransactionType.expense.tintColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月收入")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthIncome))
                        .font(.headline.weight(.bold))
                        .foregroundColor(AppConstants.TransactionType.income.tintColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月結餘")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthNet, showSign: true))
                        .font(.headline.weight(.bold))
                        .foregroundColor(store.currentMonthNet >= 0 ? store.palette.secondaryAccent : .orange)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var offlineQueueCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "icloud.and.arrow.up.fill")
                .foregroundColor(.orange)
            Text("本機尚有 \(store.pendingOfflineTransactions.count) 筆離線記帳待同步")
                .font(.caption.weight(.medium))
            Spacer()
            Button("立即上傳") {
                Task { await store.refreshAll(silent: false) }
            }
            .font(.caption.weight(.bold))
            .foregroundColor(store.palette.accent)
        }
        .padding(12)
        .background(Color.orange.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var accountsSnapshotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("主要資金帳戶", systemImage: "building.columns.fill")
                    .font(.subheadline.weight(.semibold))
                Button {
                    toggleAssetsVisibility()
                } label: {
                    Image(systemName: store.isAssetsRevealed ? "eye.fill" : "eye.slash.fill")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    onSwitchTab(.assets)
                } label: {
                    Text("全部 (\(store.accounts.count)) ›")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.accent)
                }
            }

            if store.accounts.isEmpty {
                Text("尚無帳戶資料，點選右上角同步或前往「資產帳單」新增")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 8)
            } else {
                ForEach(store.accounts.prefix(4)) { acc in
                    HStack(spacing: 12) {
                        Image(systemName: acc.typeEnum.iconName)
                            .foregroundColor(store.palette.accent)
                            .frame(width: 32, height: 32)
                            .background(store.palette.accent.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.name)
                                .font(.subheadline.weight(.medium))
                            Text(acc.typeEnum.title)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(store.isAssetsRevealed ? Formatters.currency(acc.balance, code: acc.currency) : maskedBalance(currency: acc.currency))
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(store.isAssetsRevealed ? (acc.balance >= 0 ? .white : .red) : .secondary)
                    }
                    .padding(.vertical, 4)
                }
                if !store.isAssetsRevealed {
                    Text("點眼睛或長按可顯示／隱藏帳戶餘額")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(16)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.35) {
            toggleAssetsVisibility()
        }
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }

    private var recentTransactionsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("最新收支紀錄", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onSwitchTab(.transactions)
                } label: {
                    Text("查看全部 (\(store.transactions.count)) ›")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.accent)
                }
            }

            if store.transactions.isEmpty {
                VStack(spacing: 10) {
                    ThemeArtworkBadge(
                        style: store.themeStyle,
                        courageImageName: "CourageEmptyTx",
                        modernSystemImage: "tray",
                        size: 84,
                        cornerRadius: 18
                    )
                    Text(store.palette.emptyTransactionsText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            } else {
                ForEach(store.transactions.prefix(6)) { tx in
                    Button {
                        onEditTransaction(tx)
                    } label: {
                        TransactionRowView(tx: tx, accountName: store.accountName(for: tx.account_id))
                    }
                    .buttonStyle(.plain)
                    if tx.id != store.transactions.prefix(6).last?.id {
                        Divider().background(Color.white.opacity(0.08))
                    }
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(store.palette.cardBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(store.palette.cardBorder, lineWidth: 1)
                )
        )
    }
}

struct TransactionRowView: View {
    let tx: Transaction
    let accountName: String

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(tx.typeEnum.tintColor.opacity(0.16))
                    .frame(width: 40, height: 40)
                Image(systemName: AppConstants.categoryIcon(for: tx.category))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(tx.typeEnum.tintColor)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(tx.merchantDisplayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if let subtitle = tx.itemsSummarySubtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text(tx.category)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Capsule())
                    if let invNum = tx.invoice_number, !invNum.isEmpty {
                        let itemCount = tx.parsedInvoiceItems.count
                        let isBackfill = tx.isBackfillTransaction
                        let labelPrefix = isBackfill ? "載具補記" : "發票明細"
                        Text(itemCount > 0 ? "\(labelPrefix) · \(itemCount)項" : labelPrefix)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((isBackfill ? Color.orange : Color.green).opacity(0.18))
                            .foregroundColor(isBackfill ? .orange : .green)
                            .clipShape(Capsule())
                    }
                    if accountName != "日常支出總帳" {
                        Text(accountName)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                Text(signedAmountText)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(tx.typeEnum.tintColor)
                Text(tx.displayDateTimeText)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var signedAmountText: String {
        switch tx.typeEnum {
        case .expense:
            return "-" + Formatters.twd(tx.amount)
        case .income, .refund:
            return "+" + Formatters.twd(tx.amount)
        case .transfer:
            return Formatters.twd(tx.amount)
        }
    }
}
