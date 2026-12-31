import Cocoa
import SwiftUI
import WebKit

extension Board {
    func showFlowPanel() {
        guard ready, window.attachedSheet == nil else { return }
        if flowPanel?.visible == true { flowPanel?.dismiss(); return }
        let panel = flowPanel ?? FlowPanel(board: self)
        flowPanel = panel
        panel.present()
    }
}

// Keep the web editor and chat on separate native surfaces. The editor can only
// request that the panel be shown. It cannot send a prompt or access an API key.
final class FlowWorkspace: NSView {
    private final class Handle: NSView {
        private var start: CGFloat = 0
        private var width: CGFloat = 0
        override func resetCursorRects() { addCursorRect(bounds,cursor:.resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            guard let host = superview as? FlowWorkspace else { return }
            start = event.locationInWindow.x
            width = host.sidebar?.frame.width ?? 0
            if event.clickCount == 2 { host.resize(to:380) }
        }
        override func mouseDragged(with event: NSEvent) {
            (superview as? FlowWorkspace)?.resize(to:width + start - event.locationInWindow.x)
        }
    }
    private let handle = Handle()
    private var editor: WKWebView?
    private var chatAppearance: NSAppearance?
    private(set) var sidebar: NSView?
    private var preferred: CGFloat = 380
    func install(_ web: WKWebView) {
        editor = web
        addSubview(web)
    }
    func show(_ panel: FlowPanel) {
        let host = NSHostingView(rootView:FlowChatView(chat:panel))
        host.sizingOptions = []
        host.appearance = chatAppearance
        sidebar = host
        addSubview(host)
        addSubview(handle)
        needsLayout = true
        layoutSubtreeIfNeeded()
        editor?.evaluateJavaScript("desk.setFlowOpen(true)")
    }
    func followTheme(dark: Bool) {
        chatAppearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        sidebar?.appearance = chatAppearance
    }
    func hide() {
        handle.removeFromSuperview()
        sidebar?.removeFromSuperview()
        sidebar = nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        editor?.evaluateJavaScript("desk.setFlowOpen(false)")
    }
    func resize(to width: CGFloat) {
        preferred = max(316,min(width.rounded(),min(560,bounds.width-480)))
        needsLayout = true
    }
    override func layout() {
        super.layout()
        let width = sidebar == nil ? 0 : max(316,min(preferred,bounds.width-480))
        let split = max(0,bounds.width-width)
        editor?.frame = NSRect(x:0,y:0,width:split,height:bounds.height)
        sidebar?.frame = NSRect(x:split,y:0,width:width,height:bounds.height)
        handle.frame = NSRect(x:split-3,y:0,width:7,height:bounds.height)
    }
}

struct FlowSnapshot: Decodable {
    let target: String
    let revision: String
    let graph: String
    let selection: [String]
    let title: String
    let count: Int
    let direction: String
}

struct CanvasResult: Decodable {
    let failure: String?
    let info: FlowSnapshot?
    let undo: String?
}

extension Board {
    func canvas(_ action: String, target: String, revision: String = "", graph: String = "",
                direction: String = "TB", commit: String = "") async throws -> CanvasResult {
        guard ready else { throw DeskError("请等待画布加载完成。") }
        let values = ["action":action, "target":target, "revision":revision, "raw":graph, "direction":direction, "commit":commit]
        let value: String = try await withCheckedThrowingContinuation { continuation in
            web.callAsyncJavaScript("return await desk.flow(action,target,revision,raw,direction,commit)",
                arguments:values,in:nil,in:.page) { result in
                if case .success(let answer) = result, let raw = answer as? String {
                    continuation.resume(returning:raw)
                } else {
                    continuation.resume(throwing:DeskError("画布暂时不可用，请稍后重试。"))
                }
            }
        }
        guard let result = try? JSONDecoder().decode(CanvasResult.self,from:Data(value.utf8)) else {
            throw DeskError("读取流程图失败，请检查所选图形。")
        }
        if let failure = result.failure { throw DeskError(failure) }
        return result
    }
}
