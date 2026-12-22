import SwiftUI

struct DuplicateMergeSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var learnAlias: Bool = true
    @State private var processingPairId: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if store.suspectedDuplicates.isEmpty {
                        emptyStateView
                    } else {
                        Toggle(isOn: $learnAlias) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("合併後自動記住店家名稱對應")
                                    .font(.subheadline.weight(.semibold))
                                Text("下次遇到同店家發票法人與刷卡簡稱時將自動合併")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(14)
                        .background(store.palette.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        ForEach(store.suspectedDuplicates) { pair in
                            pairCard(pair)
                        }
                    }
                }
                .padding(16)
            }
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("疑似重複消費比對")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 44))
                .foregroundColor(.green)
            Text("目前沒有疑似重複消費")
                .font(.headline)
            Text("刷卡推播與發票載具紀錄皆已乾淨整合，帳戶餘額無重複扣款風險。")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(32)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func pairCard(_ pair: SuspectedDuplicatePairItem) -> some View {
        let isBusy = processingPairId == pair.id

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(pair.reason, systemImage: "exclamationmark.arrow.triangle.2.circlepath")
                    .font(.caption.weight(.bold))
                    .foregroundColor(.orange)
                Spacer()
            }

            txCompareRow(
                badge: "保留原交易",
                badgeColor: store.palette.accent,
                snapshot: pair.keep_tx
            )

            txCompareRow(
                badge: "合併並移除（回補餘額）",
                badgeColor: .orange,
                snapshot: pair.remove_tx
            )

            HStack(spacing: 10) {
                Button {
                    processingPairId = pair.id
                    Task {
                        await store.dismissSuspectedDuplicate(pair)
                        processingPairId = nil
                    }
                } label: {
                    Text("非同一筆（忽略）")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Color.white.opacity(0.08))
                        .foregroundColor(.secondary)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .disabled(isBusy)

                Button {
                    processingPairId = pair.id
                    Task {
                        _ = await store.mergeSuspectedDuplicate(pair, learnAlias: learnAlias)
                        processingPairId = nil
                    }
                } label: {
                    if isBusy {
                        ProgressView()
                            .controlSize(.small)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    } else {
                        Text("確認合併並回補餘額")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
                .background(store.palette.accent)
                .foregroundColor(.white)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .disabled(isBusy)
            }
        }
        .padding(14)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func txCompareRow(badge: String, badgeColor: Color, snapshot: SuspectedDuplicateTxSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badgeColor.opacity(0.18))
                    .foregroundColor(badgeColor)
                    .clipShape(Capsule())
                Text(snapshot.account_name)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(Formatters.twd(snapshot.amount))
                    .font(.caption.weight(.bold))
            }
            Text(snapshot.description)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
            HStack(spacing: 8) {
                Text(snapshot.date)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                if let inv = snapshot.invoice_number, !inv.isEmpty {
                    Text("發票 \(inv)")
                        .font(.caption2.monospaced())
                        .foregroundColor(.green)
                }
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
