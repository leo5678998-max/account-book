import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct StockScreenshotImportSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var isParsing = false
    @State private var isApplying = false
    @State private var errorText: String?
    @State private var brokerName: String?
    @State private var summaryText: String?
    @State private var parsedItems: [ParsedStockHoldingItem] = []
    @State private var replaceMissing = false

    private let supportedCurrencies = ["TWD", "USD", "JPY", "HKD", "EUR"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    headerBanner

                    VStack(spacing: 12) {
                        Text("選擇券商未實現損益截圖（支援台股/美股 App 截圖）")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        HStack(spacing: 12) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("從相簿選截圖", systemImage: "photo.on.rectangle.angled")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(store.palette.accentGradient)
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            Button {
                                showFileImporter = true
                            } label: {
                                Label("選取圖片檔", systemImage: "folder.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(Color.purple)
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                    .padding(16)
                    .background(store.palette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                    if isParsing {
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                            Text("Gemini AI 正在辨識證券未實現損益與股數成本...")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                        }
                        .padding(24)
                    }

                    if let err = errorText {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.orange)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if !parsedItems.isEmpty {
                        previewSection
                    }
                }
                .padding(16)
            }
            .dismissKeyboardOnTapOutside()
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("截圖匯入持股")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉") { dismiss() }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") {
                        UIApplication.hideKeyboard()
                    }
                    .fontWeight(.bold)
                }
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await runParse(data: data, fileName: "stock_pnl.jpg", mimeType: "image/jpeg")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        let ext = url.pathExtension.lowercased()
                        let mime = ext == "png" ? "image/png" : "image/jpeg"
                        Task {
                            await runParse(data: data, fileName: url.lastPathComponent, mimeType: mime)
                        }
                    }
                case .failure(let err):
                    errorText = "讀取檔案失敗：\(err.localizedDescription)"
                }
            }
        }
    }

    private var headerBanner: some View {
        HStack(spacing: 14) {
            ThemeArtworkBadge(
                style: store.themeStyle,
                courageImageName: "CourageScan",
                modernSystemImage: "chart.line.uptrend.xyaxis",
                size: 60,
                cornerRadius: 16
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("證券未實現損益自動辨識")
                    .font(.headline)
                Text("自動抓取股票代號、張數/股數與平均成本，比對既有持股並批次更新資產。")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var previewSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("辨識結果：\(parsedItems.count) 檔持股", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(store.palette.secondaryAccent)
                Spacer()
                if let broker = brokerName, !broker.isEmpty {
                    Text(broker)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                }
            }

            if let summary = summaryText, !summary.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            ForEach($parsedItems) { $item in
                holdingEditCard(item: $item)
            }

            VStack(alignment: .leading, spacing: 6) {
                Toggle("同步清理未出現在截圖的舊持股", isOn: $replaceMissing)
                    .font(.subheadline.weight(.semibold))
                Text("預設關閉，以免覆蓋其他券商帳戶持股；若此截圖包含您全部庫存且想一併清掉已賣出標的，請開啟。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(12)
            .background(Color.white.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Button {
                Task { await applyUpdates() }
            } label: {
                if isApplying {
                    HStack {
                        ProgressView()
                            .tint(.white)
                        Text("套用更新中...")
                            .font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                } else {
                    Text("確認套用更新（共 \(parsedItems.count) 檔）")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                }
            }
            .background(store.palette.accentGradient)
            .foregroundColor(.white)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .disabled(isApplying || parsedItems.isEmpty)
        }
        .padding(16)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func holdingEditCard(item: Binding<ParsedStockHoldingItem>) -> some View {
        let val = item.wrappedValue
        let isUpdate = val.action_hint.uppercased() == "UPDATE"

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(isUpdate ? "更新既有持股" : "新增持股")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background((isUpdate ? Color.blue : Color.green).opacity(0.2))
                    .foregroundColor(isUpdate ? .blue : .green)
                    .clipShape(Capsule())

                if isUpdate, let oldShares = val.existing_shares, let oldCost = val.existing_cost_price {
                    Text("原 \(String(format: "%.0f", oldShares)) 股 @ \(String(format: "%.2f", oldCost))")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Button(role: .destructive) {
                    parsedItems.removeAll { $0.id == val.id }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("代號")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    TextField("代號 (如 2330.TW)", text: item.symbol)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.characters)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("名稱")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    TextField("名稱", text: item.name)
                        .textFieldStyle(.roundedBorder)
                }
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("股數")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    TextField("股數", value: item.shares, format: .number)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("平均成本")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    TextField("均價", value: item.cost_price, format: .number)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("幣別")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Picker("幣別", selection: item.currency) {
                        ForEach(supportedCurrencies, id: \.self) { curr in
                            Text(curr).tag(curr)
                        }
                    }
                    .labelsHidden()
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func runParse(data: Data, fileName: String, mimeType: String) async {
        isParsing = true
        errorText = nil
        parsedItems = []
        brokerName = nil
        summaryText = nil
        defer { isParsing = false }

        do {
            let res = try await store.parseStockScreenshot(fileData: data, fileName: fileName, mimeType: mimeType)
            if !res.success {
                errorText = res.error ?? "截圖辨識失敗，請確認圖片是否包含持股明細與 Gemini Key 是否設定正確。"
                return
            }
            if res.items.isEmpty {
                errorText = "未在截圖中偵測到有效的持股明細，請換一張包含代號、股數與成本的未實現損益截圖。"
                return
            }
            brokerName = res.broker_name
            summaryText = res.summary
            parsedItems = res.items
        } catch {
            errorText = "截圖上傳或辨識失敗：\(error.localizedDescription)"
        }
    }

    private func applyUpdates() async {
        UIApplication.hideKeyboard()
        isApplying = true
        defer { isApplying = false }

        let payload = parsedItems.compactMap { item -> StockScreenshotApplyItem? in
            let sym = item.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !sym.isEmpty, item.shares > 0 else { return nil }
            return StockScreenshotApplyItem(
                symbol: sym,
                name: item.name.trimmingCharacters(in: .whitespacesAndNewlines),
                shares: item.shares,
                cost_price: max(0, item.cost_price),
                current_price: item.current_price > 0 ? item.current_price : nil,
                currency: item.currency
            )
        }

        guard !payload.isEmpty else {
            errorText = "請至少保留一檔有效的持股（代號不可空白且股數需大於 0）。"
            return
        }

        if await store.applyStockScreenshotUpdates(items: payload, replaceMissing: replaceMissing) != nil {
            dismiss()
        }
    }
}
