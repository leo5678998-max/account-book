import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

struct AIScannerSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPhotoItem: PhotosPickerItem?
    @State private var showFileImporter = false
    @State private var pdfPassword = ""

    @State private var isParsing = false
    @State private var isSaving = false
    @State private var parsedResult: DocumentParseResponse?
    @State private var editableAmount: String = ""
    @State private var editableDescription: String = ""
    @State private var editableCategory: String = "飲食"
    @State private var selectedAccountId: Int = 0
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: DS.Spacing.xl) {
                    headerBanner

                    VStack(spacing: DS.Spacing.md) {
                        TextField("若為加密信用卡 PDF 帳單，可填解密密碼（選填）", text: $pdfPassword)
                            .textFieldStyle(.roundedBorder)
                            .font(.subheadline)

                        HStack(spacing: DS.Spacing.md) {
                            PhotosPicker(selection: $selectedPhotoItem, matching: .images) {
                                Label("選取照片", systemImage: "photo.on.rectangle.angled")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(store.palette.accent)
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            }

                            Button {
                                showFileImporter = true
                            } label: {
                                Label("選取 PDF 帳單", systemImage: "doc.richtext.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .background(store.palette.elevatedSurface)
                                    .foregroundColor(.primary)
                                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
                            }
                            .buttonStyle(TactileButtonStyle(haptic: true))
                        }
                    }
                    .padding(DS.Spacing.lg)
                    .background(store.palette.cardBackground)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))

                    if isParsing {
                        VStack(spacing: 12) {
                            ProgressView()
                                .scaleEffect(1.2)
                            Text("Gemini AI 正在雲端解析單據明細中...")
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

                    if let parsed = parsedResult {
                        parsedPreviewCard(parsed)
                    }
                }
                .padding(16)
            }
            .dismissKeyboardOnTapOutside()
            .background(store.palette.backgroundPrimary.ignoresSafeArea())
            .navigationTitle("AI 單據與帳單辨識")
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
            .onAppear {
                selectedAccountId = store.accounts.first?.id ?? 0
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem = newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        await runParse(data: data, fileName: "receipt.jpg", mimeType: "image/jpeg")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.pdf, .image],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        let ext = url.pathExtension.lowercased()
                        let mime = ext == "pdf" ? "application/pdf" : "image/jpeg"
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
                modernSystemImage: "doc.viewfinder.fill",
                size: 64,
                cornerRadius: 16
            )
            VStack(alignment: .leading, spacing: 4) {
                Text("Gemini 多模態智慧辨識")
                    .font(.headline)
                Text("支援紙本收據、電子發票截圖、各家銀行信用卡 PDF 電子帳單與薪資單自動入帳")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(DS.Spacing.lg)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
    }

    private func parsedPreviewCard(_ parsed: DocumentParseResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("AI 辨識成功：\(docTypeLabel(parsed.document_type))", systemImage: "sparkles")
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(store.palette.secondaryAccent)
                Spacer()
                if let currency = parsed.currency {
                    Text(currency)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                TextField("金額", text: $editableAmount)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)

                TextField("說明或機構名稱", text: $editableDescription)
                    .textFieldStyle(.roundedBorder)

                Picker("分類", selection: $editableCategory) {
                    ForEach(store.categories, id: \.self) { c in
                        Text(c).tag(c)
                    }
                }

                if parsed.document_type.uppercased() == AppConstants.DocumentType.creditCardBill {
                    let sStart = parsed.statement_start_date ?? "未指定"
                    let sEnd = parsed.statement_date ?? "未指定"
                    Text("帳單消費區間：\(sStart) ~ \(sEnd) · 截止日：\(parsed.due_date ?? "無")")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }

                if !store.accounts.isEmpty {
                    Picker("入帳/扣款帳戶", selection: $selectedAccountId) {
                        ForEach(store.accounts) { acc in
                            Text(acc.name).tag(acc.id)
                        }
                    }
                }
            }

            if let items = parsed.statement_items, !items.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "list.bullet.clipboard.fill")
                        .foregroundColor(store.palette.accent)
                    Text("已自動擷取 \(items.count) 筆帳單逐筆消費明細，儲存後即可進入智慧抓漏比對！")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(store.palette.accent)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(store.palette.accent.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let summary = parsed.confidence_summary, !summary.isEmpty {
                Text(summary)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            Button {
                saveParsedDocument(parsed)
            } label: {
                Text(isSaving ? "寫入雲端帳本中..." : "確認寫入雲端帳本")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(store.palette.accent)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Radius.md, style: .continuous))
            }
            .buttonStyle(TactileButtonStyle(haptic: true))
            .disabled(isSaving)
        }
        .padding(DS.Spacing.lg)
        .background(store.palette.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg, style: .continuous))
    }

    private func docTypeLabel(_ raw: String) -> String {
        switch raw.uppercased() {
        case AppConstants.DocumentType.creditCardBill: return "信用卡電子帳單"
        case AppConstants.DocumentType.salarySlip: return "薪資單"
        default: return "一般消費收據"
        }
    }

    private func runParse(data: Data, fileName: String, mimeType: String) async {
        isParsing = true
        errorText = nil
        parsedResult = nil
        do {
            let res = try await APIClient.shared.uploadDocument(
                fileData: data,
                fileName: fileName,
                mimeType: mimeType,
                password: pdfPassword
            )
            parsedResult = res
            editableAmount = String(format: "%.0f", res.total_amount)
            editableDescription = res.description ?? res.bank_or_company ?? fileName
            if let cat = res.category, store.categories.contains(cat) {
                editableCategory = cat
            }
        } catch {
            errorText = error.localizedDescription
        }
        isParsing = false
    }

    private func saveParsedDocument(_ parsed: DocumentParseResponse) {
        guard let amount = Double(editableAmount), amount > 0 else { return }
        isSaving = true
        Task {
            do {
                let item = BatchApplyItem(
                    document_type: parsed.document_type,
                    bank_or_company: parsed.bank_or_company ?? editableDescription,
                    statement_month: parsed.statement_month,
                    date: parsed.due_date ?? parsed.statement_date ?? Formatters.toAPIDateOnly(Date()),
                    statement_date: parsed.statement_date,
                    statement_start_date: parsed.statement_start_date,
                    category: editableCategory,
                    description: editableDescription,
                    total_amount: amount,
                    original_amount: parsed.original_amount ?? amount,
                    currency: parsed.currency ?? "TWD",
                    exchange_rate: parsed.exchange_rate ?? 1.0,
                    account_id: selectedAccountId > 0 ? selectedAccountId : store.accounts.first?.id,
                    minimum_amount: parsed.minimum_amount ?? 0,
                    notes: parsed.notes,
                    statement_items: parsed.statement_items
                )
                let _: BatchSaveResponse = try await APIClient.shared.requestWithBody(
                    "/api/ai/batch-save",
                    method: "POST",
                    body: BatchSaveRequest(items: [item])
                )
                await store.refreshAll(silent: true)
                store.showBanner("AI 單據已成功入帳！")
                isSaving = false
                dismiss()
            } catch {
                errorText = "入帳失敗：\(error.localizedDescription)"
                isSaving = false
            }
        }
    }
}
