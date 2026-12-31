import Cocoa
import WebKit
extension SketchApp {
    func check(_ doc:Board) {
        Task { @MainActor in
            func snapshot(_ name:String) async throws {
                let img=try await doc.web.takeSnapshot(configuration:nil)
                guard let data=img.tiffRepresentation,let png=NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) else {throw DeskError("No screenshot")}
                try png.write(to:URL(fileURLWithPath:"build/"+name+".png"))
            }
            @MainActor func inspect(_ js:String) async throws->Any? {
                try await withCheckedThrowingContinuation { cont in
                    doc.web.callAsyncJavaScript(js,arguments:[:],in:nil,in:.page){ r in
                        switch r {case .success(let a):cont.resume(returning:a)
                        case .failure(let e):cont.resume(throwing:e)}
                    }
                }
            }
            @MainActor func output(_ kind:String) async throws -> String {
                try await withCheckedThrowingContinuation { cont in doc.readOutput(kind){r in cont.resume(with:r)} }
            }
            func must(_ test:Bool,_ message:String)throws { if !test {throw DeskError(message)} }
            do {
                print("WebKit ready")
                try await Task.sleep(nanoseconds:500_000_000)
                if doc.url != nil {
                    try must(!doc.dirty,"Reopened doc marked as edited")
                    if doc.url?.lastPathComponent=="ChatReopen.excalidraw" {
                        try await FlowChatTests.reopen(doc)
                        openInSecond(Storage.root.appendingPathComponent("Example.excalidraw"),doc)
                        return
                    }
                    let roundTrip=try await output("file")
                    try must(roundTrip.contains("从灵感到发布"),"Reopen lost text")
                    print("PASS: file reopened in second window")
                    if doc.url?.lastPathComponent=="Example.excalidraw" {
                        var obj=try JSONSerialization.jsonObject(with:Data(roundTrip.utf8)) as! [String:Any]
                        var elements=obj["elements"] as! [[String:Any]]
                        let fileID="file00"
                        let encoded=try Data(contentsOf:URL(fileURLWithPath:"build/Excalidraw.iconset/icon_128x128.png")).base64EncodedString()
                        obj["files"]=[fileID:["id":fileID,"dataURL":"data:image/png;base64,"+encoded,"mimeType":"image/png","created":1700000000000] as [String:Any]]
                        elements.append(["type":"image","id":"image00","fileId":fileID,"x":325,"y":400,"width":120,"height":120,"status":"saved","scale":[1,1]])
                        obj["elements"]=elements
                        let imageFile=Storage.root.appendingPathComponent("WithImage.excalidraw")
                        try JSONSerialization.data(withJSONObject:obj).write(to:imageFile)
                        openInSecond(imageFile,doc);return
                    }
                    try must(roundTrip.contains("data:image/png") && roundTrip.contains("file00"),"Image lost")
                    try await snapshot("withImage")
                    let svgImage=try await output("svg")
                    try must(svgImage.contains("data:image/png"),"Image missing in SVG")
                    do { _ = try await output("link");throw DeskError("Incomplete share allowed") }
                    catch {try must(error.localizedDescription.contains("包含图片"),"Image share warning missing")}
                    print("PASS: embedded image import, save, SVG, link guard")
                    let archive=try await Task.detached {try Distribution.makeArchive()}.value
                    try Data(contentsOf:archive).write(to:URL(fileURLWithPath:"build/self-share-test.zip"))
                    try Storage.fm.removeItem(at:archive.deletingLastPathComponent())
                    print("PASS: signed app archive generated")
                    try Storage.fm.removeItem(at:Storage.root)
                    exit(0)
                }
                try await snapshot("welcome")
                print("canvas count",try await inspect("return document.querySelectorAll('canvas').length") ?? 0)
                try must(!doc.dirty,"Initial doc marked as edited")
                try FlowKeyStoreTests.run()
                try await FlowChatTests.run(doc)
                let _ = try await inspect("desk.sample()")
                try await Task.sleep(nanoseconds:1_500_000_000)
                try await snapshot("example")
                let raw=try await output("file")
                try Storage.validate(raw)
                try must(raw.contains("从灵感到发布") && raw.contains("arrow"),"Missing sample")
                try must(doc.dirty,"Editing didn't set document dirty")
                let backup=try Storage.read(doc.draft)
                try must(backup.contains("记录想法"),"Missing backup")
                let fonts=try await inspect("return [...document.fonts].filter(f=>f.status!=='unloaded').map(f=>[f.family,f.status])")
                try must(String(describing:fonts).contains("Xiaolai") && !String(describing:fonts).contains("error"),"Failed to load fonts")
                let _ = try await inspect("document.querySelector('.desk-action').click()")
                try await Task.sleep(nanoseconds:300_000_000)
                try await snapshot("share")
                let count=try await inspect("return document.querySelectorAll('.desk-pop button').length") as? Int
                try must(count==6,"Missing share actions")
                let _ = try await inspect("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))")
                let png=try await output("png")
                guard let data=Data(base64Encoded:png),let image=NSImage(data:data) else {throw DeskError("No PNG")}
                print("PNG size",image.size)
                try data.write(to:URL(fileURLWithPath:"build/test.png"))
                let svg=try await output("svg")
                try must(svg.contains("<svg") && svg.contains("分享成果"),"Unexpected SVG")
                try Data(svg.utf8).write(to:URL(fileURLWithPath:"build/test.svg"))
                let zipped=try await output("link")
                let snap=try Snapshot(compressed:Data(base64Encoded:zipped)!)
                let link=try snap.link(response:Data(#"{"id":"simulation"}"#.utf8))
                let fixture=["bytes":snap.body.base64EncodedString(),"url":link]
                try JSONSerialization.data(withJSONObject:fixture).write(to:URL(fileURLWithPath:"build/share-test.json"))
                perform("undo",board:doc)
                try await Task.sleep(nanoseconds:250_000_000)
                let undone=try await output("file")
                try must(!undone.contains("从灵感到发布"),"Undo did not remove sample")
                perform("redo",board:doc)
                try await Task.sleep(nanoseconds:250_000_000)
                let redone=try await output("file")
                try must(redone.contains("从灵感到发布"),"Redo did not restore sample")
                print("PASS: undo and redo via native menu actions")
                let temp = Storage.root.appendingPathComponent("Example.excalidraw")
                doc.url=temp
                let saved=await withCheckedContinuation { cont in doc.save(asNew:false){ok in cont.resume(returning:ok)}}
                try must(saved && !doc.dirty && !Storage.fm.fileExists(atPath:doc.draft.path),"Save failed")
                print("PASS: draw, draft, share menu, PNG, SVG, encrypted snapshot, save")
                let reopened=Storage.root.appendingPathComponent("ChatReopen.excalidraw")
                try Data(contentsOf:URL(fileURLWithPath:"build/flow-example.excalidraw")).write(to:reopened)
                openInSecond(reopened,doc)
            }catch { print("FAIL",error,error.localizedDescription);exit(1) }
        }
    }
    func openInSecond(_ file:URL,_ doc:Board){
        doc.window.close()
        open(file)
    }
}
