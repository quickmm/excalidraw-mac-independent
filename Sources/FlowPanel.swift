import Cocoa
import SwiftUI
import WebKit

struct FlowExchange: Identifiable {
    let id = UUID()
    let provider: FlowProvider
    let prompt: String
    var reply = ""
    var count = 0
    var revised = false
    var failed = false
    var undone = false
    var complete: Bool { !failed && !undone && !reply.isEmpty }
}

enum FlowCheck: Equatable {
    case idle, working, passed(String), failed(String)
    var succeeded: Bool { if case .passed = self { return true }; return false }
}

@MainActor
final class FlowPanel: NSObject, ObservableObject {
    weak var board: Board?
    weak var editor: NSTextView?
    private let defaults: UserDefaults
    private var request: Task<Void, Never>?
    private var inspection: Task<Void, Never>?
    private var initialized = false
    private var threads = [String:[FlowExchange]]()
    private(set) var visible = false
    @Published private(set) var messages = [FlowExchange]()
    @Published private(set) var target: FlowSnapshot?
    @Published private(set) var provider: FlowProvider
    @Published private(set) var saved: Bool
    @Published private(set) var busy = false
    @Published private(set) var applying = false
    @Published private(set) var undoID = ""
    @Published private(set) var scrollID = 0
    @Published var settings = false
    @Published var choosingModel = false
    @Published var pendingRemoval = false
    @Published var draft = ""
    @Published private(set) var secret = ""
    @Published private(set) var model: String
    @Published private(set) var effort: FlowEffort
    @Published private(set) var catalog: [FlowModel]?
    @Published private(set) var connection = FlowCheck.idle
    @Published private(set) var verification = FlowCheck.idle
    private var checkTask: Task<Void,Never>?
    private var rememberedEfforts = [String:FlowEffort]()
    private var lastChoices = [FlowProvider:String]()
    private var retainedModel: FlowModel?
    var checking: Bool { connection == .working || verification == .working }
    var availableModels: [FlowModel] {
        if let catalog, !catalog.isEmpty { return catalog }
        return provider.suggestions.map { FlowModel(provider,$0) }
    }
    var currentModel: FlowModel {
        if let live = catalog?.first(where:{$0.id==model}) { return live }
        if let retainedModel, retainedModel.provider==provider && retainedModel.id==model { return retainedModel }
        return FlowModel(provider,model)
    }
    var missingModel: Bool { catalog?.contains(where:{$0.id==model}) == false }
    @Published var remember = true
    @Published var direction: String
    @Published var notice = ""
    var configured: Bool { saved || !secret.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    private var keyFlag: String { "Flow.hasKey." + provider.rawValue }
    private var modelPreference: String { "Flow.model." + provider.rawValue }
    private var reference: String { target?.target ?? "" }

    #if TESTING
    var testChat: ((FlowModel,String,FlowEffort,FlowInput) async throws -> FlowAnswer)?
    var testCatalog: ((FlowProvider,String) async throws -> [FlowModel])?
    var testVerification: ((FlowModel,String,FlowEffort) async throws -> Void)?
    #endif

    init(board: Board) {
        self.board = board
        #if TESTING
        let store = UserDefaults(suiteName:"FlowTests." + UUID().uuidString)!
        #else
        let store = UserDefaults.standard
        #endif
        defaults = store
        let selected = FlowProvider(rawValue:store.string(forKey:"Flow.provider") ?? "") ?? .openAI
        provider = selected
        saved = store.bool(forKey:"Flow.hasKey." + selected.rawValue)
        let previous = Self.previousModel(selected,store)
        model = previous.id
        retainedModel = previous
        effort = Self.previousEffort(previous,store)
        direction = store.string(forKey:"Flow.direction") == "LR" ? "LR" : "TB"
        super.init()
    }

    func present() {
        guard let board, !visible else { return }
        visible = true
        board.workspace.show(self)
        inspect(initialized ? reference : "auto", locate:true)
        focus()
    }

    func dismiss() {
        guard visible else { return }
        visible = false
        inspection?.cancel()
        resetChecks()
        if !applying { stop() }
        choosingModel = false
        settings = false
        pendingRemoval = false
        secret = ""
        board?.workspace.hide()
        if let board { board.window.makeFirstResponder(board.web) }
    }

    func focus() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.visible, !self.settings, let editor = self.editor else { return }
            editor.window?.makeFirstResponder(editor)
            editor.setSelectedRange(NSRange(location:editor.string.utf16.count,length:0))
        }
    }

    func handleUndo(redo: Bool) -> Bool {
        guard visible, let first = board?.window.firstResponder as? NSTextView else { return false }
        if first.hasMarkedText() { return true }
        let manager = first.undoManager
        if first === editor && draft.isEmpty && manager?.canUndo != true && manager?.canRedo != true {
            return false
        }
        if redo { manager?.redo() } else { manager?.undo() }
        return true
    }

    private static func previousModel(_ provider:FlowProvider,_ store:UserDefaults) -> FlowModel {
        let name = store.string(forKey:"Flow.model."+provider.rawValue) ?? ""
        let levels = store.stringArray(forKey:"Flow.levels."+provider.rawValue)
        return FlowModel(provider,FlowModel.validID(name) ? name : "",advertised:levels)
    }

    private static func previousEffort(_ model:FlowModel,_ store:UserDefaults) -> FlowEffort {
        if let raw=store.string(forKey:"Flow.effort."+model.provider.rawValue),
           let level=FlowEffort(rawValue:raw), model.levels.contains(level) { return level }
        return model.defaultEffort
    }

    private func storeOptions() {
        let choice=currentModel
        defaults.set(provider.rawValue,forKey:"Flow.provider")
        defaults.set(choice.id==provider.defaultModel ? "" : choice.id,forKey:modelPreference)
        defaults.set(effort.rawValue,forKey:"Flow.effort."+provider.rawValue)
        if provider == .deepSeek {
            defaults.set(choice.levels.filter{$0 != .off && $0 != .automatic}.map(\.rawValue),forKey:"Flow.levels."+provider.rawValue)
        }
        retainedModel=choice
    }

    private func keyForRequest() throws -> String {
        let value=secret.trimmingCharacters(in:.whitespacesAndNewlines)
        if !value.isEmpty { return value }
        if saved, let value=try FlowKeyStore.read(provider.rawValue) { return value }
        saved=false
        defaults.removeObject(forKey:keyFlag)
        throw DeskError("请先填写 " + provider.title + " 的 API Key。")
    }

    private func saveKey(_ value:String) throws {
        try FlowKeyStore.save(value,for:provider.rawValue)
        defaults.set(true,forKey:keyFlag)
        saved=true
        secret=""
    }

    func editSecret(_ value:String) {
        guard !busy, secret != value else { return }
        resetChecks()
        secret=value
        pendingRemoval=false
        notice=""
    }

    func showModels() {
        guard settings, !busy, !checking else { return }
        choosingModel=true
        notice=""
    }

    func selectModel(_ name:String) {
        guard !busy else { return }
        let next=name.trimmingCharacters(in:.whitespacesAndNewlines)
        let token=secret.trimmingCharacters(in:.whitespacesAndNewlines)
        guard FlowModel.validID(next),token.isEmpty || !next.contains(token) else {
            notice="请输入模型 ID，请勿在模型名称中填写 API 密钥。"
            return
        }
        cancelCheck()
        verification = .idle
        rememberedEfforts[provider.rawValue+"."+model]=effort
        model=next
        choosingModel=false
        let selected=currentModel
        if let old=rememberedEfforts[provider.rawValue+"."+model],selected.levels.contains(old) { effort=old }
        else if retainedModel?.id==next { effort=Self.previousEffort(selected,defaults) }
        else { effort=selected.defaultEffort }
        notice=""
    }

    func selectEffort(_ level:FlowEffort) {
        guard !busy, level != effort, currentModel.levels.contains(level) else { return }
        cancelCheck()
        verification = .idle
        effort=level
        rememberedEfforts[provider.rawValue+"."+model]=level
        notice=""
    }

    func cancelCheck() {
        checkTask?.cancel()
        checkTask=nil
        if connection == .working { connection = .idle }
        if verification == .working { verification = .idle }
    }

    private func resetChecks() {
        cancelCheck()
        connection = .idle
        verification = .idle
        catalog=nil
        if !currentModel.levels.contains(effort) { effort=currentModel.defaultEffort }
    }

    func testConnection() { check(modelOnly:false) }
    func testModel() { check(modelOnly:true) }

    private func check(modelOnly:Bool) {
        guard visible, settings, !busy, !checking else { return }
        let key: String
        notice=""
        pendingRemoval=false
        do { key=try keyForRequest() }
        catch {
            if modelOnly { verification = .failed(error.localizedDescription) }
            else { connection = .failed(error.localizedDescription) }
            return
        }
        let selected=provider, choice=currentModel, level=effort
        if modelOnly { verification = .working }
        else { connection = .working }
        checkTask=Task { [weak self] in
            guard let self else { return }
            let start=ProcessInfo.processInfo.systemUptime
            func duration() -> String {
                let ms=Int((ProcessInfo.processInfo.systemUptime-start)*1000)
                return ms<1000 ? "\(ms) ms" : String(format:"%.1f 秒",Double(ms)/1000)
            }
            do {
                if modelOnly {
                    #if TESTING
                    guard let mock=self.testVerification else { throw DeskError("缺少模型测试数据。") }
                    try await mock(choice,key,level)
                    #else
                    try await FlowService.testModel(key:key,model:choice,effort:level)
                    #endif
                    try Task.checkCancellation()
                    self.verification = .passed("模型已响应，JSON 测试通过 · "+duration())
                } else {
                    let list:[FlowModel]
                    #if TESTING
                    guard let mock=self.testCatalog else { throw DeskError("缺少连接测试数据。") }
                    list=try await mock(selected,key)
                    #else
                    list=try await FlowService.listModels(provider:selected,key:key)
                    #endif
                    try Task.checkCancellation()
                    self.catalog=list
                    if !self.currentModel.levels.contains(self.effort) {
                        self.effort=self.currentModel.defaultEffort
                        self.verification = .idle
                    }
                    let result=list.isEmpty ? "已连接，未列出对话模型" : "已连接 · \(list.count) 个对话模型"
                    self.connection = .passed(result+" · "+duration())
                }
            } catch {
                guard !Task.isCancelled else { return }
                if modelOnly { self.verification = .failed(error.localizedDescription) }
                else {
                    self.catalog=nil
                    if !self.currentModel.levels.contains(self.effort) { self.effort=self.currentModel.defaultEffort }
                    self.connection = .failed(error.localizedDescription)
                }
            }
            self.checkTask=nil
        }
    }

    func choose(_ value: FlowProvider) {
        guard !busy, value != provider else { return }
        lastChoices[provider]=model
        rememberedEfforts[provider.rawValue+"."+model]=effort
        resetChecks()
        choosingModel=false
        secret = ""
        provider = value
        pendingRemoval = false
        notice = ""
        saved = defaults.bool(forKey:keyFlag)
        let previous=Self.previousModel(provider,defaults)
        retainedModel=previous
        model=lastChoices[provider] ?? previous.id
        let choice=currentModel
        if let old=rememberedEfforts[provider.rawValue+"."+model],choice.levels.contains(old) { effort=old }
        else if choice.id==previous.id { effort=Self.previousEffort(previous,defaults) }
        else { effort=choice.defaultEffort }
        if !saved { settings = true }
    }

    func configure() {
        guard !busy else { return }
        settings = true
        pendingRemoval = false
        notice = ""
    }

    func finishSettings() {
        guard !busy else { return }
        if choosingModel { choosingModel=false; notice=""; return }
        cancelCheck()
        let token = secret.trimmingCharacters(in:.whitespacesAndNewlines)
        guard FlowModel.validID(model),token.isEmpty || !model.contains(token) else {
            notice = "请检查模型名称，API 密钥请填在专用输入框。"
            return
        }
        guard token.utf8.count <= 1024, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            notice = "密钥不能包含空格或换行，请重新粘贴。"
            return
        }
        secret = token
        if remember && !token.isEmpty && (connection.succeeded || verification.succeeded) {
            do { try saveKey(token) }
            catch { notice="密钥未能保存。" + error.localizedDescription; return }
        }
        storeOptions()
        choosingModel = false
        settings = false
        notice = ""
        pendingRemoval = false
        focus()
    }

    func forgetKey() {
        guard !busy else { return }
        guard pendingRemoval else { pendingRemoval=true; return }
        resetChecks()
        do {
            try FlowKeyStore.remove(provider.rawValue)
            defaults.removeObject(forKey:keyFlag)
            saved = false
            pendingRemoval = false
            secret = ""
            notice = ""
        } catch { notice = error.localizedDescription }
    }

    func newChat() {
        guard !busy else { return }
        inspection?.cancel()
        if !reference.isEmpty { threads[reference] = messages }
        target = nil
        messages = []
        undoID = ""
        draft = ""
        notice = ""
        initialized = true
        choosingModel = false
        settings = false
        focus()
    }

    func refresh() {
        if visible && !busy && initialized && target != nil { inspect(reference) }
    }
    func useSelection() { inspect("selected",locate:true) }
    func locate() { if target != nil { inspect(reference,locate:true) } }

    private func inspect(_ token: String, locate: Bool = false) {
        guard visible, !busy, let board else { return }
        inspection?.cancel()
        inspection = Task { [weak self] in
            do {
                let result = try await board.canvas(locate ? "locate" : "inspect",target:token)
                guard !Task.isCancelled, let self, self.visible, !self.busy else { return }
                let next = result.info?.target ?? ""
                if next != self.reference {
                    if !self.reference.isEmpty { self.threads[self.reference] = self.messages }
                    self.messages = self.threads.removeValue(forKey:next) ?? []
                    if let info = result.info { self.direction = info.direction }
                    self.scrollID += 1
                }
                self.undoID = result.undo ?? ""
                self.target = result.info
                self.initialized = true
                if locate { self.notice = "" }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.initialized = true
                self.undoID = ""
                self.notice = error.localizedDescription
            }
        }
    }

    func undoEdit() {
        guard !busy, let board, let index = messages.lastIndex(where:{$0.id.uuidString==undoID}) else { return }
        inspection?.cancel()
        busy = true
        applying = true
        let id = undoID
        Task {
            defer { busy=false; applying=false }
            do {
                let result = try await board.canvas("undo",target:reference,commit:id)
                target = result.info
                if let info = result.info { direction = info.direction }
                messages[index].undone = true
                notice = ""
                undoID = ""
            } catch { notice = error.localizedDescription }
        }
    }

    func retry() {
        guard !busy, let last = messages.last, last.failed else { return }
        if !draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && draft != last.prompt {
            notice = "输入框里已有新内容。请先发送或清空，再重试上一条。"
            return
        }
        draft = last.prompt
        send()
    }

    func stop() {
        guard busy, !applying else { return }
        request?.cancel()
        request = nil
        finishFailure("已停止，画布未更改。")
    }

    private func finishFailure(_ message: String) {
        if !messages.isEmpty {
            messages[messages.count-1].failed = true
            messages[messages.count-1].reply = message
        }
        applying = false
        busy = false
        scrollID += 1
    }

    func send() {
        guard visible, !busy, !settings, editor?.hasMarkedText() != true, let board, board.ready else { return }
        let prompt = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard prompt.count <= 8000, prompt.utf8.count <= 32_000 else {
            notice = "消息过长，请精简到 8000 字以内。"
            return
        }
        let input = secret.trimmingCharacters(in:.whitespacesAndNewlines)
        let selected = provider
        let choice=currentModel, level=effort, name=choice.id
        let key: String
        do { key=try keyForRequest() }
        catch { configure(); notice=error.localizedDescription+" 消息已保留。"; return }
        guard !prompt.contains(key), !name.contains(key), !name.lowercased().hasPrefix("sk-"),
              prompt.range(of:#"\bsk-[A-Za-z0-9_-]{16,}"#,options:.regularExpression) == nil else {
            notice = "请从消息和模型名称中移除密钥，只把它填入 API Key 输入框。"
            return
        }
        inspection?.cancel()
        initialized = true
        let current = reference, axis = direction, shouldSave = remember && !input.isEmpty
        let history = messages.filter { $0.complete && $0.provider==selected }.suffix(5)
            .map { FlowTurn(prompt:$0.prompt,reply:$0.reply) }
        let entry = FlowExchange(provider:selected,prompt:prompt)
        if let last=messages.last, last.failed, last.prompt==prompt { messages.removeLast() }
        messages.append(entry)
        draft = ""
        editor?.undoManager?.removeAllActions()
        notice = ""
        busy = true
        scrollID += 1
        request = Task { [weak self] in
            guard let self else { return }
            do {
                let live = try await board.canvas("inspect",target:current)
                try Task.checkCancellation()
                let context = FlowInput(prompt:prompt,history:history,graph:live.info?.graph,
                                        selection:live.info?.selection ?? [],direction:axis)
                let answer: FlowAnswer
                #if TESTING
                guard let mock = self.testChat else { throw DeskError("测试模式下未接入网络。") }
                answer = try await mock(choice,key,level,context)
                #else
                answer = try await FlowService.chat(key:key,model:choice,effort:level,input:context)
                #endif
                try Task.checkCancellation()
                guard board.flowPanel === self, self.visible, self.messages.last?.id==entry.id else { return }
                var completed = entry
                completed.reply = answer.reply
                if let graph = answer.graph {
                    self.applying = true
                    let result = try await board.canvas("apply",target:current,revision:live.info?.revision ?? "",
                                                        graph:graph,direction:answer.direction ?? axis,commit:entry.id.uuidString)
                    guard let info = result.info else { throw DeskError("无法更新流程图。") }
                    completed.count = info.count
                    completed.revised = !current.isEmpty
                    self.target = info
                    self.direction = info.direction
                    self.undoID = result.undo ?? ""
                }
                self.storeOptions()
                self.defaults.set(self.direction,forKey:"Flow.direction")
                if shouldSave {
                    do { try self.saveKey(key) }
                    catch { self.notice="本次请求已成功，密钥未能保存。" + error.localizedDescription }
                }
                self.messages[self.messages.count-1] = completed
                self.busy = false
                self.applying = false
                self.scrollID += 1
                self.request = nil
                self.refresh()
            } catch {
                guard !Task.isCancelled, self.messages.last?.id==entry.id else { return }
                self.finishFailure(error.localizedDescription)
                self.request = nil
                self.refresh()
            }
        }
    }
}
