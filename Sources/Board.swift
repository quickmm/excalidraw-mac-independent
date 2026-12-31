import Cocoa
import WebKit
import UniformTypeIdentifiers

final class Board: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    unowned let owner: SketchApp
    let window: NSWindow
    let web: WKWebView
    let workspace = FlowWorkspace()
    var url: URL?
    var date: Date?
    let draft: URL
    var initial: String
    var ready = false
    var errorShown = false
    var exporting = false
    var picker: NSSharingServicePicker?
    var flowPanel: FlowPanel?
    private var revision = 0
    private var backupFailure = false
    var dirty: Bool {
        get { window.isDocumentEdited }
        set { window.isDocumentEdited = newValue }
    }
    var name: String { url?.deletingPathExtension().lastPathComponent ?? (initial.isEmpty ? "未命名画稿" : "画稿副本") }

    init(owner: SketchApp, url: URL? = nil, raw: String = "", recovery: URL? = nil) {
        self.owner=owner
        self.url=url
        self.initial=raw
        if let file=url { self.date=try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate }
        self.draft = recovery ?? Storage.drafts.appendingPathComponent(UUID().uuidString+".excalidraw")
        let config=WKWebViewConfiguration()
        config.setURLSchemeHandler(Assets(),forURLScheme:"desk")
        config.websiteDataStore = .nonPersistent()
        web=WKWebView(frame:.zero,configuration:config)
        let screen=NSScreen.main?.visibleFrame.size ?? NSSize(width:1280,height:820)
        let frame=NSRect(x:0,y:0,width:min(1230,screen.width*0.9),height:min(810,screen.height*0.9))
        window=NSWindow(contentRect:frame,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        super.init()
        web.configuration.userContentController.add(self,name:"desk")
        web.navigationDelegate=self
        web.uiDelegate=self
        window.isReleasedWhenClosed=false
        window.delegate=self
        window.contentMinSize=NSSize(width:820,height:510)
        workspace.install(web)
        window.contentView=workspace
        window.tabbingMode = .disallowed
        window.center()
        if let previous=owner.active?.window {
            let p=previous.frame
            window.cascadeTopLeft(from:NSPoint(x:p.minX+22,y:p.maxY-22))
        }
        window.title=name
        window.representedURL=url
        dirty = !raw.isEmpty && url == nil
        if dirty && recovery == nil { backup(raw) }
        #if TESTING
        window.ignoresMouseEvents=true
        window.orderBack(nil)
        #else
        window.makeKeyAndOrderFront(nil)
        #endif
        window.makeFirstResponder(web)
        web.load(URLRequest(url:Assets.home))
        DispatchQueue.main.asyncAfter(deadline:.now()+18){[weak self] in
            if let self=self, !self.ready { self.startupError("编辑器未能及时加载。请重新打开画稿。") }
        }
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,
                 decisionHandler:@escaping (WKNavigationActionPolicy)->Void){
        if action.request.url == Assets.home && action.targetFrame?.isMainFrame == true && !ready {
            decisionHandler(.allow);return
        }
        if let url=action.request.url, ["https","http"].contains(url.scheme?.lowercased() ?? ""),
           (action.navigationType == .linkActivated || action.targetFrame == nil) {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error){
        startupError(error.localizedDescription)
    }
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView){
        flowPanel?.dismiss()
        flowPanel=nil
        ready=false
        if let backup=try? Storage.read(draft),dirty { initial=backup }
        webView.load(URLRequest(url:Assets.home))
        alert("编辑器已重新加载","已尝试从本机最近一次保存的内容恢复，部分最新更改可能丢失。")
    }
    func webView(_ webView:WKWebView,runOpenPanelWith parameters:WKOpenPanelParameters,
                 initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping ([URL]?)->Void){
        let panel=NSOpenPanel()
        panel.canChooseDirectories=false
        panel.allowsMultipleSelection=parameters.allowsMultipleSelection
        panel.beginSheetModal(for:window){ response in completionHandler(response == .OK ? panel.urls : nil) }
    }
    func webView(_ webView:WKWebView,runJavaScriptAlertPanelWithMessage message:String,
                 initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping ()->Void){
        let a=NSAlert(); a.messageText=String(message.prefix(400)); a.addButton(withTitle:"好")
        a.beginSheetModal(for:window){_ in completionHandler()}
    }
    func webView(_ webView:WKWebView,runJavaScriptConfirmPanelWithMessage message:String,
                 initiatedByFrame frame:WKFrameInfo,completionHandler:@escaping (Bool)->Void){
        let a=NSAlert();a.messageText=String(message.prefix(400))
        a.addButton(withTitle:"确定");a.addButton(withTitle:"取消")
        a.beginSheetModal(for:window){response in completionHandler(response == .alertFirstButtonReturn)}
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url == Assets.home,
              let body=message.body as? [String:Any], let action=body["action"] as? String,
              let value=body["value"] as? String else {return}
        switch action {
        case "boot":
            let dark=window.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            let library=(try? String(contentsOf:Storage.library,encoding:.utf8)) ?? "[]"
            web.callAsyncJavaScript("window.desk.render(raw,library,dark)",arguments:["raw":initial,"library":library,"dark":dark],in:nil,in:.page){[weak self] result in
                if case .failure(let e)=result { self?.startupError(e.localizedDescription) }
            }
        case "startupError": startupError(value)
        case "ready":
            ready=true
            #if TESTING
            self.owner.check(self)
            #endif
        case "modified":
            if ready {revision += 1; dirty=true}
        case "backup": if dirty && ready {backup(value)}
        case "flowChanged": flowPanel?.refresh()
        case "theme": workspace.followTheme(dark:value=="dark")
        case "library":
            if ready { do {try Data(value.utf8).write(to:Storage.library,options:.atomic)} catch {toast("素材库保存失败")} }
        case "import":
            do { try Storage.validate(value);owner.board(raw:value) }
            catch { alert("无法打开画稿",error.localizedDescription) }
        case "new","open","save","copy","png","svg","sharePNG","shareFile","link","aiFlow":
            if ready { owner.perform(action, board:self) }
        default: break
        }
    }
    func startupError(_ detail:String){
        guard !errorShown else {return};errorShown=true
        #if TESTING
        print("BOOT ERROR",detail);exit(1)
        #else
        alert("画稿加载失败",String(detail.prefix(350)))
        #endif
    }
    func alert(_ title:String,_ detail:String){
        let a=NSAlert()
        a.messageText=title;a.informativeText=detail;a.addButton(withTitle:"好")
        a.beginSheetModal(for:window)
    }
    func toast(_ text:String){
        web.callAsyncJavaScript("window.desk.toast(text)",arguments:["text":text],in:nil,in:.page,completionHandler:nil)
    }
    func backup(_ text:String){
        do {
            guard text.utf8.count <= 100 * 1024 * 1024 else {throw DeskError("画稿超过 100 MB，请缩小图片或拆分画稿。")}
            try Data(text.utf8).write(to:draft,options:.atomic)
        }
        catch { if !backupFailure { backupFailure=true; alert("无法保存恢复草稿","请按 ⌘S 手动保存。"+error.localizedDescription) } }
    }
    func clearDraft(){ if Storage.fm.fileExists(atPath:draft.path){try? Storage.fm.removeItem(at:draft)} }
    func windowWillClose(_ notification:Notification){
        flowPanel?.dismiss()
        flowPanel=nil
        web.configuration.userContentController.removeScriptMessageHandler(forName:"desk")
        owner.boards.removeAll{$0===self}
    }
    func windowShouldClose(_ sender:NSWindow)->Bool{
        if !dirty { return true }
        confirmClose { [weak self] ok in if ok {self?.window.close()} }
        return false
    }
    func confirmClose(_ done:@escaping (Bool)->Void){
        guard dirty else {done(true);return}
        window.makeKeyAndOrderFront(nil)
        let a=NSAlert()
        a.messageText="要保存对「"+name+"」的更改吗？"
        a.informativeText="选择「不保存」将丢弃本次未保存的更改和恢复草稿。"
        a.addButton(withTitle:"保存")
        a.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        a.addButton(withTitle:"不保存").hasDestructiveAction=true
        a.beginSheetModal(for:window){[weak self] response in
            guard let self=self else {done(false);return}
            switch response {
            case .alertFirstButtonReturn: self.save(asNew:false,done:done)
            case .alertThirdButtonReturn: self.clearDraft();self.dirty=false;done(true)
            default:done(false)
            }
        }
    }
    func readOutput(_ kind:String, completion:@escaping (Result<String,Error>)->Void){
        guard ready else {completion(.failure(DeskError("请等待画稿加载完成。")));return}
        let js="try { return {value:await desk.output(kind)} } catch (e) { return {failure:String(e.message || e)} }"
        web.callAsyncJavaScript(js,arguments:["kind":kind],in:nil,in:.page){result in
            completion(result.flatMap { answer in
                let dict=answer as? [String:String]
                if let value=dict?["value"] {return .success(value)}
                return .failure(DeskError(dict?["failure"] ?? "无法读取画稿。"))
            })
        }
    }
    func choose(_ ext:String, done:@escaping (URL?)->Void){
        let panel=NSSavePanel()
        panel.allowedContentTypes=[UTType(filenameExtension:ext) ?? UTType(importedAs:"com.sketchdesk.excalidraw")]
        panel.canCreateDirectories=true
        panel.isExtensionHidden=false
        panel.nameFieldStringValue=name+"."+ext
        panel.prompt = ext=="excalidraw" ? "保存" : "导出"
        if let url=url {panel.directoryURL=url.deletingLastPathComponent()}
        panel.beginSheetModal(for:window){response in done(response == .OK ? panel.url : nil)}
    }
    func save(asNew:Bool,done:@escaping (Bool)->Void={_ in}){
        guard ready else {done(false);return}
        let commit: (URL?)->Void = { [weak self] dest in
            guard let self=self, let dest=dest else {done(false);return}
            if self.owner.boards.contains(where:{$0 !== self && $0.url?.standardizedFileURL == dest.standardizedFileURL}){
                self.alert("该文件已在另一个窗口打开","请选择其他文件名。");done(false);return
            }
            let before=self.revision
            self.readOutput("file"){result in
                do {
                    let text=try result.get()
                    try Storage.validate(text)
                    try Data(text.utf8).write(to:dest,options:.atomic)
                    self.date=try? dest.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate
                    self.url=dest;self.initial=text;self.window.representedURL=dest;self.window.title=self.name
                    NSDocumentController.shared.noteNewRecentDocumentURL(dest)
                    if before==self.revision {self.dirty=false;self.clearDraft()}
                    self.toast("已保存到 "+dest.lastPathComponent);done(!self.dirty)
                } catch {self.alert("保存失败",error.localizedDescription);done(false)}
            }
        }
        if asNew || url==nil {choose("excalidraw",done:commit)}
        else if let file=url, let date=date, date != (try? file.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) {
            let a=NSAlert();a.messageText="原文件在其他位置发生了更改"
            a.informativeText="请另存一份，避免覆盖外部更改。"
            a.addButton(withTitle:"另存为…");a.addButton(withTitle:"取消")
            a.beginSheetModal(for:window){r in if r == .alertFirstButtonReturn {self.choose("excalidraw",done:commit)} else {done(false)}}
        } else {commit(url)}
    }
    func export(_ action:String){
        guard !exporting else {toast("正在处理，请稍候…");return}
        exporting=true
        let kind = ["link":"link","shareFile":"file","svg":"svg"][action] ?? "png"
        readOutput(kind){[weak self] result in
            guard let self=self else {return}
            self.exporting=false
            do{
                let raw=try result.get()
                let data:Data
                if kind=="png" || kind=="link" {
                    guard let decoded=Data(base64Encoded:raw),!decoded.isEmpty else {throw DeskError("导出失败，请重试。")}
                    data=decoded
                }else {data=Data(raw.utf8)}
                switch action{
                case "copy":
                    let pb=NSPasteboard.general
                    pb.clearContents()
                    if pb.setData(data,forType:.png) {self.toast("图片已复制，可以直接粘贴")}
                    else {throw DeskError("系统剪贴板不可用。")}
                case "shareFile","sharePNG":
                    let file=try Storage.temporary(data,name:self.name+(kind=="file" ? ".excalidraw" : ".png"))
                    self.shareFile(file)
                case "link": self.confirmUpload(try Snapshot(compressed:data))
                default:
                    self.choose(kind){file in
                        guard let file=file else {return}
                        do {try data.write(to:file,options:.atomic);self.toast("已导出 "+file.lastPathComponent)}
                        catch {self.alert("导出失败",error.localizedDescription)}
                    }
                }
            }catch {self.alert("无法分享或导出",error.localizedDescription)}
        }
    }
    private func confirmUpload(_ snapshot:Snapshot){
        let a=NSAlert()
        a.messageText="创建 Excalidraw 分享链接？"
        a.informativeText="将整张画稿的加密副本上传至 json.excalidraw.com。任何持有完整链接的人都可以打开和复制此快照。后续编辑不会自动同步，应用内无法撤销链接。"
        a.addButton(withTitle:"上传并复制链接")
        a.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        a.beginSheetModal(for:window){ [weak self] response in
            guard response == .alertFirstButtonReturn,let self=self else {return}
            self.exporting=true;self.toast("正在创建分享链接…")
            snapshot.upload{[weak self] result in
                guard let self=self else {return}
                self.exporting=false
                switch result {
                case .success(let link):
                    let pb=NSPasteboard.general;pb.clearContents()
                    if pb.setString(link,forType:.string) {self.toast("分享链接已复制")}
                    else {self.alert("请手动复制链接",link)}
                case .failure(let error):self.alert("创建链接失败",error.localizedDescription+"\n也可以直接分享 PNG 或可编辑文件。")
                }
            }
        }
    }
}
