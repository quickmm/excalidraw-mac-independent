import WebKit

final class Assets: NSObject, WKURLSchemeHandler {
    static let home = URL(string:"desk://local/index.html")!
    static let folder = Bundle.main.resourceURL!.appendingPathComponent("Web")
    static let mimes = ["js":"text/javascript","css":"text/css","html":"text/html","woff2":"font/woff2"]
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, url.host=="local", let mime=Self.mimes[url.pathExtension] else {
            task.didFailWithError(URLError(.badURL)); return
        }
        let file = Self.folder.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(Self.folder.path+"/"),
              let data = try? Data(contentsOf:file,options:.mappedIfSafe),
              let response = HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",
                headerFields:["Content-Type":mime,"Content-Length":String(data.count),
                              "Access-Control-Allow-Origin":"*","X-Content-Type-Options":"nosniff"]) else {
            task.didFailWithError(URLError(.fileDoesNotExist));return
        }
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
