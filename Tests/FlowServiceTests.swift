import Foundation

// Every request, including any unexpected URL or redirect, terminates in this in-memory protocol.
private final class Stub: URLProtocol {
    enum Reply {
        case http(Int, Data, [String: String] = [:])
        case failed(URLError.Code)
        case redirect, pending
    }
    private static let lock = NSLock()
    private static var reply = Reply.pending
    private static var requests = [URLRequest]()
    static var sent: [URLRequest] { lock.withLock { requests } }

    static func prepare(_ value: Reply) {
        lock.withLock {
            reply = value
            requests.removeAll()
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var captured = request
        if let stream = captured.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            var data = Data()
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            captured.httpBody = data
        }
        let reply = Stub.lock.withLock {
            Stub.requests.append(captured)
            return Stub.reply
        }
        let url = request.url!
        switch reply {
        case .pending: break
        case .failed(let code):
            client!.urlProtocol(self, didFailWithError: URLError(code))
        case .redirect:
            precondition(Stub.sent.count == 1, "Redirect followed")
            let next = URL(string: "https://redirect.invalid/")!
            let response = HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil,
                                           headerFields: ["Location": next.absoluteString])!
            client!.urlProtocol(self, wasRedirectedTo: URLRequest(url: next), redirectResponse: response)
            // Supply the 307 body for the client that declines to follow the redirect.
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocolDidFinishLoading(self)
        case let .http(status, data, headers):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: data)
            client!.urlProtocolDidFinishLoading(self)
        }
    }
}

@main
struct FlowServiceTests {
    private static let key = "offline-mock-token"
    private static let prompt = "本地测试，申请后审批。"
    private static let valid = """
    {"title":"申请流程","nodes":[{"id":"a","label":"开始","type":"start"},{"id":"b","label":"审批？","type":"decision"}],
    "edges":[{"from":"a","to":"b","label":"提交"}]}
    """

    private static func response(_ content: String = valid, finish: String = "stop", refusal: Bool = false) -> Stub.Reply {
        var message = ["content": content]
        if refusal { message["refusal"] = prompt }
        let choice: [String: Any] = ["finish_reason": finish, "message": message]
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
        return .http(200, data)
    }

    private static func run(_ provider: FlowProvider = .openAI, key: String = key,
                            prompt: String = prompt, model: String = "") async throws -> String {
        let result = try await FlowService.chat(provider: provider, key: key, model: model,
                                                input: FlowInput(prompt: prompt), mockProtocol: Stub.self)
        return result.graph ?? ""
    }

    private static func rejects(_ reply: Stub.Reply, _ expected: String, provider: FlowProvider = .openAI,
                                key: String = key, prompt: String = prompt, model: String = "",
                                beforeSending: Bool = false) async {
        Stub.prepare(reply)
        do {
            _ = try await run(provider, key: key, prompt: prompt, model: model)
            fatalError("Expected failure: \(expected)")
        } catch {
            let message = error.localizedDescription
            precondition(message.contains(expected), "Unexpected error for \(expected): \(message)")
            precondition(!message.contains(Self.key) && !message.contains(Self.prompt), "Private data in error")
            precondition(Stub.sent.count == (beforeSending ? 0 : 1), "Unexpected request count")
        }
    }

    private static func checkRequest(_ provider: FlowProvider) async throws {
        Stub.prepare(response())
        let result = try await run(provider)
        let graph = try JSONSerialization.jsonObject(with: Data(result.utf8)) as! NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(valid.utf8)) as! NSDictionary
        precondition(graph == expected)
        precondition(Stub.sent.count == 1)
        let request = Stub.sent[0]
        precondition(request.httpMethod == "POST" && request.url?.scheme == "https")
        precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer \(key)")
        precondition(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        precondition(!String(decoding: request.httpBody!, as: UTF8.self).contains(key))
        let body = try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        let messages = body["messages"] as! [[String: String]]
        precondition(messages.count == 2 && messages[0]["role"] == "system" && messages[0]["content"]!.contains("JSON"))
        let current = try JSONSerialization.jsonObject(with: Data(messages[1]["content"]!.utf8)) as! [String: Any]
        precondition(messages[1]["role"] == "user" && current["message"] as? String == prompt)
        precondition(current["graph"] is NSNull && current["direction"] as? String == "TB")
        precondition(body["response_format"] as? [String: String] == ["type": "json_object"])
        precondition(body["temperature"] == nil && body["model"] as? String == provider.defaultModel)
        switch provider {
        case .openAI:
            precondition(request.url?.absoluteString == "https://api.openai.com/v1/chat/completions")
            precondition(provider.defaultModel == "gpt-5.4-mini" && body["reasoning_effort"] as? String == "none")
            precondition(body["store"] as? Bool == false && body["max_completion_tokens"] as? Int == 4096)
            precondition(body["max_tokens"] == nil && body["thinking"] == nil)
        case .deepSeek:
            precondition(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
            precondition(provider.defaultModel == "deepseek-flash" && body["max_tokens"] as? Int == 4096)
            precondition(body["thinking"] as? [String: String] == ["type": "disabled"])
            precondition(body["max_completion_tokens"] == nil && body["reasoning_effort"] == nil)
        }
    }

    private static func checkGraph() async throws {
        let one = #"{"title":"示例","nodes":[{"id":"n","type":"process","label":"提交"}],"edges":[]}"#
        Stub.prepare(response(one))
        _ = try await run(model: "custom-model")
        let body = try JSONSerialization.jsonObject(with: Stub.sent[0].httpBody!) as! [String: Any]
        precondition(body["model"] as? String == "custom-model" && body["reasoning_effort"] == nil)
        let long = String(repeating: "字", count: 65)
        for (old, new) in [
            (#""id":"b""#, #""id":"a""#), (#""to":"b""#, #""to":"other""#),
            (#""from":"a""#, #""from":"missing""#), ("decision", "image"),
            (#""title":"申请流程""#, #""X":1,"title":"申请流程""#),
            (#""type":"start""#, #""type":"start","link":"invalid""#),
            (#""label":"提交""#, #""label":"提交","style":"dotted""#),
            (#""label":"提交""#, #""label":5"#), (#","label":"提交""#, ""),
            (#""a""#, #""__proto__""#), (#""a""#, #""bad id""#),
            ("开始", ""), ("开始", #"line\nbreak"#), ("申请流程", "  "),
            ("申请流程", long), ("开始", long), ("提交", String(long.prefix(21)))
        ] {
            await rejects(response(valid.replacingOccurrences(of: old, with: new)), "格式")
        }
        for invalid in ["", "  ", "not JSON", "[1,2]", "~~~json\n\(valid)\n~~~",
                        #"{"title":"空","nodes":[],"edges":[]}"#] {
            await rejects(response(invalid), "格式", provider: .deepSeek)
        }
        func sized(nodes: Int, edges: Int) throws -> Stub.Reply {
            let graph: [String: Any] = [
                "title": "边界",
                "nodes": (1...nodes).map { ["id": "n\($0)", "label": "完成", "type": "end"] },
                "edges": Array(repeating: ["from": "n1", "to": "n2", "label": ""], count: edges)
            ]
            return response(String(decoding: try JSONSerialization.data(withJSONObject: graph), as: UTF8.self))
        }
        Stub.prepare(try sized(nodes: 30, edges: 50))
        _ = try await run()
        await rejects(try sized(nodes: 31, edges: 50), "格式")
        await rejects(try sized(nodes: 30, edges: 51), "格式")
    }

    private static func checkConversation(_ provider: FlowProvider) async throws {
        let pairs = (1...8).map { FlowTurn(prompt:"请求 \($0)", reply:"回复 \($0)") }
        let edit = FlowInput(prompt:"把选中这步改成绿色", history:pairs, graph:valid, selection:["b","other"], direction:"LR")
        let colored = valid.replacingOccurrences(of: #""type":"decision""#, with: #""type":"decision","color":"green""#)
        Stub.prepare(response("{\"reply\":\"已改为绿色。\",\"direction\":\"TB\",\"graph\":\(colored)}"))
        let result = try await FlowService.chat(provider:provider,key:key,model:"",input:edit,mockProtocol:Stub.self)
        precondition(result.reply == "已改为绿色。" && result.direction == "TB")
        precondition(result.graph!.contains("green") && !result.graph!.contains("已改为绿色"))
        let request = try JSONSerialization.jsonObject(with: Stub.sent[0].httpBody!) as! [String: Any]
        let sent = request["messages"] as! [[String: String]]
        precondition(sent.count == 12 && sent[1]["content"] == "请求 4" && sent[10]["content"] == "回复 8")
        let last = try JSONSerialization.jsonObject(with: Data(sent.last!["content"]!.utf8)) as! [String: Any]
        precondition(last["selected"] as? [String] == ["b"] && last["direction"] as? String == "LR")
        precondition(last["message"] as? String == edit.prompt && (last["graph"] as? NSDictionary)?["title"] as? String == "申请流程")
        Stub.prepare(response(#"{"reply":"哪一个分支？","graph":null,"direction":null}"#))
        let question = try await FlowService.chat(provider:provider,key:key,model:"",input:edit,mockProtocol:Stub.self)
        precondition(question.graph == nil && question.reply.contains("分支"))
        for malformed in [#"{"reply":"","graph":null}"#, #"{"reply":"试试","direction":"html","graph":null}"#,
                          #"{"reply":"试试","graph":{"title":"test"}}"#, #"{"reply":"a","graph":null,"js":true}"#,
                          colored.replacingOccurrences(of: "green", with: "arbitrary")] {
            await rejects(response(malformed), "格式", provider:provider)
        }
        for bad in [FlowInput(prompt:prompt, graph:valid.replacingOccurrences(of:"申请流程",with:key)),
                    FlowInput(prompt:prompt, history:[FlowTurn(prompt:key,reply:"秘密")]),
                    FlowInput(prompt:prompt, graph:"{}"),
                    FlowInput(prompt:prompt, graph:valid.replacingOccurrences(of:"申请流程",with:"sk-" + String(repeating:"z",count:24)))] {
            Stub.prepare(response())
            do {
                _ = try await FlowService.chat(provider:provider,key:key,model:"",input:bad,mockProtocol:Stub.self)
                fatalError("Unexpectedly accepted invalid context")
            } catch { precondition(Stub.sent.isEmpty && !error.localizedDescription.contains(key)) }
        }
    }

    static func main() async throws {
        for provider in FlowProvider.allCases {
            try await checkRequest(provider)
            try await checkConversation(provider)
            await rejects(.http(401, Data((key + prompt).utf8)), "密钥", provider: provider)
            await rejects(.http(429, Data()), "额度", provider: provider)
        }
        await rejects(response(), "密钥", key: "key\ninvalid", beforeSending: true)
        await rejects(response(), "描述", prompt: "  ", beforeSending: true)
        await rejects(response(), "过长", prompt: String(repeating: "文", count: 8001), beforeSending: true)
        await rejects(response(), "模型名称", model: "https://invalid.invalid", beforeSending: true)
        await rejects(.http(402, Data()), "余额", provider: .deepSeek)
        await rejects(.http(403, Data()), "权限")
        await rejects(.http(400, Data()), "模型名称")
        await rejects(.http(500, Data()), "暂时不可用")
        await rejects(.failed(.timedOut), "超时")
        await rejects(.failed(.notConnectedToInternet), "未联网")
        await rejects(.http(200, Data("{}".utf8), ["Content-Length": "900000"]), "过大")
        await rejects(.http(200, Data(repeating: 32, count: 262145)), "过大")
        await rejects(.http(200, Data((key + prompt).utf8)), "格式")
        await rejects(response(finish: "length"), "过大")
        await rejects(response(finish: "content_filter"), "未能生成")
        await rejects(response(refusal: true), "未能生成")
        await rejects(.redirect, "重定向")
        try await checkGraph()

        Stub.prepare(.pending)
        let task = Task { try await run() }
        for _ in 0..<100 where Stub.sent.isEmpty { try await Task.sleep(nanoseconds: 10_000_000) }
        precondition(Stub.sent.count == 1)
        task.cancel()
        do {
            _ = try await task.value
            fatalError("Cancellation ignored")
        } catch is CancellationError {}
        print("FlowService offline tests passed (OpenAI and DeepSeek).")
    }
}
