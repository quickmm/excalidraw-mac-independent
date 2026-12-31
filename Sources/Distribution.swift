import Cocoa

enum Distribution {
    static func makeArchive() throws -> URL {
        let fm=FileManager.default
        let folder=Storage.shares.appendingPathComponent(UUID().uuidString)
        let stage=folder.appendingPathComponent("Package")
        try fm.createDirectory(at:stage,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:stage)}
        let bundle=Bundle.main.bundleURL
        let guide=Bundle.main.resourceURL!.appendingPathComponent("Guide.txt")
        guard bundle.pathExtension == "app", fm.fileExists(atPath:guide.path) else {throw DeskError("未找到完整的应用包。")}
        try fm.copyItem(at:bundle,to:stage.appendingPathComponent("Excalidraw.app"))
        try fm.copyItem(at:guide,to:stage.appendingPathComponent("使用说明.txt"))
        // Reject modified bundles before redistributing them.
        try run("/usr/bin/codesign",["--verify","--strict","--deep",stage.appendingPathComponent("Excalidraw.app").path])
        let archive=folder.appendingPathComponent("Excalidraw-Mac.zip")
        try run("/usr/bin/ditto",["-c","-k","--norsrc",stage.path,archive.path])
        return archive
    }
    private static func run(_ executable:String,_ args:[String])throws{
        let task=Process()
        task.executableURL=URL(fileURLWithPath:executable)
        task.arguments=args
        try task.run()
        task.waitUntilExit()
        if task.terminationStatus != 0 {throw DeskError("应用完整性检查或打包失败。请使用原始 ZIP 文件。")}
    }
}

extension Board {
    func shareApplication(){
        guard !exporting else {toast("正在处理，请稍候…");return}
        let panel=NSAlert()
        panel.messageText="分享 Excalidraw 应用"
        panel.informativeText="生成包含独立 Mac 客户端和使用说明的 ZIP 文件。你的画稿、恢复草稿和素材库都保留在本机。"
        panel.addButton(withTitle:"通过系统分享…")
        panel.addButton(withTitle:"保存 ZIP…")
        panel.addButton(withTitle:"取消").keyEquivalent="\u{1b}"
        panel.beginSheetModal(for:window){[weak self] response in
            guard let self=self, response == .alertFirstButtonReturn || response == .alertSecondButtonReturn else {return}
            self.exporting=true
            self.toast("正在打包 Excalidraw…")
            DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                let result=Result{try Distribution.makeArchive()}
                DispatchQueue.main.async { [weak self] in
                    guard let self=self else {return}
                    self.exporting=false
                    switch result {
                    case .failure(let error):self.alert("无法制作分发包",error.localizedDescription)
                    case .success(let zip):
                        if response == .alertFirstButtonReturn { self.shareFile(zip) }
                        else {
                            let p=NSSavePanel()
                            p.allowedContentTypes=[.zip]
                            p.nameFieldStringValue=zip.lastPathComponent
                            p.beginSheetModal(for:self.window){ r in
                                guard r == .OK,let target=p.url else {return}
                                do {try Data(contentsOf:zip,options:.mappedIfSafe).write(to:target,options:.atomic)
                                    self.toast("已保存 "+target.lastPathComponent)}
                                catch {self.alert("保存失败",error.localizedDescription)}
                            }
                        }
                    }
                }
            }
        }
    }
    func shareFile(_ file:URL) {
        let chooser=NSSharingServicePicker(items:[file])
        picker=chooser
        let bounds=web.bounds
        chooser.show(relativeTo:NSRect(x:bounds.width-172,y:web.isFlipped ? 16 : bounds.height-50,width:80,height:36),
                     of:web,preferredEdge:web.isFlipped ? .maxY : .minY)
    }
}
