import Cocoa
#if canImport(Sparkle)
import Sparkle
#endif

// Only Sparkle installs packages. The separate registry request reads a stable
// editor version and never obtains executable code or a download URL.
@MainActor
final class Updates: NSObject {
    private enum Key {
        static let optedIn = "EditorCheckOptIn"
        static let lastSuccess = "EditorCheckLastSuccess"
        static let lastAttempt = "EditorCheckLastAttempt"
        static let lastNotified = "EditorCheckLastNotified"
    }
    private let defaults = UserDefaults.standard
    private static let editorHistory = URL(string:"https://github.com/excalidraw/excalidraw/releases")!
    private let check = NSMenuItem(title:"检查更新…",action:nil,keyEquivalent:"")
    private let editor = NSMenuItem(title:"检查编辑器版本…",action:nil,keyEquivalent:"")
    private let settings = NSMenuItem(title:"版本与更新设置…",action:nil,keyEquivalent:"")
    private var editorTimer: Timer?
    private var checking = false
    private var userRequested = false
    private var pendingVersion: String?
    private var started = false
    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif

    private static func info(_ key: String) -> String? {
        Bundle.main.object(forInfoDictionaryKey:key) as? String
    }
    private var editorVersion: String { Self.info("ExcalidrawEditorVersion") ?? "未知" }
    private var versions: String {
        let client = Self.info("CFBundleShortVersionString") ?? "未知"
        return "Mac 客户端 \(client)    ·    内置编辑器 \(editorVersion)"
    }
    private static func secureURL(_ key: String) -> URL? {
        guard let value = info(key), let url = URL(string:value), url.scheme == "https",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else {return nil}
        return url
    }
    private var releases: URL? {
        guard let url = Self.secureURL("ExcalidrawReleasesURL"), url.host == "github.com",
              url.path.range(of:"^/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/releases/?$",options:.regularExpression) != nil
        else { return nil }
        return url
    }
    private var hasFeed: Bool {
        #if canImport(Sparkle)
        return controller != nil
        #else
        return false
        #endif
    }
    private var feedStatus: String {
        if hasFeed { return "客户端通过签名更新源检查新版本。编辑器的新功能需要随客户端发布。" }
        return "本版本未连接客户端更新源，只能查询编辑器的正式版本。升级请使用新版 Mac 安装包。"
    }

    func addMenuItems(to menu: NSMenu) {
        check.target = self
        check.action = #selector(manualEditorCheck)
        editor.target = self
        editor.action = #selector(manualEditorCheck)
        editor.isHidden = true
        settings.target = self
        settings.action = #selector(showSettings)
        menu.addItem(check)
        menu.addItem(editor)
        menu.addItem(settings)
    }

    func start() {
        guard !started else {return}
        started = true
        #if canImport(Sparkle)
        if Self.secureURL("SUFeedURL") != nil, let key = Self.info("SUPublicEDKey"),
           Data(base64Encoded:key)?.count == 32 {
            let standard = SPUStandardUpdaterController(startingUpdater:true,updaterDelegate:nil,userDriverDelegate:nil)
            controller = standard
            check.target = standard
            check.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
            editor.isHidden = false
            return
        }
        #endif
        check.toolTip = feedStatus
        NotificationCenter.default.addObserver(self,selector:#selector(becameActive(_:)),
            name:NSApplication.didBecomeActiveNotification,object:NSApp)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak self] in self?.configureFallback() }
    }

    @objc private func becameActive(_ notification: Notification) {
        if defaults.object(forKey:Key.optedIn) == nil {
            configureFallback()
        } else {
            showPendingVersion()
        }
    }

    private func configureFallback() {
        if defaults.object(forKey:Key.optedIn) != nil {
            scheduleEditorChecks()
            return
        }
        guard NSApp.isActive, let window = NSApp.mainWindow, window.attachedSheet == nil else {return}
        let prompt = NSAlert()
        prompt.messageText = "要自动检查编辑器新版本吗？"
        prompt.informativeText = "应用打开时每天向 npm 查询一次 Excalidraw 编辑器的正式版本。只提醒，不会上传画稿或安装更新。可在「版本与更新设置」中更改。"
        prompt.addButton(withTitle:"允许检查")
        prompt.addButton(withTitle:"仅手动检查").keyEquivalent = "\u{1b}"
        prompt.beginSheetModal(for:window) { [weak self] response in
            self?.defaults.set(response == .alertFirstButtonReturn,forKey:Key.optedIn)
            self?.scheduleEditorChecks()
        }
    }

    private func scheduleEditorChecks() {
        editorTimer?.invalidate()
        editorTimer = nil
        guard !hasFeed, defaults.bool(forKey:Key.optedIn) else {pendingVersion = nil; return}
        checkIfDue()
        let timer = Timer(timeInterval:3600,target:self,selector:#selector(checkIfDue),userInfo:nil,repeats:true)
        timer.tolerance = 120
        RunLoop.main.add(timer,forMode:.common)
        editorTimer = timer
    }
    @objc private func checkIfDue() {
        guard !hasFeed, defaults.bool(forKey:Key.optedIn) else {return}
        let prior = defaults.object(forKey:Key.lastAttempt) as? Date ?? .distantPast
        if prior.timeIntervalSinceNow <= -86400 || prior > Date() { checkEditor(manual:false) }
        showPendingVersion()
    }

    private var automatic: Bool {
        #if canImport(Sparkle)
        if let controller = controller {return controller.updater.automaticallyChecksForUpdates}
        #endif
        return defaults.bool(forKey:Key.optedIn)
    }
    private var lastCheck: Date? {
        #if canImport(Sparkle)
        if let controller = controller {return controller.updater.lastUpdateCheckDate}
        #endif
        return defaults.object(forKey:Key.lastSuccess) as? Date
    }
    @objc private func setAutomatic(_ button:NSButton) {
        let choice = button.state == .on
        #if canImport(Sparkle)
        if let controller = controller {
            controller.updater.automaticallyChecksForUpdates = choice
            return
        }
        #endif
        defaults.set(choice,forKey:Key.optedIn)
        scheduleEditorChecks()
    }
    @objc private func showSettings() {
        let panel = NSAlert()
        panel.messageText = "版本与更新设置"
        let last = lastCheck.map { DateFormatter.localizedString(from:$0,dateStyle:.medium,timeStyle:.short) } ?? "暂无记录"
        panel.informativeText = versions + "\n\n" + feedStatus + "\n\n最近检查  " + last
        let auto = NSButton(checkboxWithTitle:hasFeed ? "自动检查客户端更新" : "每天检查编辑器正式版（npm）",
                            target:self,action:#selector(setAutomatic(_:)))
        auto.state = automatic ? .on : .off
        auto.sizeToFit()
        panel.accessoryView = auto
        panel.addButton(withTitle:"完成")
        panel.addButton(withTitle:"编辑器更新日志")
        let local = Bundle.main.url(forResource:"ReleaseNotes",withExtension:"txt")
            .flatMap {try? String(contentsOf:$0,encoding:.utf8)}
            .map {$0.trimmingCharacters(in:.whitespacesAndNewlines)}
        if local != nil || releases != nil {panel.addButton(withTitle:"客户端更新日志")}
        switch panel.runModal() {
        case .alertSecondButtonReturn: NSWorkspace.shared.open(Self.editorHistory)
        case .alertThirdButtonReturn:
            if let notes = local, !notes.isEmpty {
                let history = NSAlert()
                history.messageText = "本版更新内容"
                history.informativeText = versions
                let scroll = NSScrollView(frame:NSRect(x:0,y:0,width:380,height:180))
                scroll.hasVerticalScroller = true
                scroll.drawsBackground = false
                let text = NSTextView(frame:scroll.contentView.bounds)
                text.drawsBackground = false
                text.isEditable = false
                text.isVerticallyResizable = true
                text.autoresizingMask = [.width]
                text.textContainer?.widthTracksTextView = true
                text.font = .systemFont(ofSize:13)
                text.string = notes
                scroll.documentView = text
                history.accessoryView = scroll
                history.addButton(withTitle:"好")
                if releases != nil {history.addButton(withTitle:"所有客户端版本")}
                if history.runModal() == .alertSecondButtonReturn, let url = releases {NSWorkspace.shared.open(url)}
            } else if let url = releases { NSWorkspace.shared.open(url) }
        default: break
        }
        showPendingVersion()
    }

    @objc private func manualEditorCheck() {checkEditor(manual:true)}
    private func checkEditor(manual:Bool) {
        userRequested = userRequested || manual
        guard !checking else {return}
        checking = true
        defaults.set(Date(),forKey:Key.lastAttempt)
        let menuItem = hasFeed ? editor : check
        let title = menuItem.title
        menuItem.title = "正在检查编辑器版本…"
        Task {
            defer {checking = false; userRequested = false; menuItem.title = title}
            do {
                let latest = try await Self.fetchLatest()
                guard Self.isStable(editorVersion) else {throw URLError(.cannotParseResponse)}
                defaults.set(Date(),forKey:Key.lastSuccess)
                let newer = latest.compare(editorVersion,options:.numeric) == .orderedDescending
                if userRequested {
                    pendingVersion = nil
                    presentVersion(latest,newer:newer)
                } else if newer, defaults.string(forKey:Key.lastNotified) != latest, defaults.bool(forKey:Key.optedIn) {
                    pendingVersion = latest
                    showPendingVersion()
                }
            } catch {
                if userRequested {
                    let alert = NSAlert()
                    alert.messageText = "暂时无法查询编辑器版本"
                    alert.informativeText = versions + "\n\n" + error.localizedDescription + "\n请稍后重试，离线绘图仍可使用。\n\n" + feedStatus
                    alert.addButton(withTitle:"好")
                    alert.addButton(withTitle:"查看发布记录")
                    if alert.runModal() == .alertSecondButtonReturn {NSWorkspace.shared.open(Self.editorHistory)}
                }
            }
        }
    }

    @objc private func showPendingVersion() {
        guard let latest = pendingVersion, NSApp.isActive, NSApp.modalWindow == nil,
              let window = NSApp.mainWindow, window.attachedSheet == nil else {return}
        pendingVersion = nil
        presentVersion(latest,newer:true)
    }
    private func presentVersion(_ latest:String,newer:Bool) {
        if newer {defaults.set(latest,forKey:Key.lastNotified)}
        let alert = NSAlert()
        alert.messageText = newer ? "编辑器已发布 \(latest)" : "未发现更高的编辑器正式版"
        alert.informativeText = versions + "\nnpm 最新正式版  " + latest + "\n\n" + feedStatus
        alert.addButton(withTitle:"好")
        alert.addButton(withTitle:"查看编辑器更新日志")
        if alert.runModal() == .alertSecondButtonReturn {NSWorkspace.shared.open(Self.editorHistory)}
    }

    nonisolated static func isStable(_ value:String) -> Bool {
        value.range(of:#"\A(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\z"#,
                    options:.regularExpression) != nil
    }
    nonisolated private static func fetchLatest() async throws -> String {
        let url = URL(string:"https://registry.npmjs.org/@excalidraw%2Fexcalidraw/latest")!
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration:config)
        defer {session.finishTasksAndInvalidate()}
        let (data, response) = try await session.data(from:url)
        struct Package: Decodable {let name:String;let version:String}
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url?.scheme == "https", http.url?.host == "registry.npmjs.org", data.count <= 1024*1024,
              let pkg = try? JSONDecoder().decode(Package.self,from:data), pkg.name == "@excalidraw/excalidraw",
              isStable(pkg.version) else {throw URLError(.badServerResponse)}
        return pkg.version
    }
}
