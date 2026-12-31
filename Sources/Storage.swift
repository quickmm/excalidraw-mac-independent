import Foundation
import CryptoKit

struct DeskError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Storage {
    static let fm = FileManager.default
    #if TESTING
    static let root = fm.temporaryDirectory.appendingPathComponent("ExcalidrawMacTest-" + UUID().uuidString)
    #else
    // Reuse the previous app support folder on upgrade so drafts remain accessible.
    static let root: URL = {
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let prior = base.appendingPathComponent("SketchDesk", isDirectory:true)
        let current = base.appendingPathComponent("Excalidraw Mac", isDirectory:true)
        if !fm.fileExists(atPath: current.path) && fm.fileExists(atPath: prior.path) {return prior}
        return current
    }()
    #endif
    static let drafts = root.appendingPathComponent("Drafts")
    static let library = root.appendingPathComponent("Library.json")
    static let shares = fm.temporaryDirectory.appendingPathComponent("ExcalidrawMac-Shares")
    static func prepare() throws {
        try fm.createDirectory(at: drafts, withIntermediateDirectories: true)
        if let folders = try? fm.contentsOfDirectory(at: shares, includingPropertiesForKeys:[.creationDateKey]) {
            for folder in folders where UUID(uuidString: folder.lastPathComponent) != nil {
                if let date = try? folder.resourceValues(forKeys: [.creationDateKey]).creationDate,
                   date.timeIntervalSinceNow < -86400 { try? fm.removeItem(at: folder) }
            }
        }
    }
    static func temporary(_ data: Data, name: String) throws -> URL {
        let folder = shares.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes:[.posixPermissions:0o700])
        let url = folder.appendingPathComponent((name as NSString).lastPathComponent)
        try data.write(to: url, options:.atomic)
        return url
    }
    static func read(_ url: URL) throws -> String {
        guard url.isFileURL, url.pathExtension.lowercased() == "excalidraw" else {
            throw DeskError("请选择 .excalidraw 格式的画稿。")
        }
        let info = try url.resourceValues(forKeys:[.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) <= 100 * 1024 * 1024 else {
            throw DeskError("只支持大小不超过 100 MB 的本地画稿文件。")
        }
        let text = try String(contentsOf:url, encoding:.utf8)
        try validate(text)
        return text
    }
    static func validate(_ text: String) throws {
        guard text.utf8.count <= 100 * 1024 * 1024 else {
            throw DeskError("画稿超过 100 MB，请缩小图片或拆分画稿再保存。")
        }
        guard let doc = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String:Any],
              doc["type"] as? String == "excalidraw",
              let elements = doc["elements"] as? [[String: Any]],
              elements.allSatisfy({$0["type"] is String}) else {
            throw DeskError("无法识别此画稿。请检查文件格式或使用原始 .excalidraw 文件。")
        }
    }
}

// The Excalidraw v2 share envelope. Only the encrypted payload goes to the server.
// The randomly generated key travels in the fragment of the recipient's URL.
struct Snapshot {
    let body: Data
    private let fragmentKey: String
    init(compressed: Data) throws {
        let key = SymmetricKey(size:.bits128)
        let box = try AES.GCM.seal(compressed, using:key)
        let meta = Data(#"{"version":2,"compression":"pako@1","encryption":"AES-GCM"}"#.utf8)
        var result = Data([0,0,0,1])
        for chunk in [meta, Data(box.nonce), box.ciphertext + box.tag] {
            var count = UInt32(chunk.count).bigEndian
            withUnsafeBytes(of:&count) { result.append(contentsOf:$0) }
            result.append(chunk)
        }
        body = result
        fragmentKey = key.withUnsafeBytes { Data($0).base64EncodedString() }
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_")
            .replacingOccurrences(of:"=",with:"")
    }
    func link(response: Data) throws -> String {
        guard let json = try? JSONSerialization.jsonObject(with:response) as? [String:Any],
              let id = json["id"] as? String,
              id.range(of:"^[A-Za-z0-9_-]{1,128}$",options:.regularExpression) != nil else {
            throw DeskError("分享服务没有返回可用的链接。请改用「分享可编辑文件」。")
        }
        return "https://excalidraw.com/#json=\(id),\(fragmentKey)"
    }
    func upload(completion:@escaping (Result<String,Error>) -> Void) {
        let endpoint = URL(string:"https://json.excalidraw.com/api/v2/post/")!
        var request = URLRequest(url:endpoint,timeoutInterval:25)
        request.httpMethod="POST"
        request.setValue("application/octet-stream",forHTTPHeaderField:"Content-Type")
        let session = URLSession(configuration:.ephemeral,delegate:NoRedirects(),delegateQueue:nil)
        session.uploadTask(with:request,from:body) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            let result = Result<String,Error> {
                if let error = error { throw error }
                guard let code = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(code), let data = data else {
                    throw DeskError("分享服务暂不可用，或画稿过大。请改用文件分享。")
                }
                return try self.link(response:data)
            }
            DispatchQueue.main.async { completion(result) }
        }.resume()
    }
    final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session:URLSession, task:URLSessionTask, willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest, completionHandler:@escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
