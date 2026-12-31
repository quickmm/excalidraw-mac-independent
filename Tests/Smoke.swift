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
                try must((try await inspect("return document.querySelectorAll('.flow-action').length") as? Int ?? 0) >= 1,"No flow action")
                let graph = """
                {"title":"请假审批","nodes":[
                    {"id":"n1","label":"员工提交申请","type":"start"},
                    {"id":"n2","label":"主管审批","type":"process"},
                    {"id":"n3","label":"审批通过？","type":"decision"},
                    {"id":"n4","label":"退回修改","type":"process"},
                    {"id":"n5","label":"人事备案","type":"process"},
                    {"id":"n6","label":"通知员工","type":"end"}],
                  "edges":[{"from":"n1","to":"n2","label":""},{"from":"n2","to":"n3","label":""},
                    {"from":"n3","to":"n4","label":"否"},{"from":"n4","to":"n1","label":"重新提交"},
                    {"from":"n3","to":"n5","label":"是"},{"from":"n5","to":"n6","label":""}]}
                """
                let _ = try await inspect("document.querySelector('.desk-start .flow-action').click()")
                try await Task.sleep(nanoseconds:450_000_000)
                guard let form=doc.flowPanel, let screen=form.sheet.contentView else { throw DeskError("Missing native flow sheet") }
                if let rep = screen.bitmapImageRepForCachingDisplay(in:screen.bounds) {
                    screen.cacheDisplay(in:screen.bounds,to:rep)
                    try rep.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:"build/flow-panel.png"))
                }
                form.descriptionInput.string="模拟的测试请求"
                form.descriptionInput.didChangeText()
                form.generate()
                try must(form.testStatus.contains("API Key"),"Missing key must not start a network operation")
                form.secret.stringValue="offline-fixture"
                form.providers.selectItem(at:1)
                form.providers.sendAction(form.providers.action,to:form.providers.target)
                try must(form.secret.stringValue.isEmpty && form.model.placeholderString==FlowProvider.deepSeek.defaultModel,"Provider key isolation")
                form.secret.stringValue="offline-fixture"
                form.testGenerate = { _,_,_,_ in
                    try await Task.sleep(nanoseconds:5_000_000_000)
                    return graph
                }
                form.generate()
                form.cancelClicked()
                try await Task.sleep(nanoseconds:100_000_000)
                try must(form.testStatus.contains("已停止") && !doc.dirty,"Canceled operation modified the scene")
                form.testGenerate = { provider,key,_,prompt in
                    guard provider == .deepSeek, key == "offline-fixture", prompt == "模拟的测试请求" else {throw DeskError("Wrong simulated input")}
                    return graph
                }
                form.direction.selectedSegment=0
                form.generate()
                for _ in 0..<80 where doc.flowPanel != nil {try await Task.sleep(nanoseconds:50_000_000)}
                try must(doc.flowPanel == nil, "Generation failed: " + form.testStatus)
                try await Task.sleep(nanoseconds:800_000_000)
                try await snapshot("flow-vertical")
                let flowRaw = try await output("file")
                let flowDoc = try JSONSerialization.jsonObject(with:Data(flowRaw.utf8)) as! [String:Any]
                let nodes = flowDoc["elements"] as! [[String:Any]]
                let arrows = nodes.filter{$0["type"] as? String == "arrow"}
                try must(arrows.count == 6 && arrows.allSatisfy{$0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any]},"Missing native bindings")
                try must(nodes.contains{$0["type"] as? String == "diamond"} && flowRaw.contains("人事备案"),"Missing shapes")
                try must(doc.dirty && !flowRaw.contains("offline-fixture") && !flowRaw.contains("模拟的测试请求"),"Invalid scene or leaked credentials")
                try must(try FlowKeyStore.read("deepSeek")=="offline-fixture","Simulated key not saved")
                try FlowKeyStore.remove("deepSeek")
                let flowPNG = try await output("png")
                try Data(base64Encoded:flowPNG)?.write(to:URL(fileURLWithPath:"build/flow-export.png"))
                let result = try await inspect("return await desk.addFlow("+String(data:try JSONSerialization.data(withJSONObject:[graph]),encoding:.utf8)!+"[0], 'LR')")
                try must(result as? Int == 6,"Bad horizontal graph")
                try await Task.sleep(nanoseconds:500_000_000)
                try await snapshot("flow-horizontal")
                let second = try JSONSerialization.jsonObject(with:Data((try await output("file")).utf8)) as! [String:Any]
                let both = second["elements"] as! [[String:Any]]
                try must(both.count == 2*nodes.count && Set(both.compactMap{$0["id"] as? String}).count == both.count,"Flow insertion overwrote existing content")
                for count in [nodes.count,0] {
                    perform("undo",board:doc)
                    try await Task.sleep(nanoseconds:250_000_000)
                    let undone = try JSONSerialization.jsonObject(with:Data((try await output("file")).utf8)) as! [String:Any]
                    try must((undone["elements"] as! [Any]).count == count,"One-click undo failed")
                }
                print("PASS: AI panel, cancel, provider switch, offline flow generation, export, two layouts, preserved content and undo")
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
                openInSecond(temp,doc)
            }catch { print("FAIL",error,error.localizedDescription);exit(1) }
        }
    }
    func openInSecond(_ file:URL,_ doc:Board){
        doc.window.close()
        open(file)
    }
}
