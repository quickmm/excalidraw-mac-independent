import SwiftUI
import Cocoa

// An NSTextView keeps standard selection, paste, dictation, and the macOS input
// method's marked text. Return confirms an IME candidate before it can send.
final class ChatEditor: NSTextView {
    weak var chat: FlowPanel?
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }
    var placeholder = "" {
        didSet {
            guard placeholder != oldValue else { return }
            setAccessibilityPlaceholderValue(placeholder)
            needsDisplay = true
        }
    }

    // AppKit displays marked text before it notifies the draft binding. Draw
    // the hint on the same surface, using the actual contents at paint time.
    var showsPlaceholder: Bool {
        !placeholder.isEmpty && string.isEmpty && !hasMarkedText()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard showsPlaceholder else { return }
        var origin=textContainerOrigin
        origin.x += textContainer?.lineFragmentPadding ?? 0
        (placeholder as NSString).draw(at:origin,withAttributes:[
            .font:font ?? NSFont.systemFont(ofSize:14), .foregroundColor:NSColor.secondaryLabelColor
        ])
    }

    // Invalidate the full hint, including the portion beyond the first glyph.
    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string,selectedRange:selectedRange,replacementRange:replacementRange)
        needsDisplay = true
    }

    override func unmarkText() {
        super.unmarkText()
        needsDisplay = true
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.keyCode == 36 || event.keyCode == 76 {
                if event.modifierFlags.intersection([.shift,.option,.control]).isEmpty {
                    chat?.send()
                } else { insertNewline(nil) }
                return
            }
            if event.keyCode == 53 {
                if chat?.busy == true { chat?.stop() } else { chat?.dismiss() }
                return
            }
        }
        super.keyDown(with:event)
    }
}

struct FlowInputView: NSViewRepresentable {
    @ObservedObject var chat: FlowPanel
    @Binding var height: CGFloat

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        weak var chat: FlowPanel?
        var height: Binding<CGFloat>
        init(_ chat: FlowPanel, _ height: Binding<CGFloat>) {
            self.chat=chat
            self.height=height
        }
        func textDidChange(_ notification: Notification) {
            guard let tv=notification.object as? NSTextView else { return }
            if chat?.draft != tv.string { chat?.draft = tv.string }
            measure(tv)
        }
        func measure(_ tv: NSTextView) {
            guard let layout=tv.layoutManager, let container=tv.textContainer else { return }
            layout.ensureLayout(for:container)
            let next = max(54,min(124,ceil(layout.usedRect(for:container).height)+10))
            if next != height.wrappedValue {
                DispatchQueue.main.async { [weak self] in self?.height.wrappedValue=next }
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(chat,$height) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll=NSScrollView(frame:NSRect(x:0,y:0,width:290,height:54))
        scroll.drawsBackground=false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller=true
        scroll.autohidesScrollers=true
        let tv=ChatEditor(frame:NSRect(origin:.zero,size:scroll.contentSize))
        tv.chat=chat
        tv.font = .systemFont(ofSize:14)
        tv.textColor = .labelColor
        tv.insertionPointColor = .controlAccentColor
        tv.textContainerInset = NSSize(width:0,height:4)
        tv.textContainer?.lineFragmentPadding=2
        tv.minSize = .init(width:0,height:48)
        tv.maxSize = .init(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        tv.isHorizontallyResizable=false
        tv.isVerticallyResizable=true
        tv.autoresizingMask = .width
        tv.textContainer?.widthTracksTextView=true
        tv.textContainer?.containerSize = NSSize(width:scroll.contentSize.width,height:CGFloat.greatestFiniteMagnitude)
        tv.drawsBackground=false
        tv.isRichText=false
        tv.importsGraphics=false
        tv.allowsUndo=true
        tv.isAutomaticTextReplacementEnabled=false
        tv.isAutomaticQuoteSubstitutionEnabled=false
        tv.isAutomaticDashSubstitutionEnabled=false
        tv.isAutomaticSpellingCorrectionEnabled=false
        tv.delegate=context.coordinator
        tv.setAccessibilityLabel("给 AI 发送消息")
        scroll.documentView=tv
        chat.editor=tv
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        guard let tv=scroll.documentView as? ChatEditor else { return }
        tv.placeholder = chat.target == nil ? "描述想画的流程…" : "告诉我接下来怎么改…"
        if !tv.hasMarkedText(),tv.string != chat.draft {
            tv.string=chat.draft
            tv.needsDisplay=true
            tv.setSelectedRange(NSRange(location:tv.string.utf16.count,length:0))
            tv.undoManager?.removeAllActions()
            tv.scrollRangeToVisible(tv.selectedRange())
        }
        context.coordinator.measure(tv)
    }
}
