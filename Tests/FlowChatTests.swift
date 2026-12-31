import Cocoa
import WebKit

@MainActor
enum FlowChatTests {
    static let first = """
    {"title":"请假审批","nodes":[
        {"id":"n1","label":"员工提交申请","type":"start"},
        {"id":"n2","label":"主管审批","type":"process"},
        {"id":"n5","label":"人事备案","type":"process"},
        {"id":"n6","label":"通知员工","type":"end"}],
      "edges":[{"from":"n1","to":"n2","label":""},{"from":"n2","to":"n5","label":""},
        {"from":"n5","to":"n6","label":""}]}
    """
    static let revised = """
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

    static func run(_ doc: Board) async throws {
        func must(_ test:Bool,_ message:String)throws { if !test {throw DeskError(message)} }
        func pause(_ ms:UInt64 = 200) async throws { try await Task.sleep(nanoseconds:ms*1_000_000) }
        @MainActor func js(_ script:String) async throws -> Any? {
            try await withCheckedThrowingContinuation { cont in
                doc.web.callAsyncJavaScript(script,arguments:[:],in:nil,in:.page) { r in
                    switch r { case .success(let a):cont.resume(returning:a)
                    case .failure(let e):cont.resume(throwing:e) }
                }
            }
        }
        @MainActor func file() async throws -> String {
            guard let raw=try await js("return await desk.output('file')") as? String else {throw DeskError("Missing scene")}
            return raw
        }
        @MainActor func elements() async throws -> [[String:Any]] {
            let raw=try await file()
            let obj=try JSONSerialization.jsonObject(with:Data(raw.utf8)) as! [String:Any]
            return obj["elements"] as! [[String:Any]]
        }
        @MainActor func snapshot(_ name:String) async throws {
            try await pause(260)
            let web=try await doc.web.takeSnapshot(configuration:nil)
            if doc.workspace.sidebar==nil {
                guard let data=web.tiffRepresentation,
                      let png=NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) else {throw DeskError("Capture failed")}
                try png.write(to:URL(fileURLWithPath:"build/"+name+".png"))
                return
            }
            guard let view=doc.workspace.sidebar,
                  let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else { throw DeskError("Missing sidebar image") }
            view.cacheDisplay(in:view.bounds,to:rep)
            let pixelSize=doc.workspace.bounds.size
            let combined=NSImage(size:pixelSize)
            combined.lockFocus()
            web.draw(in:doc.web.frame)
            NSImage(cgImage:rep.cgImage!,size:view.bounds.size).draw(in:view.frame)
            combined.unlockFocus()
            guard let data=combined.tiffRepresentation,
                  let png=NSBitmapImageRep(data:data)?.representation(using:.png,properties:[:]) else {throw DeskError("Capture failed")}
            try png.write(to:URL(fileURLWithPath:"build/"+name+".png"))
        }

        _ = try await js("(document.querySelector('.desk-start .flow-action') || document.querySelector('.desk-tools .flow-action')).click()")
        try await pause(500)
        guard let chat=doc.flowPanel, chat.visible, doc.window.attachedSheet==nil, let sidebar=doc.workspace.sidebar,
              let editor=chat.editor as? ChatEditor else {throw DeskError("Missing nonmodal right-hand chat")}
        try must(sidebar.frame.minX==doc.web.frame.maxX && sidebar.frame.width>=316 && doc.web.frame.width>=480,"Invalid split")
        try await snapshot("flow-welcome")
        guard let newline=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.shift,timestamp:0,
               windowNumber:doc.window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36),
              let enter=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
               windowNumber:doc.window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36)
              else {throw DeskError("Missing test events")}
        let implicit = NSRange(location:NSNotFound,length:0)
        @MainActor func mark(_ value:String) {
            editor.setMarkedText(value,selectedRange:NSRange(location:value.utf16.count,length:0),replacementRange:implicit)
        }
        try must(editor.showsPlaceholder && editor.placeholder.contains("描述想画"),"Initial hint missing")
        mark("d")
        try must(editor.hasMarkedText() && !editor.showsPlaceholder,"Hint overlapped first marked character")
        mark("d'd'd")
        try await snapshot("ime-composing")
        try must(editor.string=="d'd'd" && editor.hasMarkedText() && !editor.showsPlaceholder,"Hint overlapped Pinyin")
        chat.send()
        try must(!chat.settings && !chat.busy && chat.messages.isEmpty,"Sent uncommitted text")
        editor.insertText("当地的",replacementRange:editor.markedRange())
        try await pause(80)
        try must(!editor.hasMarkedText() && chat.draft=="当地的" && !editor.showsPlaceholder,"Candidate commit failed")
        try await snapshot("ime-committed")
        mark("tu")
        chat.send()
        try must(!chat.settings && chat.messages.isEmpty && !editor.showsPlaceholder,"Sent a partial message during composition")
        editor.insertText("图",replacementRange:editor.markedRange())
        try must(chat.draft=="当地的图","Second candidate overwrote committed text")
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        try await pause(80)
        try must(chat.draft.isEmpty && editor.showsPlaceholder,"Deleting content did not restore hint")
        mark("liu")
        editor.keyDown(with:enter)
        try must(!chat.settings && !chat.busy && chat.messages.isEmpty,"Return sent an unconfirmed candidate")
        if editor.hasMarkedText() { editor.unmarkText() }
        editor.selectAll(nil)
        editor.deleteBackward(nil)
        mark("hua")
        editor.insertText("",replacementRange:editor.markedRange())
        try await pause(80)
        try must(!editor.hasMarkedText() && editor.string.isEmpty && editor.showsPlaceholder,"Cancel did not restore hint")
        try await snapshot("ime-cleared")
        print("PASS: native IME first key, composition, Return, candidate commit, cancel, deletion and placeholder")
        editor.insertText("未发送的草稿",replacementRange:NSRange(location:0,length:0))
        editor.keyDown(with:newline)
        try must(chat.draft.contains("\n") && !chat.settings,"Shift-Return sent a message")
        editor.keyDown(with:enter)
        try must(chat.notice.contains("API Key") && chat.settings && !chat.busy,"Missing key guard")
        try await snapshot("flow-settings")
        @MainActor func waitForCheck() async throws {
            for _ in 0..<80 where chat.checking { try await pause(25) }
            try must(!chat.checking,"API check did not finish")
        }
        let unsent=chat.draft
        try must(chat.currentModel.id=="gpt-5.4-mini" && chat.effort == .off,"Missing default model")
        chat.testConnection()
        guard case .failed(let problem)=chat.connection,problem.contains("API Key") else { throw DeskError("Missing-key connection guard") }
        chat.editSecret("discarded-fixture")
        chat.testCatalog = { provider,key in
            try must(provider == .openAI && key=="discarded-fixture","Wrong provider or key in connection test")
            try await pause(100)
            return ["gpt-5.4-mini","gpt-5.4-nano","gpt-5.4","gpt-5.5","gpt-6.3-astra","gpt-4.1-mini"].map { FlowModel(provider,$0) }
        }
        chat.testConnection()
        try must(chat.checking,"Missing progress indicator")
        try await waitForCheck()
        try must(chat.connection.succeeded && chat.availableModels.count==6,"Missing live catalog")
        chat.showModels()
        try await snapshot("models-openai")
        chat.selectModel("gpt-6.3-astra")
        try must(!chat.currentModel.levels.contains(.off) && chat.effort == .medium,"Unsupported effort displayed")
        chat.selectEffort(.off)
        try must(chat.effort == .medium,"Accepted unsupported effort")
        chat.selectModel("gpt-5.4-mini")
        chat.selectEffort(.high)
        chat.testVerification = { model,key,effort in
            try must(model.id=="gpt-5.4-mini" && key=="discarded-fixture" && effort == .high,"Model check used the wrong choice")
            try await pause(100)
        }
        chat.testModel()
        try await waitForCheck()
        try must(chat.verification.succeeded && chat.connection.succeeded,"Model check did not succeed")
        try await snapshot("settings-openai")
        chat.selectEffort(.low)
        try must(chat.verification == .idle && chat.connection.succeeded,"Stale test after effort switch")
        chat.selectModel("custom-model")
        try must(chat.currentModel.levels == [.automatic] && chat.missingModel,"Manual model not available")
        chat.selectModel("gpt-5.4-mini")
        try must(chat.effort == .low,"Lost per-model preference")
        chat.editSecret("changed-fixture")
        try must(chat.catalog==nil && chat.connection == .idle && chat.verification == .idle,"Stale account results")
        chat.testCatalog = { provider,_ in
            try? await Task.sleep(nanoseconds:500_000_000)
            return [FlowModel(provider,"wrong-account")]
        }
        chat.testConnection()
        try await pause(50)
        chat.choose(.deepSeek)
        try await pause()
        try must(chat.secret.isEmpty && !chat.saved && chat.catalog==nil && !chat.checking,"Provider key isolation")
        try must(chat.currentModel.id=="deepseek-flash" && chat.currentModel.levels == [.off,.low,.high,.max],"DeepSeek presets")
        chat.choose(.openAI)
        try must(chat.model=="gpt-5.4-mini" && chat.effort == .low && chat.secret.isEmpty,"Lost provider preferences or retained a key")
        chat.choose(.deepSeek)
        chat.editSecret("offline-fixture")
        chat.testCatalog = { provider,key in
            try must(provider == .deepSeek && key=="offline-fixture","DeepSeek used wrong credentials")
            try await pause(90)
            return [FlowModel(provider,"deepseek-flash"), FlowModel(provider,"deepseek-v4-pro",advertised:["low","high","max"])]
        }
        chat.testConnection()
        try await waitForCheck()
        chat.showModels()
        try await snapshot("models-deepseek")
        chat.selectModel("deepseek-v4-pro")
        chat.selectEffort(.high)
        chat.testVerification = { _,_,_ in throw DeskError("模型权限不足") }
        chat.testModel()
        try await waitForCheck()
        try must(chat.verification == .failed("模型权限不足") && chat.connection.succeeded,"Model failure misreported")
        chat.testVerification = { model,key,level in
            try must(model.id=="deepseek-v4-pro" && model.provider == .deepSeek &&
                     level == .high && key=="offline-fixture","Wrong DeepSeek verification options")
            try await pause(100)
        }
        chat.testModel()
        try await waitForCheck()
        try must(chat.verification.succeeded && chat.draft==unsent && !doc.dirty && chat.messages.isEmpty,"Tests changed the conversation or drawing")
        try await snapshot("settings-deepseek")
        chat.finishSettings()
        try must(try FlowKeyStore.read("deepSeek")=="offline-fixture","Verified key not saved on completion")
        chat.configure()
        chat.testConnection()
        try await waitForCheck()
        try must(chat.connection.succeeded && chat.secret.isEmpty && chat.effort == .high,"Stored key or effort lost")
        chat.finishSettings()
        print("PASS: two provider lists, per-model effort, verified key reuse, stale check cancellation, separate model check and connection state")
        chat.testChat = { _,_,_,_ in
            try await Task.sleep(nanoseconds:5_000_000_000)
            return FlowAnswer(reply:"不应出现",graph:first)
        }
        chat.send()
        try await pause(100)
        chat.stop()
        try await pause()
        try must(chat.messages.last?.failed==true && !doc.dirty,"Stopped request modified scene")
        chat.newChat()
        try await pause()
        @MainActor func waitForReply(success:Bool=true) async throws {
            for _ in 0..<120 where chat.busy {try await pause(50)}
            try await pause(250)
            try must(!chat.busy,"Chat timeout, applying: \(chat.applying)")
            try must(chat.messages.last?.failed != success,"Chat failed: " + (chat.messages.last?.reply ?? chat.notice))
        }
        let request="画一张请假审批流程图，主管审批后由人事备案，再通知员工。"
        chat.testChat = { model,key,effort,context in
            try must(model.provider == .deepSeek && model.id=="deepseek-v4-pro" && effort == .high && key=="offline-fixture" && context.prompt==request,"Wrong first message")
            try must(context.graph==nil && context.history.isEmpty,"Unexpected graph for new chat")
            return FlowAnswer(reply:"已画好请假流程，从员工提交申请到收到通知，共四步。",graph:first)
        }
        chat.draft=request
        try await pause()
        guard let input=chat.editor else {throw DeskError("Missing composer after settings")}
        input.keyDown(with:enter)
        try await waitForReply()
        try must(chat.visible && chat.target?.count==4 && chat.draft.isEmpty && doc.dirty,"Missing first chart")
        try must(try FlowKeyStore.read("deepSeek")=="offline-fixture" && chat.secret.isEmpty,"Simulated key not saved")
        let initial=try await elements()
        let ref=chat.target!.target
        let firstIDs=Set(initial.compactMap{$0["id"] as? String})
        let change="补一个不通过的分支，让员工修改后重新提交。"
        chat.testChat = { _,_,_,context in
            try must(context.prompt==change && context.history.count==1 && context.history.first?.prompt==request,"Chat lost history")
            try must(context.graph?.contains("人事备案")==true && context.graph?.contains("退回修改")==false,"Wrong active graph")
            return FlowAnswer(reply:"加好了。审批通过就进入人事备案，不通过会退回给员工，修改后回到申请环节。",graph:revised)
        }
        chat.draft=change
        chat.send()
        try await waitForReply()
        try must(chat.target?.target==ref && chat.target?.count==6 && chat.messages.count==2,"Follow-up created a second chart")
        try await snapshot("flow-panel")
        _ = try await js("desk.testScene().updateScene({appState:{theme:'dark'}})")
        try await snapshot("flow-dark")
        try must(sidebar.effectiveAppearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua,"Chat did not follow dark canvas")
        guard let editBox=chat.editor as? ChatEditor else { throw DeskError("Missing edit composer") }
        try must(editBox.showsPlaceholder && editBox.placeholder.contains("接下来怎么改"),"Wrong hint while editing")
        editBox.setMarkedText("gai",selectedRange:NSRange(location:3,length:0),replacementRange:implicit)
        chat.refresh()
        try await snapshot("ime-dark")
        try must(!editBox.showsPlaceholder && editBox.hasMarkedText() && editBox.string=="gai","Refreshing the chart interrupted composition")
        editBox.insertText("",replacementRange:editBox.markedRange())
        try must(editBox.showsPlaceholder && chat.draft.isEmpty,"Cancelling edit composition lost hint")
        chat.configure()
        try await snapshot("settings-dark")
        chat.finishSettings()
        _ = try await js("desk.testScene().updateScene({appState:{theme:'light'}})")
        try await pause()
        let raw=try await file()
        let edited=try await elements()
        let arrows=edited.filter{$0["type"] as? String=="arrow"}
        try must(arrows.count==6 && arrows.allSatisfy{$0["startBinding"] is [String:Any] && $0["endBinding"] is [String:Any]},"Missing native bindings")
        try must(edited.contains{$0["type"] as? String=="diamond"} && raw.contains("退回修改"),"Missing branch")
        try must(firstIDs.intersection(Set(edited.compactMap{$0["id"] as? String})).count>=8,"Lost IDs on edit")
        try must(!raw.contains("offline-fixture") && !raw.contains(request) && !raw.contains(change) && !raw.contains("加好了"),"Leaked chat")
        try Data(raw.utf8).write(to:URL(fileURLWithPath:"build/flow-example.excalidraw"))
        let flowPNG=try await js("return await desk.output('png')") as! String
        try Data(base64Encoded:flowPNG)?.write(to:URL(fileURLWithPath:"build/flow-export.png"))
        try must(chat.undoID==chat.messages.last?.id.uuidString,"Missing edit undo control")
        // Cover a minimized or fully occluded WKWebView with suspended animation frames.
        _ = try await js("window.originalFrame=window.requestAnimationFrame;window.requestAnimationFrame=()=>0")
        chat.undoEdit()
        try await waitForReply()
        _ = try await js("window.requestAnimationFrame=window.originalFrame;delete window.originalFrame")
        try must(!(try await file()).contains("退回修改") && chat.target?.count==4,"Single-step undo failed")
        doc.owner.perform("redo",board:doc)
        try await pause(450)
        try must((try await file()).contains("退回修改"),"Chat edit redo failed")
        chat.dismiss()
        try await pause()
        try must(doc.workspace.sidebar==nil && doc.web.frame.width==doc.workspace.bounds.width,"Web view did not expand")
        // CI may start with a 922px-wide window. The no-pan fixture has to fit
        // in the narrowest split, including the node's full width at 200%.
        let fullSize=doc.workspace.bounds.size
        let safeCenter=min(450,max(480,Double(fullSize.width)-455)-200)
        @MainActor func zoomIntoStep(_ left:Double, _ zoom:Double = 2) async throws {
            _ = try await js("""
            const api=desk.testScene(),shape=api.getSceneElements().find(e=>e.customData?.deskFlow?.id==='n2');
            const zoom=\(zoom), scrollX=\(left)/zoom-shape.x-shape.width/2;
            const scrollY=(innerHeight/2)/zoom-shape.y-shape.height/2;
            api.updateScene({appState:{zoom:{value:zoom},scrollX,scrollY,selectedElementIds:{[shape.id]:true}},captureUpdate:'NEVER'});
            """)
            try await pause(200)
        }
        @MainActor func viewport() async throws -> [Double] {
            let raw = try await js("""
            const api=desk.testScene(),s=api.getAppState(),n=api.getSceneElements().find(e=>e.customData?.deskFlow?.id==='n2');
            return [s.zoom.value,s.scrollX,s.scrollY,Number(!!s.selectedElementIds[n.id]),
                    (n.x+n.width/2+s.scrollX)*s.zoom.value,(n.y+n.height/2+s.scrollY)*s.zoom.value,innerWidth,
                    (n.x+n.width+s.scrollX)*s.zoom.value];
            """)
            guard let numbers=raw as? [NSNumber],numbers.count==8 else { throw DeskError("No viewport") }
            return numbers.map(\.doubleValue)
        }
        @MainActor func clickAI() async throws {
            _ = try await js("[...document.querySelectorAll('.flow-action')].find(b=>b.getClientRects().length).click()")
            try await pause(460)
            try must(chat.visible,"AI button did not open the chat")
        }
        try await zoomIntoStep(safeCenter)
        let closeup=try await viewport()
        try await snapshot("zoom-local")
        try await clickAI()
        @MainActor func sameDetail(_ expected:[Double],_ reason:String) async throws {
            let now=try await viewport()
            try must(zip(expected.prefix(6),now).allSatisfy { abs($0-$1)<0.01 },
                     "\(reason), expected \(expected), saw \(now)")
        }
        try must(doc.flowPanel===chat && chat.messages.count==2 && chat.target?.target==ref,"Hide/reopen lost chat")
        try must(closeup[0]==2 && closeup[3]==1 && chat.target?.selection==["n2"],"Missing selected step")
        try must(closeup[7]<Double(doc.web.bounds.width),"Test step is not entirely inside the visible editor")
        try await sameDetail(closeup,"Opening chat moved the user's 200% close-up")
        try await snapshot("zoom-panel")
        chat.useSelection()
        try await pause(340)
        try await sameDetail(closeup,"Editing the selection refitted the diagram")
        doc.workspace.resize(to:455)
        try await pause(360)
        try await sameDetail(closeup,"Widening the chat reset the close-up")
        doc.workspace.resize(to:380)
        try await pause(350)
        try await sameDetail(closeup,"Narrowing the chat reset the close-up")
        chat.dismiss()
        try await pause(380)
        try await sameDetail(closeup,"Closing chat moved the canvas")
        // Reproduce the small-screen case separately. The node would be
        // covered, so assert a minimal horizontal reveal instead of zero pan.
        doc.window.setContentSize(NSSize(width:922,height:607))
        try await pause(350)
        try await zoomIntoStep(450,2)
        let right=try await viewport()
        try await clickAI()
        let adjusted=try await viewport()
        try must(right[7]>adjusted[6] && abs(adjusted[7]-(adjusted[6]-24))<0.5 &&
                 adjusted[0]==2 && adjusted[2]==right[2] && adjusted[3]==1 && adjusted[4]<adjusted[6] &&
                 adjusted[4]<right[4] && adjusted[5]==right[5],"Sidebar hid the selected node \(right) => \(adjusted)")
        try await snapshot("zoom-edge")
        chat.dismiss()
        try await pause(380)
        try await sameDetail(right,"Closing chat did not restore its own temporary pan")
        try await clickAI()
        try await zoomIntoStep(315,1.75)
        let moved=try await viewport()
        chat.dismiss()
        try await pause(350)
        try await sameDetail(moved,"Closing chat overrode manual pan or zoom")
        doc.window.setContentSize(fullSize)
        try await pause(350)
        doc.showFlowPanel()
        try await pause(460)
        try await sameDetail(moved,"Keyboard toggle reset manual zoom")
        chat.locate()
        try await pause(350)
        let located=try await viewport()
        try must(located[0]<moved[0] && located[3]==1,"Explicit title click no longer fits the diagram")
        try await zoomIntoStep(safeCenter)
        try await sameDetail(closeup,"Did not return to close-up")
        print("PASS: 200% zoom and pan preserved on AI click, selection, resize, close, reopen and manual pan; edge reveal and explicit fit")

        let rename = """
        const api=desk.testScene(),all=api.getSceneElementsIncludingDeleted();
        const label=all.find(e=>!e.isDeleted && e.text==='主管审批');
        const elements=all.map(e=>e!==label ? e : {...e,text:'经理审批',originalText:'经理审批',version:e.version+1,versionNonce:123456});
        api.updateScene({elements,appState:{selectedElementIds:{[label.containerId]:true}},captureUpdate:'IMMEDIATELY'});
        """
        _ = try await js(rename)
        try await pause(400)
        let manual=try await file()
        chat.testChat = { _,_,_,context in
            try must(context.graph?.contains("经理审批")==true && context.selection==["n2"],"Manual edits or selected node missing from context")
            return FlowAnswer(reply:"这里由经理确认是否同意请假。",graph:nil)
        }
        chat.draft="这一步是谁审批？先别改图。"
        chat.send()
        try await waitForReply()
        try must(try await file()==manual,"Question-only reply changed the scene")
        chat.testChat = { _,_,_,context in
            _ = try await js(rename.replacingOccurrences(of:"'主管审批'",with:"'经理审批'").replacingOccurrences(of:"'经理审批',originalText:'经理审批'",with:"'部门审批',originalText:'部门审批'").replacingOccurrences(of:"123456",with:"123457"))
            try await pause()
            return FlowAnswer(reply:"旧回复",graph:revised)
        }
        chat.draft="把这一步改成绿色。"
        chat.send()
        try await waitForReply(success:false)
        let untouched=try await file()
        try must(chat.messages.last?.reply.contains("重试")==true && untouched.contains("部门审批"),"Stale response overwrote a manual edit")
        chat.testChat = { _,_,_,context in
            try must(context.graph?.contains("部门审批")==true,"Retry did not refresh chart")
            let styled=revised.replacingOccurrences(of:"主管审批",with:"部门审批").replacingOccurrences(of:#""id":"n2""#,with:#""id":"n2","color":"green""#)
            return FlowAnswer(reply:"已把部门审批改成绿色。",graph:styled)
        }
        chat.retry()
        try await waitForReply()
        try await sameDetail(closeup,"AI color change reset the detail view or cleared the selected node")
        try await snapshot("zoom-edited")
        chat.undoEdit()
        try await waitForReply()
        try must(chat.messages.last?.undone==true,"Could not undo detail edit")
        try await sameDetail(closeup,"Undo refitted the local edit")
        doc.owner.perform("redo",board:doc)
        try await pause(400)
        try await sameDetail(closeup,"Redo refitted the local edit")
        let firstChart=try await elements()
        try must(firstChart.contains{($0["type"] as? String=="rectangle") && ($0["backgroundColor"] as? String=="#c3fae8")},"Color was not applied")
        let before=Set(firstChart.compactMap{$0["id"] as? String})
        let originalSize=doc.workspace.bounds.size
        doc.window.setContentSize(NSSize(width:820,height:510))
        try await pause()
        try must(doc.web.frame.width>=480 && doc.workspace.sidebar!.frame.width>=316,"Narrow window clipped")
        try await snapshot("flow-small")
        chat.configure()
        try await snapshot("settings-small")
        chat.finishSettings()
        let layout=try await js("""
        const api=desk.testScene(),s=api.getAppState();
        const tools=document.querySelector('.App-toolbar-container')?.getBoundingClientRect();
        return [innerWidth,innerHeight,s.width,s.height,tools?.left,tools?.right,!!document.querySelector('.excalidraw--mobile'),s.zoom.value];
        """)
        if let bounds=layout as? [NSNumber],bounds.count==8 {
            try must(bounds[0]==bounds[2] && bounds[4].doubleValue>=0 && bounds[5].doubleValue<=bounds[2].doubleValue && bounds[6].boolValue,
                     "Compact toolbar exceeds editor")
        } else {throw DeskError("Failed to measure compact toolbar")}
        doc.window.setContentSize(originalSize)
        try await pause()
        chat.newChat()
        chat.direction="LR"
        chat.testChat = { _,_,_,context in
            try must(context.history.isEmpty && context.graph==nil && context.direction=="LR","New conversation leaked old diagram")
            return FlowAnswer(reply:"已画好横向示例。",graph:first.replacingOccurrences(of:"请假审批",with:"独立示例"))
        }
        chat.draft="另外画一张横向的示例。"
        chat.send()
        try await waitForReply()
        let both=try await elements()
        let ids=Set(both.compactMap{$0["id"] as? String})
        try must(chat.target?.target != ref && ids.count==both.count && before.isSubset(of:ids) && both.count==firstChart.count+initial.count,"New chart clobbered the first one")
        try await snapshot("flow-horizontal")
        chat.undoEdit()
        try await waitForReply()
        try must(try await elements().count==firstChart.count,"Undo removed the wrong chart")
        _ = try await js("""
        const api=desk.testScene(),shape=api.getSceneElements().find(e=>e.type==='diamond');
        api.updateScene({appState:{selectedElementIds:{[shape.id]:true}}});
        """)
        chat.useSelection()
        try await pause(350)
        try must(chat.target?.target==ref && chat.messages.count==4,"Selecting an earlier chart did not restore its conversation")
        // A second chart is outside the context and must remain untouched while this chart grows.
        let neighbor=try await doc.canvas("apply",target:"",graph:first.replacingOccurrences(of:"请假审批",with:"私有的另一个主题"),
                                          direction:"TB",commit:UUID().uuidString)
        guard let other=neighbor.info else {throw DeskError("Missing second test chart")}
        try await pause()
        let placed=try await doc.canvas("inspect",target:other.target)
        chat.choose(.openAI)
        chat.editSecret("independent-mock")
        chat.remember=false
        chat.finishSettings()
        chat.testChat = { selected,key,_,context in
            try must(selected.provider == .openAI && key=="independent-mock" && context.history.isEmpty,"Provider history leaked between services")
            try must(context.graph?.contains("部门审批")==true && context.graph?.contains("另一个主题")==false,"Another chart was sent")
            return FlowAnswer(reply:"已调整为横向布局。",graph:context.graph,direction:"LR")
        }
        chat.draft="改成横向布局。"
        chat.send()
        try await waitForReply()
        let unchanged=try await doc.canvas("inspect",target:other.target)
        try must(chat.target?.target==ref && chat.direction=="LR","Wrong chart chosen or no axis change")
        try must(unchanged.info?.graph==placed.info?.graph,"Changed a neighbouring chart's graph")
        try must(unchanged.info?.revision==placed.info?.revision,"Changed a neighbouring chart's live elements")
        let separate=try await js("""
        const groups={};
        for(const e of desk.testScene().getSceneElements()) {
          const key=e.customData?.deskFlow?.chart;
          if (!key || e.type==='arrow') continue;
          const box=groups[key]??=[Infinity,Infinity,-Infinity,-Infinity];
          box[0]=Math.min(box[0],e.x); box[1]=Math.min(box[1],e.y);
          box[2]=Math.max(box[2],e.x+e.width); box[3]=Math.max(box[3],e.y+e.height);
        }
        const [a,b]=Object.values(groups);
        return a[2]<b[0] || b[2]<a[0] || a[3]<b[1] || b[3]<a[1];
        """)
        try must(separate as? Bool==true,"Layout overlapped a neighbouring chart")
        chat.dismiss()
        try FlowKeyStore.remove("deepSeek")
        _ = try await js("desk.testScene().resetScene()")
        try await pause(300)
        try must((try await elements()).isEmpty,"Fixture cleanup failed")
        print("PASS: nonmodal chat, keyboard, cancellation, two-turn update, editable bindings, undo, live selection, conflict, retry, privacy and split resize")
    }

    static func reopen(_ doc: Board) async throws {
        @MainActor func js(_ script:String) async throws -> Any? {
            try await withCheckedThrowingContinuation { cont in
                doc.web.callAsyncJavaScript(script,arguments:[:],in:nil,in:.page) { r in
                    switch r { case .success(let a):cont.resume(returning:a)
                    case .failure(let e):cont.resume(throwing:e) }
                }
            }
        }
        let readCamera="""
        const s=desk.testScene().getAppState();
        return JSON.stringify([s.zoom.value,s.scrollX,s.scrollY,s.selectedElementIds])
        """
        _ = try await js("""
        const api=desk.testScene(),node=api.getSceneElements().find(e=>e.customData?.deskFlow?.id==='n2');
        const centre=Math.min(410,Math.max(480,innerWidth-380)/2);
        api.updateScene({appState:{zoom:{value:2.25},scrollX:centre/2.25-node.x-node.width/2,
          scrollY:350/2.25-node.y-node.height/2,selectedElementIds:{[node.id]:true}},captureUpdate:'NEVER'});
        """)
        try await Task.sleep(nanoseconds:300_000_000)
        let localCamera=try await js(readCamera) as? String
        doc.showFlowPanel()
        try await Task.sleep(nanoseconds:600_000_000)
        guard let localCamera,localCamera.hasPrefix("[2.25,"),try await js(readCamera) as? String==localCamera else {
            throw DeskError("Opening chat for the first time reset zoom, scroll or selection")
        }
        guard let chat=doc.flowPanel,chat.messages.isEmpty,chat.target?.count==6,chat.target?.title=="请假审批",
              !doc.dirty else {throw DeskError("Reopen must restore the chart without a transcript or edits")}
        chat.newChat()
        // Version 1.2 diagrams had no metadata. Recreate one in this disposable window.
        _ = try await js("""
        const api=desk.testScene();
        const elements=api.getSceneElements().map(e=>({...e,customData:null,version:e.version+1,versionNonce:e.versionNonce+1}));
        const selectedElementIds=Object.fromEntries(elements.map(e=>[e.id,true]));
        api.updateScene({elements,appState:{selectedElementIds},captureUpdate:'IMMEDIATELY'});
        return true;
        """)
        chat.useSelection()
        try await Task.sleep(nanoseconds:500_000_000)
        guard chat.target?.target.hasPrefix("selection:")==true,chat.target?.count==6 else {
            throw DeskError("Legacy selection failure " + chat.notice)
        }
        chat.editSecret("offline-fixture")
        chat.remember=false
        chat.testChat = { provider,_,_,context in
            guard provider.provider == .openAI, context.graph?.contains("退回修改")==true, context.history.isEmpty else {
                throw DeskError("Missing legacy chart or leaked prior-window history")
            }
            return FlowAnswer(reply:"已去掉退回分支，保留四个步骤。",graph:first,direction:"LR")
        }
        chat.draft="去掉退回分支，改成横向。"
        chat.send()
        for _ in 0..<120 where chat.busy {try await Task.sleep(nanoseconds:50_000_000)}
        guard chat.target?.count==4, chat.direction=="LR",chat.target?.target.hasPrefix("selection:")==false,
              try FlowKeyStore.read("openAI")==nil else {throw DeskError("Legacy conversion failed " + (chat.messages.last?.reply ?? ""))}
        let valid=try await js("""
        const nodes=desk.testScene().getSceneElements();
        return nodes.filter(e=>e.type==='arrow').length===3 && !nodes.some(e=>e.type==='diamond');
        """)
        guard valid as? Bool==true else {throw DeskError("Deleted nodes remained visible")}
        chat.dismiss()
        doc.clearDraft()
        doc.dirty=false
        print("PASS: saved flow reopens in a new window, selected legacy chart edited in place, deletion and horizontal layout")
    }
}
