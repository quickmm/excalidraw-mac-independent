import Foundation

// Every request, including any unexpected URL or redirect, terminates in this in-memory protocol.
private final class Stub: URLProtocol {
    enum Reply {
        case http(Int, Data, [String: String] = [:])
        case failed(URLError.Code)
        case redirect, pending
    }
    private static let lock = NSLock()
    private static var replies = [Reply.pending]
    private static var requests = [URLRequest]()
    static var sent: [URLRequest] { lock.withLock { requests } }

    static func prepare(_ value: Reply, then: [Reply] = []) {
        lock.withLock {
            replies = [value] + then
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
            return Stub.replies.count>1 ? Stub.replies.removeFirst() : Stub.replies[0]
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
        let result = try await FlowService.chat(key:key, model:FlowModel(provider,model),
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
        let result = try await FlowService.chat(key:key,model:FlowModel(provider,""),input:edit,mockProtocol:Stub.self)
        precondition(result.reply == "已改为绿色。" && result.direction == "TB")
        precondition(result.graph!.contains("green") && !result.graph!.contains("已改为绿色"))
        let request = try JSONSerialization.jsonObject(with: Stub.sent[0].httpBody!) as! [String: Any]
        let sent = request["messages"] as! [[String: String]]
        precondition(sent.count == 12 && sent[1]["content"] == "请求 4" && sent[10]["content"] == "回复 8")
        let last = try JSONSerialization.jsonObject(with: Data(sent.last!["content"]!.utf8)) as! [String: Any]
        precondition(last["selected"] as? [String] == ["b"] && last["direction"] as? String == "LR")
        precondition(last["message"] as? String == edit.prompt && (last["graph"] as? NSDictionary)?["title"] as? String == "申请流程")
        Stub.prepare(response(#"{"reply":"哪一个分支？","graph":null,"direction":null}"#))
        let question = try await FlowService.chat(key:key,model:FlowModel(provider,""),input:edit,mockProtocol:Stub.self)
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
                _ = try await FlowService.chat(key:key,model:FlowModel(provider,""),input:bad,mockProtocol:Stub.self)
                fatalError("Unexpectedly accepted invalid context")
            } catch { precondition(Stub.sent.isEmpty && !error.localizedDescription.contains(key)) }
        }
    }

    private static func checkCatalog() async throws {
        func mock(_ body:String) -> Stub.Reply { .http(200,Data(body.utf8)) }
        func list(_ provider:FlowProvider,token:String=key) async throws -> [FlowModel] {
            try await FlowService.listModels(provider:provider,key:token,mockProtocol:Stub.self)
        }
        let page1 = """
        {"object":"list","data":[{"id":"gpt-6.3-astra"},{"id":"gpt-image-1"},{"id":"dall-e-3"},
           {"id":"gpt-4o-realtime-preview"},{"id":"text-embedding-3-small"},{"id":"gpt-audio-1"},
           {"id":"gpt-5.4-mini"},{"id":"gpt-5.4-mini"},{"id":"gpt-4.1-mini"},{"id":"gpt-\\ninvalid"},
           {"id":"gpt-\(key)"},{"id":"gpt-5.4-mini-2026-03-17"}],"has_more":true,"last_id":"gpt-5.4-mini-2026-03-17"}
        """
        let page2 = """
        {"object":"list","data":[{"id":"gpt-5.4-nano"},{"id":"gpt-5.4-mini"},{"id":"deepseek-flash"},{"id":"ft:gpt-4.1-mini:org:demo:test"}],"has_more":false}
        """
        Stub.prepare(mock(page1),then:[mock(page2)])
        let open=try await list(.openAI)
        precondition(Stub.sent.count==2 && Stub.sent[0].url?.absoluteString=="https://api.openai.com/v1/models")
        precondition(Stub.sent[1].url?.absoluteString=="https://api.openai.com/v1/models?after=gpt-5.4-mini-2026-03-17")
        for request in Stub.sent {
            precondition(request.httpMethod=="GET" && request.httpBody==nil && !request.url!.absoluteString.contains(key))
            precondition(request.value(forHTTPHeaderField:"Authorization")=="Bearer "+key)
        }
        precondition(open.count==6 && open.first?.id=="gpt-5.4-mini")
        precondition(open.first?.levels == [.off,.low,.medium,.high,.xhigh])
        precondition(open.first{$0.id=="gpt-6.3-astra"}?.levels == [.low,.medium,.high,.xhigh])
        precondition(open.first{$0.id=="gpt-4.1-mini"}?.levels == [.automatic])
        precondition(open.first{$0.id.hasSuffix("-03-17")}?.levels == open.first?.levels)

        let deepPage = """
        {"object":"list","data":[{"id":"deepseek-v4-pro","effort":{"supported_levels":["high","max","unknown","max"]}},
          {"id":"deepseek-flash","input_modalities":["image","text"],"output_modalities":["text"]},
          {"id":"deepseek-next","effort":{"supported_levels":["low","high"]}},{"id":"deepseek-speech","output_modalities":["audio"]}]}
        """
        Stub.prepare(mock(deepPage))
        let deep=try await list(.deepSeek)
        precondition(Stub.sent.count==1 && Stub.sent[0].url?.absoluteString=="https://api.deepseek.com/models")
        precondition(Stub.sent[0].httpMethod=="GET" && Stub.sent[0].httpBody==nil)
        precondition(deep.count==3 && deep[0].levels == [.off,.low,.high,.max])
        precondition(deep[1].id=="deepseek-v4-pro" && deep[1].levels == [.off,.high,.max])
        precondition(deep[2].levels == [.off,.low,.high])
        Stub.prepare(mock(#"{"object":"list","data":[]}"#))
        let empty=try await list(.deepSeek)
        precondition(empty.isEmpty)
        let problems:[(Stub.Reply,String)]=[
            (.http(401,Data(key.utf8)),"密钥"),(.http(403,Data(key.utf8)),"读取权限"),
            (.http(429,Data()),"额度"),(.redirect,"重定向"),(.failed(.timedOut),"超时"),
            (.http(504,Data()),"测试超时"),
            (mock("not json "+key),"模型列表"),(mock(#"{"error":{"message":"bad"}}"#),"模型列表"),
            (.http(200,Data(),["Content-Length":"3000000"]),"过大"),
            (mock(page1),"模型列表")
        ]
        for (bad,reason) in problems {
            Stub.prepare(bad)
            do { _=try await list(.openAI);fatalError("Invalid catalog accepted") }
            catch {
                precondition(error.localizedDescription.contains(reason) && !error.localizedDescription.contains(key))
                precondition(Stub.sent.count<=2)
            }
        }
        Stub.prepare(mock(deepPage))
        do { _=try await list(.deepSeek,token:"\n");fatalError("Missing token accepted") }
        catch { precondition(Stub.sent.isEmpty) }
        Stub.prepare(.pending)
        let pending=Task { try await list(.deepSeek) }
        for _ in 0..<100 where Stub.sent.isEmpty { try await Task.sleep(nanoseconds:10_000_000) }
        pending.cancel()
        do { _=try await pending.value; fatalError("Connection test could not be cancelled") }
        catch is CancellationError {}
    }

    private static func checkEfforts() async throws {
        let models=[FlowModel(.openAI,"gpt-5.4-mini"),FlowModel(.openAI,"gpt-6.3-astra"),
                    FlowModel(.openAI,"gpt-4.1-mini"),FlowModel(.openAI,"gpt-5"),
                    FlowModel(.deepSeek,"deepseek-flash"),FlowModel(.deepSeek,"deepseek-v4-pro")]
        for model in models {
            for effort in model.levels {
                for probe in [true,false] {
                    if probe {
                        Stub.prepare(response(#"{"ok":true}"#))
                        try await FlowService.testModel(key:key,model:model,effort:effort,mockProtocol:Stub.self)
                    } else {
                        Stub.prepare(response())
                        _=try await FlowService.chat(key:key,model:model,effort:effort,input:FlowInput(prompt:prompt),mockProtocol:Stub.self)
                    }
                    let request=Stub.sent[0]
                    precondition(Stub.sent.count==1 && request.httpMethod=="POST")
                    let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
                    let messages=body["messages"] as! [[String:String]]
                    precondition(body["model"] as? String == model.id)
                    if probe {
                        precondition(messages.count==1 && messages.first?["content"] == #"Return only this JSON object: {"ok":true}"#)
                        precondition(!String(decoding:request.httpBody!,as:UTF8.self).contains(prompt))
                    }
                    let budget=body[model.provider == .openAI ? "max_completion_tokens" : "max_tokens"] as! Int
                    precondition(probe ? budget<=1024 : budget==effort.tokenBudget)
                    if model.provider == .openAI {
                        precondition(body["thinking"] == nil && body["store"] as? Bool == false)
                        precondition(body["reasoning_effort"] as? String == (effort == .automatic ? nil : effort.rawValue))
                    } else {
                        precondition(body["thinking"] as? [String:String] == ["type":effort == .off ? "disabled" : "enabled"])
                        precondition(body["reasoning_effort"] as? String == (effort == .off ? nil : effort.rawValue))
                    }
                }
            }
        }
        Stub.prepare(response())
        do { try await FlowService.testModel(key:key,model:models[1],effort:.off,mockProtocol:Stub.self);fatalError("Invalid level accepted") }
        catch { precondition(Stub.sent.isEmpty && error.localizedDescription.contains("强度")) }
        for bad in [response(""),response(#"{"ok":false}"#),response(valid),response(finish:"length"),.http(401,Data(key.utf8))] {
            Stub.prepare(bad)
            do { try await FlowService.testModel(key:key,model:models[0],effort:.high,mockProtocol:Stub.self);fatalError("Invalid probe") }
            catch { precondition(Stub.sent.count==1 && !error.localizedDescription.contains(key)) }
        }
    }

    static func main() async throws {
        try await checkCatalog()
        try await checkEfforts()
        print("PASS: model discovery, pagination, effort options, provider payloads and independent connection/model checks")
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
        await rejects(response(), "模型名称", model: "gpt-sk-"+String(repeating:"x",count:22), beforeSending: true)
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
