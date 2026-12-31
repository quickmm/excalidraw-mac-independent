import Cocoa
import WebKit

extension Board {
    func showFlowPanel() {
        guard ready, flowPanel == nil, window.attachedSheet == nil else { return }
        let panel = FlowPanel(board: self)
        flowPanel = panel
        panel.present()
    }
}

// Only the native sheet handles prompts and credentials. The web view can ask
// to show it, but cannot submit a request, pick a provider or read a saved key.
@MainActor
final class FlowPanel: NSObject, NSTextViewDelegate {
    private final class Content: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ dirtyRect: NSRect) {
            NSColor.windowBackgroundColor.setFill()
            dirtyRect.fill()
        }
    }
    private static let examples = [
        ("请假审批", "员工提交请假申请，主管审批。不通过则返回修改，再次提交；通过后判断是否超过 3 天，超过需总监审批，最后由人事备案并通知员工。"),
        ("订单退款", "收到退款申请后检查是否已发货。未发货则直接退款，已发货则等待退货并验收。验收通过后原路退款，否则转人工处理，最后通知客户。"),
        ("账号登录", "用户输入账号密码，校验成功则进入首页。失败后判断是否已连续失败 5 次，未达到则重新输入，达到则锁定账号并提示找回密码。")
    ]
    private weak var board: Board?
    private let defaults: UserDefaults
    private var job: Task<Void, Never>?
    private var inserting = false
    private var pendingRemoval = false
    private let canvas = Content(frame: NSRect(x:0,y:0,width:548,height:478))
    let sheet = NSPanel(contentRect:NSRect(x:0,y:0,width:548,height:478),
                        styleMask:[.titled],backing:.buffered,defer:false)
    let descriptionInput = NSTextView(frame:.zero)
    let providers = NSPopUpButton()
    let direction = NSSegmentedControl(labels:["↓  纵向","→  横向"],trackingMode:.selectOne,target:nil,action:nil)
    let secret = NSSecureTextField()
    let model = NSTextField()
    let remember = NSButton(checkboxWithTitle:"成功后将密钥保存到本机钥匙串",target:nil,action:nil)
    private let placeholder = NSTextField(wrappingLabelWithString:"例如，用户提交申请后由主管审批。通过则归档，未通过则退回修改，再次提交。")
    private let status = NSTextField(wrappingLabelWithString:"")
    private let spinner = NSProgressIndicator()
    private let forget = NSButton()
    private let submit = NSButton()
    private let cancel = NSButton()
    private var fields = [NSControl]()
    private var provider: FlowProvider { FlowProvider.allCases[providers.indexOfSelectedItem] }
    private var keyFlag: String { "Flow.hasKey." + provider.rawValue }
    private var modelPreference: String { "Flow.model." + provider.rawValue }
    private var saved: Bool { defaults.bool(forKey:keyFlag) }

    #if TESTING
    var testGenerate: ((FlowProvider,String,String,String) async throws -> String)?
    var testStatus: String { status.stringValue }
    #endif

    init(board: Board) {
        self.board = board
        #if TESTING
        defaults = UserDefaults(suiteName:"FlowTests." + UUID().uuidString)!
        #else
        defaults = .standard
        #endif
        super.init()
        sheet.title = "AI 流程图"
        sheet.isReleasedWhenClosed = false
        sheet.contentView = canvas
        sheet.isRestorable = false
        assemble()
        configureProvider()
    }

    private func place(_ view: NSView, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) {
        view.frame = NSRect(x:x,y:y,width:w,height:h)
        canvas.addSubview(view)
    }
    private func label(_ text: String,_ x: CGFloat,_ y: CGFloat,_ w: CGFloat,
                       size: CGFloat = 13, bold: Bool = false) {
        let field = NSTextField(labelWithString:text)
        field.font = NSFont.systemFont(ofSize:size,weight:bold ? .semibold : .regular)
        field.textColor = bold ? .labelColor : .secondaryLabelColor
        place(field,x,y,w,size + 8)
    }
    private func action(_ button: NSButton,_ title: String,_ selector: Selector, link: Bool = false) {
        button.title = title
        button.target = self
        button.action = selector
        button.bezelStyle = .rounded
        if link {
            button.isBordered = false
            button.font = NSFont.systemFont(ofSize:12,weight:.medium)
            button.contentTintColor = .controlAccentColor
            fields.append(button)
        }
    }
    private func assemble() {
        let star = NSImageView()
        star.image = NSImage(systemSymbolName:"sparkles",accessibilityDescription:nil)
        star.symbolConfiguration = .init(pointSize:23,weight:.medium)
        let violet = NSColor(srgbRed:0.396,green:0.322,blue:0.847,alpha:1)
        star.contentTintColor = .systemIndigo
        place(star,22,20,32,32)
        label("AI 流程图",61,23,224,size:20,bold:true)
        direction.selectedSegment = defaults.string(forKey:"Flow.direction") == "LR" ? 1 : 0
        direction.setAccessibilityLabel("布局方向")
        place(direction,362,24,164,28)
        label("描述流程中的步骤和判断条件，生成可编辑的图形与连线。",23,61,508)

        let border = NSBox()
        border.boxType = .custom
        border.cornerRadius = 10
        border.fillColor = .textBackgroundColor
        border.borderWidth = 1
        border.borderColor = .separatorColor
        place(border,24,90,500,109)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        place(scroll,29,95,490,99)
        let tv = descriptionInput
        tv.frame = NSRect(origin:.zero,size:scroll.contentSize)
        tv.minSize = .init(width:0,height:scroll.contentSize.height)
        tv.maxSize = .init(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        tv.isHorizontallyResizable = false
        tv.isVerticallyResizable = true
        tv.autoresizingMask = .width
        tv.textContainer?.widthTracksTextView = true
        tv.textContainerInset = NSSize(width:4,height:6)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.drawsBackground = false
        tv.font = .systemFont(ofSize:14)
        tv.textColor = .labelColor
        tv.delegate = self
        tv.setAccessibilityLabel("流程描述")
        scroll.documentView = tv
        placeholder.textColor = .tertiaryLabelColor
        placeholder.font = .systemFont(ofSize:14)
        place(placeholder,36,101,468,64)
        // Keep the editor above the hint so every click enters the text view.
        canvas.addSubview(scroll,positioned:.above,relativeTo:placeholder)
        label("试试",23,212,35,size:12)
        for (i,example) in Self.examples.enumerated() {
            let button = NSButton()
            action(button,example.0,#selector(examplePicked(_:)),link:true)
            button.bezelStyle = .inline
            button.tag = i
            place(button,CGFloat(58 + i * 78),207,72,26)
        }
        label("插入到现有画稿旁，可撤销",366,212,166,size:12)

        let line = NSBox()
        line.boxType = .separator
        place(line,24,244,500,1)
        label("服务商",23,265,70,bold:true)
        providers.addItems(withTitles:FlowProvider.allCases.map(\.title))
        let selected = FlowProvider(rawValue:defaults.string(forKey:"Flow.provider") ?? "") ?? .openAI
        providers.selectItem(at:FlowProvider.allCases.firstIndex(of:selected) ?? 0)
        providers.target = self
        providers.action = #selector(providerChanged)
        providers.setAccessibilityLabel("AI 服务商")
        place(providers,87,258,188,31)
        label("模型",291,265,42,bold:true)
        model.bezelStyle = .roundedBezel
        model.font = .systemFont(ofSize:13)
        model.setAccessibilityLabel("模型名称")
        model.toolTip = "留空使用平台默认模型，也可填写支持 JSON 输出的聊天模型名称。"
        place(model,334,260,190,26)
        label("API Key",23,305,68,bold:true)
        secret.bezelStyle = .roundedBezel
        secret.setAccessibilityLabel("API Key")
        place(secret,89,300,330,26)
        let getKey = NSButton()
        action(getKey,"获取密钥 ↗",#selector(openKeys),link:true)
        place(getKey,429,300,96,26)
        remember.state = .on
        remember.font = .systemFont(ofSize:12)
        place(remember,89,335,270,22)
        action(forget,"移除已存密钥",#selector(forgetKey),link:true)
        place(forget,367,333,158,26)
        fields += [providers,direction,model,secret,remember]
        status.font = .systemFont(ofSize:12)
        status.maximumNumberOfLines = 2
        place(status,23,372,501,38)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        place(spinner,24,376,16,16)
        label("⌘ ↩  生成",23,432,125,size:12)
        action(cancel,"取消",#selector(cancelClicked))
        cancel.keyEquivalent = "\u{1b}"
        place(cancel,304,421,88,37)
        action(submit,"生成并插入",#selector(generate))
        submit.keyEquivalent = "\r"
        submit.keyEquivalentModifierMask = [.command]
        submit.bezelColor = violet
        place(submit,400,421,124,37)
    }

    func present() {
        guard let board else { return }
        board.window.beginSheet(sheet) { [weak self] _ in self?.job?.cancel() }
        sheet.makeFirstResponder(descriptionInput)
    }

    func closeSheet() {
        job?.cancel()
        job = nil
        secret.stringValue = ""
        sheet.sheetParent?.endSheet(sheet)
        if board?.flowPanel === self { board?.flowPanel = nil }
    }

    private func message(_ text: String, error: Bool = false) {
        status.stringValue = text
        status.textColor = error ? .systemRed : .secondaryLabelColor
    }

    private func notice() {
        let recipient = provider == .openAI ? "OpenAI" : "DeepSeek"
        message("生成时仅将描述和绘图指令发送至 " + recipient + "，不会上传画稿。API 用量由服务商单独计费。")
    }

    private func configureProvider() {
        pendingRemoval = false
        forget.title = "移除已存密钥"
        forget.isHidden = !saved
        secret.stringValue = ""
        secret.placeholderString = saved ? "已保存，留空使用或输入新密钥替换" : "粘贴 " + (provider == .openAI ? "OpenAI" : "DeepSeek") + " API Key"
        model.placeholderString = provider.defaultModel
        model.stringValue = defaults.string(forKey:modelPreference) ?? ""
        notice()
    }

    @objc private func providerChanged() {
        guard job == nil else { return }
        configureProvider()
    }
    @objc private func forgetKey() {
        guard job == nil else { return }
        guard pendingRemoval else {
            pendingRemoval = true
            forget.title = "确认移除本机密钥"
            message("再次点击确认，仅移除本机保存的 " + provider.title + " 密钥。")
            return
        }
        do {
            try FlowKeyStore.remove(provider.rawValue)
            defaults.removeObject(forKey:keyFlag)
            configureProvider()
        } catch { message(error.localizedDescription,error:true) }
    }
    @objc private func openKeys() { NSWorkspace.shared.open(provider.keyURL) }
    @objc private func examplePicked(_ sender: NSButton) {
        let text = Self.examples[sender.tag].1
        let range = NSRange(location:0,length:descriptionInput.textStorage?.length ?? 0)
        if descriptionInput.shouldChangeText(in:range,replacementString:text) {
            descriptionInput.replaceCharacters(in:range,with:text)
            descriptionInput.didChangeText()
        }
        sheet.makeFirstResponder(descriptionInput)
    }
    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !descriptionInput.string.isEmpty
    }
    func textView(_ textView:NSTextView,doCommandBy selector:Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            cancelClicked()
            return true
        }
        return false
    }

    @objc func cancelClicked() {
        if inserting { return }
        guard let job else { closeSheet();return }
        job.cancel()
        cancel.isEnabled = false
        message("正在停止请求…")
    }

    private func busy(_ waiting: Bool) {
        for item in fields { item.isEnabled = !waiting }
        descriptionInput.isEditable = !waiting
        cancel.isEnabled = true
        cancel.title = waiting ? "停止" : "取消"
        submit.isEnabled = !waiting
        submit.title = waiting ? "生成中…" : "生成并插入"
        status.frame.origin.x = waiting ? 48 : 23
        if waiting {
            spinner.startAnimation(nil)
            message("正在使用 " + provider.title + " 生成流程图…")
        } else {
            spinner.stopAnimation(nil)
        }
    }

    @objc func generate() {
        guard job == nil, board?.ready == true, sheet.sheetParent != nil else { return }
        let prompt = descriptionInput.string.trimmingCharacters(in:.whitespacesAndNewlines)
        let modelID = model.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let input = secret.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            message("请先描述要绘制的流程，或选取上方示例。",error:true)
            sheet.makeFirstResponder(descriptionInput)
            return
        }
        guard !modelID.lowercased().hasPrefix("sk-"),
              prompt.range(of:#"\bsk-[A-Za-z0-9_-]{16,}"#,options:.regularExpression) == nil else {
            message("请将密钥放在 API Key 栏，从描述和模型名称中移除密钥。",error:true)
            return
        }
        let selected = provider
        let axis = direction.selectedSegment == 1 ? "LR" : "TB"
        let saveKey = remember.state == .on && !input.isEmpty
        let key: String
        do {
            if !input.isEmpty {
                key = input
            } else if saved, let stored = try FlowKeyStore.read(selected.rawValue) {
                key = stored
            } else {
                defaults.removeObject(forKey:keyFlag)
                forget.isHidden = true
                secret.placeholderString = "粘贴对应平台的 API Key"
                message("请填写 " + selected.title + " 的 API Key。点击「获取密钥」可打开平台页面。",error:true)
                sheet.makeFirstResponder(secret)
                return
            }
        } catch { message(error.localizedDescription,error:true);return }
        guard !prompt.contains(key), !modelID.contains(key) else {
            message("描述或模型名称中含有密钥，请移除后再生成。",error:true)
            return
        }
        busy(true)
        job = Task { [weak self] in
            guard let self else { return }
            defer { self.job = nil }
            do {
                let result: String
                #if TESTING
                guard let generate = self.testGenerate else { throw DeskError("测试环境未配置模拟服务。") }
                result = try await generate(selected,key,modelID,prompt)
                #else
                result = try await FlowService.generate(provider:selected,key:key,model:modelID,prompt:prompt)
                #endif
                try Task.checkCancellation()
                guard let board=self.board, board.ready, board.flowPanel === self else { return }
                self.inserting = true
                self.cancel.isEnabled = false
                self.message("正在排列图形和连线…")
                let count: Int
                do {
                    count = try await withCheckedThrowingContinuation { continuation in
                        board.web.callAsyncJavaScript("return await window.desk.addFlow(raw, direction)",
                            arguments:["raw":result,"direction":axis],in:nil,in:.page) { result in
                            if case .success(let value) = result, let n = value as? Int, n > 0 {
                                continuation.resume(returning:n)
                            } else {
                                continuation.resume(throwing:DeskError("无法插入流程图。"))
                            }
                        }
                    }
                } catch {
                    throw DeskError("无法插入流程图。请确认画稿已加载，或简化描述后重试。")
                }
                guard board.flowPanel === self else { return }
                var feedback = "已插入 \(count) 个节点，⌘Z 撤销"
                self.defaults.set(selected.rawValue,forKey:"Flow.provider")
                self.defaults.set(axis,forKey:"Flow.direction")
                if modelID.isEmpty || modelID == selected.defaultModel {
                    self.defaults.removeObject(forKey:self.modelPreference)
                } else {
                    self.defaults.set(modelID,forKey:self.modelPreference)
                }
                if saveKey {
                    do {
                        try FlowKeyStore.save(key,for:selected.rawValue)
                        self.defaults.set(true,forKey:self.keyFlag)
                    } catch { feedback = "已插入流程图，但未能保存密钥。" + error.localizedDescription }
                }
                self.closeSheet()
                board.window.makeFirstResponder(board.web)
                board.toast(feedback)
            } catch {
                guard self.sheet.sheetParent != nil else { return }
                self.inserting = false
                self.busy(false)
                if Task.isCancelled || error is CancellationError {
                    self.message("已停止生成，原画稿保持不变。")
                } else {
                    self.message(error.localizedDescription,error:true)
                }
            }
        }
    }
}
