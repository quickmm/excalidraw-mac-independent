import Cocoa
import UniformTypeIdentifiers

final class SketchApp:NSObject,NSApplicationDelegate,NSMenuDelegate {
    @MainActor private lazy var updates = Updates()
    var boards:[Board]=[]
    var active:Board? { boards.first(where:{$0.window==NSApp.mainWindow}) ?? boards.last }
    private let recent=NSMenu(title:"打开最近的画稿")
    private var quitting=false
    func applicationWillFinishLaunching(_ notification:Notification){
        installMenu()
        do {try Storage.prepare()} catch {NSApp.presentError(error)}
    }
    func applicationDidFinishLaunching(_ notification:Notification){
        #if TESTING
        DispatchQueue.main.asyncAfter(deadline:.now()+90){print("Test timed out");exit(1)}
        #else
        if let files=try? Storage.fm.contentsOfDirectory(at:Storage.drafts,includingPropertiesForKeys:nil) {
            for file in files where file.pathExtension=="excalidraw" {
                if let raw=try? Storage.read(file){board(raw:raw,recovery:file)}
            }
        }
        #endif
        if boards.isEmpty {board()}
        #if !TESTING
        NSApp.activate(ignoringOtherApps:true)
        updates.start()
        #endif
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool{
        if boards.isEmpty {board()}
        return true
    }
    func application(_ sender:NSApplication,open urls:[URL]){
        for url in urls {open(url)}
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        if quitting {return .terminateLater}
        if boards.allSatisfy({!$0.dirty}) {return .terminateNow}
        quitting=true
        DispatchQueue.main.async {self.quitStep()}
        return .terminateLater
    }
    private func quitStep(){
        guard let doc=boards.first(where:{$0.dirty}) else {NSApp.reply(toApplicationShouldTerminate:true);return}
        if doc.window.attachedSheet != nil {quitting=false;NSApp.reply(toApplicationShouldTerminate:false);return}
        doc.confirmClose{ ok in
            if ok {doc.window.close();self.quitStep()}
            else {self.quitting=false;NSApp.reply(toApplicationShouldTerminate:false)}
        }
    }
    func board(url:URL?=nil,raw:String="",recovery:URL?=nil){
        boards.append(Board(owner:self,url:url,raw:raw,recovery:recovery))
    }
    func open(_ url:URL){
        if let existing=boards.first(where:{$0.url?.standardizedFileURL==url.standardizedFileURL}){
            existing.window.makeKeyAndOrderFront(nil);return
        }
        do {
            let raw=try Storage.read(url)
            board(url:url,raw:raw)
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }catch {NSApp.presentError(error)}
    }
    @MainActor func perform(_ action:String,board doc:Board?){
        switch action {
        case "new":board()
        case "open":
            let p=NSOpenPanel()
            p.allowsMultipleSelection=true
            p.allowedContentTypes=[UTType(filenameExtension:"excalidraw") ?? UTType(importedAs:"com.sketchdesk.excalidraw")]
            p.prompt="打开"
            p.begin {r in if r == .OK {p.urls.forEach(self.open)}}
        case "save","saveAs":doc?.save(asNew:action=="saveAs")
        case "aiFlow":doc?.showFlowPanel()
        case "undo","redo":
            if doc?.flowPanel?.handleUndo(redo:action=="redo") == true { return }
            if let sheet=doc?.window.attachedSheet {
                let manager = sheet.firstResponder?.undoManager
                if action=="redo" { manager?.redo() } else { manager?.undo() }
                return
            }
            doc?.web.callAsyncJavaScript("desk.undo(redo)",arguments:["redo":action=="redo"],in:nil,in:.page,completionHandler:nil)
        case "png","svg","shareFile","sharePNG","copy","link":doc?.export(action)
        case "distribute":
            if doc == nil {board()}
            active?.shareApplication()
        case "guide":
            if let url=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(url)}
        case "web":NSWorkspace.shared.open(URL(string:"https://excalidraw.com/")!)
        case "notices":
            if let url=Bundle.main.url(forResource:"Notices",withExtension:"txt"){NSWorkspace.shared.open(url)}
        case "about":
            let credits=NSAttributedString(string:"基于开源编辑器的独立 Mac 客户端，与 Excalidraw 官方无隶属关系\n画稿默认保存在本机",attributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor.secondaryLabelColor])
            NSApp.orderFrontStandardAboutPanel(options:[.credits:credits])
        default: break
        }
    }
    @MainActor @objc func clicked(_ item:NSMenuItem){
        if let url=item.representedObject as? URL {open(url)}
        else if let action=item.representedObject as? String { perform(action,board:active) }
    }
    func menuNeedsUpdate(_ menu:NSMenu){
        menu.removeAllItems()
        let urls=NSDocumentController.shared.recentDocumentURLs
        if urls.isEmpty { menu.addItem(withTitle:"暂无画稿",action:nil,keyEquivalent:"") }
        for url in urls {
            let item=menu.addItem(withTitle:url.lastPathComponent,action:#selector(clicked),keyEquivalent:"")
            item.representedObject=url;item.target=self;item.toolTip=url.path
        }
        menu.addItem(.separator())
        let clear=menu.addItem(withTitle:"清除记录",action:#selector(NSDocumentController.clearRecentDocuments(_:)),keyEquivalent:"")
        clear.target=NSDocumentController.shared
    }
    @MainActor private func installMenu(){
        let bar=NSMenu()
        func add(_ name:String)->NSMenu {
            let entry=NSMenuItem();let menu=NSMenu(title:name)
            entry.submenu=menu;bar.addItem(entry);return menu
        }
        func item(_ menu:NSMenu,_ title:String,_ action:String,_ key:String="",_ flags:NSEvent.ModifierFlags = .command){
            let standard=action.hasSuffix(":")
            let button=menu.addItem(withTitle:title,action:standard ? NSSelectorFromString(action) : #selector(clicked),keyEquivalent:key)
            if !standard {button.target=self;button.representedObject=action}
            button.keyEquivalentModifierMask=flags
        }
        let app=add("Excalidraw")
        item(app,"关于 Excalidraw","about")
        updates.addMenuItems(to:app)
        item(app,"开源许可与致谢","notices")
        app.addItem(.separator())
        item(app,"隐藏 Excalidraw","hide:","h")
        item(app,"隐藏其他应用","hideOtherApplications:","h",[.command,.option])
        item(app,"全部显示","unhideAllApplications:")
        app.addItem(.separator())
        item(app,"退出 Excalidraw","terminate:","q")
        let file=add("文件")
        item(file,"新建画稿","new","n");item(file,"打开…","open","o")
        item(file,"显示或隐藏 AI 流程图对话","aiFlow","f",[.command,.shift])
        let recentItem=NSMenuItem()
        recent.delegate=self;recentItem.submenu=recent;file.addItem(recentItem)
        file.addItem(.separator())
        item(file,"关闭窗口","performClose:","w")
        item(file,"保存","save","s");item(file,"另存为…","saveAs","s",[.command,.shift])
        file.addItem(.separator())
        item(file,"导出 PNG 图片…","png","e",[.command,.shift])
        item(file,"导出 SVG 矢量图…","svg")
        let edit=add("编辑")
        item(edit,"撤销","undo","z");item(edit,"重做","redo","z",[.command,.shift])
        edit.addItem(.separator())
        for (title,selector,key) in [("剪切","cut:","x"),("拷贝","copy:","c"),("粘贴","paste:","v"),("全选","selectAll:","a")] {
            item(edit,title,selector,key)
        }
        let share=add("分享")
        item(share,"复制为图片","copy","c",[.command,.shift])
        item(share,"创建分享链接…","link")
        share.addItem(.separator());item(share,"分享 PNG 图片…","sharePNG");item(share,"分享可编辑文件…","shareFile")
        share.addItem(.separator());item(share,"分享 Excalidraw 应用…","distribute")
        let window=add("窗口")
        item(window,"最小化","performMiniaturize:","m");item(window,"缩放","performZoom:")
        item(window,"进入全屏幕","toggleFullScreen:","f",[.command,.control])
        window.addItem(.separator());item(window,"前置全部窗口","arrangeInFront:")
        NSApp.windowsMenu=window
        let help=add("帮助")
        item(help,"使用与分享说明","guide")
        item(help,"在浏览器中打开 Excalidraw","web");item(help,"开源许可与致谢","notices")
        NSApp.mainMenu=bar
    }
}
let app=NSApplication.shared
let delegate=SketchApp()
#if TESTING
app.setActivationPolicy(.accessory)
#else
app.setActivationPolicy(.regular)
#endif
app.delegate=delegate
app.run()
