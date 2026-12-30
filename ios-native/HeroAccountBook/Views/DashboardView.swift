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
                VStack(spacing: DS.Spacing.xl) {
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
                .padding(.horizontal, DS.Spacing.lg)
                .padding(.top, DS.Spacing.sm)
                .padding(.bottom, DS.Spacing.xl)
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle(store.palette.appTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(store.isOnline ? Color(.systemGreen) : Color(.systemOrange))
                            .frame(width: 7, height: 7)
                        Text(store.isSyncing ? "同步中" : (store.isOnline ? "已連線" : "離線"))
                            .font(.caption.weight(.medium))
                            .foregroundColor(.secondary)
                    }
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
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private var expenseOnlyHeroCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            HStack(alignment: .center, spacing: DS.Spacing.md) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageCash",
                    modernSystemImage: "chart.pie.fill",
                    size: 48,
                    cornerRadius: DS.Radius.md
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月累積總支出 (\(store.currentMonthKey))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthExpense))
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundColor(.primary)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(store.lastSyncedText)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }

            Divider()

            HStack(spacing: 0) {
                metricColumn(
                    title: "今日消費",
                    value: Formatters.twd(store.todayExpense),
                    color: AppConstants.TransactionType.expense.tintColor
                )
                Divider().frame(height: 32)
                metricColumn(
                    title: "本月筆數",
                    value: "\(store.currentMonthExpenseCount) 筆",
                    color: .primary
                )
                .padding(.leading, DS.Spacing.md)
            }
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private var expenseTopCategoriesCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Text("本月前三大開銷分類")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onSwitchTab(.trends)
                } label: {
                    Text("詳細圖表")
                        .font(.caption.weight(.medium))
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
                    VStack(spacing: 6) {
                        HStack {
                            Label(item.category, systemImage: AppConstants.categoryIcon(for: item.category))
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(Formatters.twd(item.amount)) (\(Int(item.pct))%)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                        }
                        ProgressView(value: min(max(item.pct / 100.0, 0), 1))
                            .tint(store.palette.accent)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private var heroNetWorthCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.lg) {
            HStack(alignment: .center, spacing: DS.Spacing.md) {
                ThemeArtworkBadge(
                    style: store.themeStyle,
                    courageImageName: "CourageCash",
                    modernSystemImage: "building.columns.fill",
                    size: 48,
                    cornerRadius: DS.Radius.md
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(store.currentUser.map { "\($0.effectiveName) 的總淨資產" } ?? "個人總淨資產")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button {
                            toggleAssetsVisibility()
                        } label: {
                            Image(systemName: store.isAssetsRevealed ? "eye.fill" : "eye.slash.fill")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(TactileButtonStyle())
                    }
                    Text(store.isAssetsRevealed ? Formatters.twd(store.netWorth) : "NT$ ••••••")
                        .font(.system(size: 30, weight: .bold).monospacedDigit())
                        .foregroundColor(.primary)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text(store.isAssetsRevealed ? store.lastSyncedText : "點擊眼睛或長按顯示")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }

            Divider()

            HStack(spacing: 0) {
                metricColumn(
                    title: "活存與現金",
                    value: store.isAssetsRevealed ? Formatters.compactTWD(store.liquidCashBalance) : "•••••",
                    color: .primary
                )
                Divider().frame(height: 36)
                metricColumn(
                    title: "台美股市值",
                    value: store.isAssetsRevealed ? Formatters.twd(store.stockPortfolio.total_market_value_twd) : "•••••",
                    color: .primary,
                    subtitle: store.stockPortfolio.holdings.isEmpty
                        ? nil
                        : (store.isAssetsRevealed
                            ? Formatters.twd(store.stockPortfolio.total_unrealized_pnl_twd, showSign: true)
                            : "••••"),
                    subtitleColor: !store.isAssetsRevealed
                        ? .secondary
                        : (store.stockPortfolio.total_unrealized_pnl_twd >= 0
                            ? Color(.systemRed)
                            : Color(.systemGreen))
                )
                .padding(.leading, DS.Spacing.md)
                Divider().frame(height: 36)
                metricColumn(
                    title: "待核對帳單",
                    value: "\(store.pendingBillsCount) 張",
                    color: store.pendingBillsCount > 0 ? Color(.systemOrange) : .primary
                )
                .padding(.leading, DS.Spacing.md)
            }
        }
        .padding(DS.Spacing.lg)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.35) {
            toggleAssetsVisibility()
        }
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.xl, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private func metricColumn(
        title: String,
        value: String,
        color: Color,
        subtitle: String? = nil,
        subtitleColor: Color = .secondary
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundColor(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let subtitle {
                Text(subtitle)
                    .font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundColor(subtitleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var quickActionsRow: some View {
        HStack(spacing: DS.Spacing.sm) {
            quickActionButton(
                title: "手動記帳",
                subtitle: "收支轉帳",
                icon: "plus.circle.fill",
                action: onAddTransaction
            )
            quickActionButton(
                title: "AI 掃單據",
                subtitle: "收據／帳單",
                icon: "doc.viewfinder.fill",
                action: onOpenAIScanner
            )
            quickActionButton(
                title: "抓電子帳單",
                subtitle: "信箱核對",
                icon: "envelope.badge.fill"
            ) {
                Task { await store.syncGmailBills() }
            }
        }
    }

    private func quickActionButton(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(store.palette.accent)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(DS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                    .fill(store.palette.cardBackground)
            )
        }
        .buttonStyle(TactileButtonStyle(haptic: true))
    }

    private var currentMonthSummaryCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Text("本月收支概況 (\(store.currentMonthKey))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                Spacer()
                Button {
                    onSwitchTab(.trends)
                } label: {
                    Text("趨勢圖表")
                        .font(.caption.weight(.medium))
                        .foregroundColor(store.palette.accent)
                }
            }

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("本月支出")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthExpense))
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundColor(AppConstants.TransactionType.expense.tintColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Divider().frame(height: 32)

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月收入")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthIncome))
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundColor(AppConstants.TransactionType.income.tintColor)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, DS.Spacing.md)

                Divider().frame(height: 32)

                VStack(alignment: .leading, spacing: 4) {
                    Text("本月結餘")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(Formatters.twd(store.currentMonthNet, showSign: true))
                        .font(.headline.weight(.semibold).monospacedDigit())
                        .foregroundColor(store.currentMonthNet >= 0 ? .primary : Color(.systemOrange))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, DS.Spacing.md)
            }
        }
        .padding(DS.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private var offlineQueueCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "icloud.and.arrow.up")
                .foregroundColor(.orange)
            Text("本機尚有 \(store.pendingOfflineTransactions.count) 筆離線記帳待同步")
                .font(.caption.weight(.medium).monospacedDigit())
            Spacer()
            Button("立即上傳") {
                Task { await store.refreshAll(silent: false) }
            }
            .font(.caption.weight(.semibold))
            .foregroundColor(store.palette.accent)
        }
        .padding(DS.Spacing.md)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
    }

    private var accountsSnapshotCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Text("主要資金帳戶")
                    .font(.subheadline.weight(.semibold))
                Button {
                    toggleAssetsVisibility()
                } label: {
                    Image(systemName: store.isAssetsRevealed ? "eye.fill" : "eye.slash.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(TactileButtonStyle())
                Spacer()
                Button {
                    onSwitchTab(.assets)
                } label: {
                    Text("全部 (\(store.accounts.count))")
                        .font(.caption.weight(.medium))
                        .foregroundColor(store.palette.accent)
                }
            }

            if store.accounts.isEmpty {
                Text("尚無帳戶資料，點選右上角同步或前往「資產帳單」新增")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(store.accounts.prefix(4)) { acc in
                    HStack(spacing: DS.Spacing.md) {
                        Image(systemName: acc.typeEnum.iconName)
                            .foregroundColor(store.palette.accent)
                            .frame(width: 32, height: 32)
                            .background(store.palette.elevatedSurface)
                            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.name)
                                .font(.subheadline.weight(.medium))
                            Text(acc.typeEnum.title)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Text(store.isAssetsRevealed ? Formatters.currency(acc.balance, code: acc.currency) : maskedBalance(currency: acc.currency))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundColor(store.isAssetsRevealed ? (acc.balance >= 0 ? .primary : Color(.systemRed)) : .secondary)
                    }
                    .padding(.vertical, 4)
                    if acc.id != store.accounts.prefix(4).last?.id {
                        Divider()
                    }
                }
            }
        }
        .padding(DS.Spacing.lg)
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.35) {
            toggleAssetsVisibility()
        }
        .background(
            RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous)
                .fill(store.palette.cardBackground)
        )
    }

    private var recentTransactionsCard: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.md) {
            HStack {
                Text("最新消費記錄")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    onSwitchTab(.transactions)
                } label: {
                    Text("查看全部 (\(store.transactions.count))")
                        .font(.caption.weight(.medium))
                        .foregroundColor(store.palette.accent)
                }
            }

            if store.transactions.isEmpty {
                VStack(spacing: 10) {
                    ThemeArtworkBadge(
                        style: store.themeStyle,
                        courageImageName: "CourageEmptyTx",
                        modernSystemImage: "tray",
                        size: 64,
                        cornerRadius: DS.Radius.md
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
                        TransactionRowView(
                            tx: tx,
                            accountName: store.accountName(for: tx.account_id),
                            elevatedSurface: store.palette.elevatedSurface
                        )
                    }
                    .buttonStyle(.plain)
                    if tx.id != store.transactions.prefix(6).last?.id {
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
}

struct TransactionRowView: View {
    let tx: Transaction
    let accountName: String
    var elevatedSurface: Color = Color(.tertiarySystemGroupedBackground)

    var body: some View {
        HStack(spacing: DS.Spacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous)
                    .fill(elevatedSurface)
                    .frame(width: 36, height: 36)
                Image(systemName: AppConstants.categoryIcon(for: tx.category))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(tx.typeEnum.tintColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(tx.merchantDisplayTitle)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                if let subtitle = tx.itemsSummarySubtitle {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text(tx.category)
                    if accountName != "日常支出總帳" {
                        Text("·")
                        Text(accountName)
                    }
                    if let invNum = tx.invoice_number, !invNum.isEmpty {
                        Text("·")
                        let itemCount = tx.parsedInvoiceItems.count
                        let isBackfill = tx.isBackfillTransaction
                        Text(itemCount > 0 ? "\(isBackfill ? "載具補記" : "發票")(\(itemCount))" : (isBackfill ? "載具補記" : "發票"))
                            .foregroundColor(isBackfill ? Color(.systemOrange) : Color(.systemGreen))
                    }
                }
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 2) {
                Text(signedAmountText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundColor(tx.typeEnum == .expense ? .primary : tx.typeEnum.tintColor)
                Text(tx.displayDateTimeText)
                    .font(.caption2.monospacedDigit())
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
