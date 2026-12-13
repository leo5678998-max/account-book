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

        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let tx): return "edit-\(tx.id)"
            }
        }

        var editingTransaction: Transaction? {
            switch self {
            case .add: return nil
            case .edit(let tx): return tx
            }
        }
    }

    @State private var selectedTab: MainTab = .dashboard
    @State private var transactionSheetMode: TransactionSheetMode?
    @State private var showAIScannerSheet = false
    @State private var showSettingsSheet = false

    var body: some View {
        ZStack(alignment: .top) {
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
                        selectedTab = tab
                    }
                )
                .tabItem {
                    Label("總覽", systemImage: "square.grid.2x2.fill")
                }
                .tag(MainTab.dashboard)

                TransactionsView(
                    onAddTransaction: {
                        transactionSheetMode = .add
                    },
                    onEditTransaction: { tx in
                        transactionSheetMode = .edit(tx)
                    },
                    onOpenSettings: {
                        showSettingsSheet = true
                    }
                )
                .tabItem {
                    Label("明細", systemImage: "list.bullet.rectangle.portrait.fill")
                }
                .tag(MainTab.transactions)

                AssetsAndBillsView(
                    onOpenAIScanner: {
                        showAIScannerSheet = true
                    },
                    onOpenSettings: {
                        showSettingsSheet = true
                    }
                )
                .tabItem {
                    Label(
                        store.isExpenseOnlyMode ? "帳單比對" : "資產帳單",
                        systemImage: store.isExpenseOnlyMode ? "doc.text.magnifyingglass" : "wallet.pass.fill"
                    )
                }
                .tag(MainTab.assets)

                TrendsAndAdvisorView(
                    onOpenSettings: {
                        showSettingsSheet = true
                    }
                )
                .tabItem {
                    Label("趨勢顧問", systemImage: "chart.xyaxis.line")
                }
                .tag(MainTab.trends)
            }

            // Floating Quick Add Button positioned cleanly above TabBar on bottom-right
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        transactionSheetMode = .add
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 18, weight: .bold))
                            Text("記一筆")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)
                        .background(
                            LinearGradient(
                                colors: [store.palette.accent, store.palette.accent.opacity(0.8)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(Capsule())
                        .shadow(color: store.palette.accent.opacity(0.45), radius: 10, x: 0, y: 5)
                    }
                    .padding(.trailing, 18)
                    .padding(.bottom, 64)
                }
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
            TransactionFormSheet(editingTransaction: mode.editingTransaction)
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
}
