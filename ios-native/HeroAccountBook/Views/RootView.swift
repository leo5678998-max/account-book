import SwiftUI
import UIKit

enum MainTab: Int, Hashable {
    case dashboard = 0
    case transactions = 1
    case assets = 2
    case trends = 3
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    private enum TransactionSheetMode: Identifiable {
        case add
        case edit(Transaction)
        case repeatFrom(Transaction)

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let tx): return "edit-\(tx.id)"
            case .repeatFrom(let tx): return "repeat-\(tx.id)"
            }
        }

        var editingTransaction: Transaction? {
            switch self {
            case .edit(let tx): return tx
            case .add, .repeatFrom: return nil
            }
        }

        var prefillTransaction: Transaction? {
            switch self {
            case .repeatFrom(let tx): return tx
            case .add, .edit: return nil
            }
        }
    }

    @State private var selectedTab: MainTab = .dashboard
    @State private var transactionSheetMode: TransactionSheetMode?
    @State private var showAIScannerSheet = false
    @State private var showSettingsSheet = false
    @State private var showStockScreenshotImport = false

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                TabView(selection: $selectedTab) {
                    DashboardView(
                        onAddTransaction: {
                            transactionSheetMode = .add
                        },
                        onOpenAIScanner: {
                            showAIScannerSheet = true
                        },
                        onOpenSettings: {
                            showSettingsSheet = true
                        },
                        onEditTransaction: { tx in
                            transactionSheetMode = .edit(tx)
                        },
                        onSwitchTab: { tab in
                            withAnimation(.easeInOut(duration: 0.22)) {
                                selectedTab = tab
                            }
                        }
                    )
                    .tag(MainTab.dashboard)

                    TransactionsView(
                        onAddTransaction: {
                            transactionSheetMode = .add
                        },
                        onEditTransaction: { tx in
                            transactionSheetMode = .edit(tx)
                        },
                        onRepeatTransaction: { tx in
                            transactionSheetMode = .repeatFrom(tx)
                        },
                        onOpenSettings: {
                            showSettingsSheet = true
                        }
                    )
                    .tag(MainTab.transactions)

                    AssetsAndBillsView(
                        onOpenAIScanner: {
                            showAIScannerSheet = true
                        },
                        onOpenSettings: {
                            showSettingsSheet = true
                        }
                    )
                    .tag(MainTab.assets)

                    TrendsAndAdvisorView(
                        onOpenSettings: {
                            showSettingsSheet = true
                        }
                    )
                    .tag(MainTab.trends)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onChange(of: selectedTab) { _ in
                    DispatchQueue.main.async {
                        UIApplication.hideKeyboard()
                    }
                }

                customBottomTabBar
            }

            // Toast Notification Banner
            if let msg = store.bannerMessage {
                HStack(spacing: 10) {
                    Image(systemName: store.bannerIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundColor(store.bannerIsError ? .yellow : store.palette.secondaryAccent)
                    Text(msg)
                        .font(.subheadline.weight(.medium))
                        .foregroundColor(.white)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.black.opacity(0.88))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(store.bannerIsError ? Color.orange.opacity(0.6) : store.palette.accent.opacity(0.5), lineWidth: 1)
                        )
                )
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: store.bannerMessage)
            }
        }
        .sheet(item: $transactionSheetMode) { mode in
            TransactionFormSheet(
                editingTransaction: mode.editingTransaction,
                prefillTransaction: mode.prefillTransaction
            )
            .id(mode.id)
            .environmentObject(store)
        }
        .sheet(isPresented: $showAIScannerSheet) {
            AIScannerSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showStockScreenshotImport) {
            StockScreenshotImportSheet()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $store.shouldPresentOnboarding) {
            OnboardingWizardView()
                .environmentObject(store)
        }
        .fullScreenCover(isPresented: $store.requiresAuthentication) {
            AuthGateView()
                .environmentObject(store)
        }
        .onChange(of: store.appMode) { newMode in
            if newMode == .expenseOnly && selectedTab == .assets {
                selectedTab = .dashboard
            }
        }
    }

    private var customBottomTabBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(store.palette.cardBorder)
                .frame(height: 0.5)

            HStack(spacing: 0) {
                tabBarItem(.dashboard, title: "總覽", systemImage: "square.grid.2x2.fill")
                tabBarItem(.transactions, title: "消費記錄", systemImage: "list.bullet.rectangle.portrait.fill")

                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    transactionSheetMode = .add
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 48, height: 48)
                        .background(
                            LinearGradient(
                                colors: [store.palette.accent, store.palette.accent.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(Circle())
                        .shadow(color: store.palette.accent.opacity(0.45), radius: 8, x: 0, y: 4)
                }
                .frame(width: 64)
                .accessibilityLabel("記一筆")
                .contextMenu {
                    Button {
                        transactionSheetMode = .add
                    } label: {
                        Label("快速記一筆", systemImage: "square.and.pencil")
                    }
                    Button {
                        showAIScannerSheet = true
                    } label: {
                        Label("AI 掃描收據／帳單", systemImage: "doc.viewfinder")
                    }
                    if store.settingsStatus.has_invoice_mcp_token {
                        Button {
                            Task { _ = await store.syncInvoicesFromMcp(days: 7) }
                        } label: {
                            Label("同步發票載具明細", systemImage: "barcode.viewfinder")
                        }
                    }
                    if !store.isExpenseOnlyMode {
                        Button {
                            showStockScreenshotImport = true
                        } label: {
                            Label("截圖匯入股票持股", systemImage: "photo.on.rectangle.angled")
                        }
                    }
                }

                tabBarItem(
                    .assets,
                    title: store.isExpenseOnlyMode ? "帳單比對" : "資產帳單",
                    systemImage: store.isExpenseOnlyMode ? "doc.text.magnifyingglass" : "wallet.pass.fill"
                )
                tabBarItem(.trends, title: "趨勢顧問", systemImage: "chart.xyaxis.line")
            }
            .padding(.horizontal, 6)
            .padding(.top, 6)
            .padding(.bottom, 6)
        }
        .background(store.palette.cardBackground.ignoresSafeArea(edges: .bottom))
    }

    private func tabBarItem(_ tab: MainTab, title: String, systemImage: String) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            UIApplication.hideKeyboard()
            DispatchQueue.main.async {
                withAnimation(.easeInOut(duration: 0.22)) {
                    selectedTab = tab
                }
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 18, weight: isSelected ? .bold : .medium))
                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
            }
            .foregroundColor(isSelected ? store.palette.accent : .secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
