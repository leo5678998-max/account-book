import Foundation

enum APIError: LocalizedError {
    case invalidURL
    case httpError(Int, String)
    case decodingFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "伺服器網址格式不正確"
        case .httpError(let code, let detail):
            return detail.isEmpty ? "伺服器回應錯誤 (HTTP \(code))" : detail
        case .decodingFailed(let msg):
            return "資料解析異常：\(msg)"
        }
    }
}

struct ServerErrorDetail: Decodable {
    let detail: String?
    let message: String?
}

final class APIClient {
    static let shared = APIClient()

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        return URLSession(configuration: config)
    }()

    var baseURLString: String {
        let saved = UserDefaults.standard.string(forKey: AppConstants.StorageKeys.serverURL) ?? ""
        let trimmed = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return AppConstants.defaultServerURL
        }
        return trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
    }

    var accessToken: String? {
        let token = UserDefaults.standard.string(forKey: AppConstants.StorageKeys.accessToken) ?? ""
        return token.isEmpty ? nil : token
    }

    private func buildRequest(path: String, method: String = "GET", bodyData: Data? = nil, contentType: String = "application/json") throws -> URLRequest {
        guard let url = URL(string: "\(baseURLString)\(path)") else {
            throw APIError.invalidURL
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = accessToken {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let bodyData = bodyData {
            req.setValue(contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = bodyData
        }
        return req
    }

    func request<T: Decodable>(_ path: String, method: String = "GET") async throws -> T {
        let req = try buildRequest(path: path, method: method)
        return try await execute(req)
    }

    func requestWithBody<T: Decodable, B: Encodable>(_ path: String, method: String = "POST", body: B) async throws -> T {
        let bodyData = try JSONEncoder().encode(body)
        let req = try buildRequest(path: path, method: method, bodyData: bodyData)
        return try await execute(req)
    }

    func uploadDocument(fileData: Data, fileName: String, mimeType: String, password: String?) async throws -> DocumentParseResponse {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()

        if let pwd = password, !pwd.trimmingCharacters(in: .whitespaces).isEmpty {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"password\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(pwd)\r\n".data(using: .utf8)!)
        }

        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        let req = try buildRequest(
            path: "/api/ai/parse-document",
            method: "POST",
            bodyData: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        return try await execute(req)
    }

    func uploadFile<T: Decodable>(path: String, fileData: Data, fileName: String, mimeType: String) async throws -> T {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: \(mimeType)\r\n\r\n".data(using: .utf8)!)
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)

        let req = try buildRequest(
            path: path,
            method: "POST",
            bodyData: body,
            contentType: "multipart/form-data; boundary=\(boundary)"
        )
        return try await execute(req)
    }

    func pingLatencyMs() async throws -> Int {
        let start = CFAbsoluteTimeGetCurrent()
        let req = try buildRequest(path: "/api/auth/config", method: "GET")
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw APIError.httpError((response as? HTTPURLResponse)?.statusCode ?? 500, "無法連線至雲端伺服器")
        }
        let elapsed = Int((CFAbsoluteTimeGetCurrent() - start) * 1000.0)
        return max(1, elapsed)
    }

    private func execute<T: Decodable>(_ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.httpError(500, "無效的網路回應")
        }
        guard (200...299).contains(http.statusCode) else {
            if let errObj = try? JSONDecoder().decode(ServerErrorDetail.self, from: data) {
                let msg = errObj.detail ?? errObj.message ?? ""
                throw APIError.httpError(http.statusCode, msg)
            }
            let rawText = String(data: data, encoding: .utf8) ?? ""
            throw APIError.httpError(http.statusCode, String(rawText.prefix(120)))
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw APIError.decodingFailed(error.localizedDescription)
        }
    }
}
