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
    @Published var pendingRemoval = false
    @Published var draft = ""
    @Published var secret = ""
    @Published var model: String
    @Published var remember = true
    @Published var direction: String
    @Published var notice = ""
    var configured: Bool { saved || !secret.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    private var keyFlag: String { "Flow.hasKey." + provider.rawValue }
    private var modelPreference: String { "Flow.model." + provider.rawValue }
    private var reference: String { target?.target ?? "" }

    #if TESTING
    var testChat: ((FlowProvider,String,String,FlowInput) async throws -> FlowAnswer)?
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
        model = store.string(forKey:"Flow.model." + selected.rawValue) ?? ""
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
        if !applying { stop() }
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
        let manager = first.undoManager
        if first === editor && draft.isEmpty && manager?.canUndo != true && manager?.canRedo != true {
            return false
        }
        if redo { manager?.redo() } else { manager?.undo() }
        return true
    }

    func choose(_ value: FlowProvider) {
        guard !busy, value != provider else { return }
        secret = ""
        provider = value
        pendingRemoval = false
        notice = ""
        saved = defaults.bool(forKey:keyFlag)
        model = defaults.string(forKey:modelPreference) ?? ""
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
        let name = model.trimmingCharacters(in:.whitespacesAndNewlines)
        let token = secret.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !name.lowercased().hasPrefix("sk-"), token.isEmpty || !name.contains(token),
              name.isEmpty || name.range(of:#"\A[a-zA-Z0-9._:-]{1,128}\z"#,options:.regularExpression) != nil else {
            notice = "请检查模型名称，API 密钥请填在专用输入框。"
            return
        }
        guard token.utf8.count <= 1024, token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            notice = "密钥不能包含空格或换行，请重新粘贴。"
            return
        }
        secret = token
        model = name
        settings = false
        notice = ""
        pendingRemoval = false
        focus()
    }

    func forgetKey() {
        guard !busy else { return }
        guard pendingRemoval else { pendingRemoval=true; return }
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
        guard visible, !busy, !settings, let board, board.ready else { return }
        let prompt = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !prompt.isEmpty else { return }
        guard prompt.count <= 8000, prompt.utf8.count <= 32_000 else {
            notice = "消息过长，请精简到 8000 字以内。"
            return
        }
        let input = secret.trimmingCharacters(in:.whitespacesAndNewlines)
        let selected = provider
        let name = model.trimmingCharacters(in:.whitespacesAndNewlines)
        let key: String
        do {
            if !input.isEmpty { key = input }
            else if saved, let stored = try FlowKeyStore.read(selected.rawValue) { key = stored }
            else {
                saved = false
                defaults.removeObject(forKey:keyFlag)
                configure()
                notice = "请先填写 " + selected.title + " 的 API Key。消息已为你保留。"
                return
            }
        } catch { configure(); notice=error.localizedDescription; return }
        guard !prompt.contains(key), !name.contains(key), !name.lowercased().hasPrefix("sk-"),
              prompt.range(of:#"\bsk-[A-Za-z0-9_-]{16,}"#,options:.regularExpression) == nil else {
            notice = "请从消息和模型名称中移除密钥，只把它填入 API Key 输入框。"
            return
        }
        inspection?.cancel()
        initialized = true
        let current = reference, axis = direction, saveKey = remember && !input.isEmpty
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
                answer = try await mock(selected,key,name,context)
                #else
                answer = try await FlowService.chat(provider:selected,key:key,model:name,input:context)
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
                self.defaults.set(selected.rawValue,forKey:"Flow.provider")
                self.defaults.set(self.direction,forKey:"Flow.direction")
                self.defaults.set(name==selected.defaultModel ? "" : name,forKey:self.modelPreference)
                if saveKey {
                    do {
                        try FlowKeyStore.save(key,for:selected.rawValue)
                        self.saved=true
                        self.defaults.set(true,forKey:self.keyFlag)
                        self.secret=""
                    } catch { self.notice="本次请求已成功，密钥未能保存。" + error.localizedDescription }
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
