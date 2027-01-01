import AppKit
import ScriptingBridge
import TaandCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Keeps blocked sites and apps away while the focus timer runs. It looks at
/// the app in front once a second, and at the open page if that is a browser.
@MainActor
final class FocusGuard {
    private let model: AppModel
    private let firefox = FirefoxLink()
    private var gate = Gatekeeper()
    private var end: Date?
    private var timer: Timer?
    private var isLooking = false
    private var judging: Set<String> = []
    private var toldAbout: Set<String> = []

    init(model: AppModel) {
        self.model = model
        model.focusChanged = { [weak self] end in self?.set(end: end) }
        model.prepareFocus = {
            // Ask about the open browsers first, not in the middle of the work.
            for id in NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier) where BrowserTab.canRead(id) {
                guard await BrowserTab.access(to: id, asking: false) == .notAsked else { continue }
                Signing.offer()
                _ = await BrowserTab.access(to: id, asking: true)
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    private func set(end: Date?) {
        self.end = end
        timer?.invalidate()
        gate = Gatekeeper()
        judging = []
        toldAbout = []
        model.dropBanners { $0.hasPrefix("blocked:") || $0.hasPrefix("ask:") }
        firefox.watch(end != nil)
        tellPhone(end)
        guard end != nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        look()
    }

    private func look() {
        guard end != nil, let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier else { return }
        if case .blocked(let name) = gate.verdict(onApp: id, list: model.blockList, now: Date()) {
            app.hide()   // not quit, so nothing unsaved is lost
            return tell(name) { app.unhide(); app.activate() }
        }
        if id == FirefoxLink.browser {
            guard let page = firefox.page, let url = URL(string: page.url) else { return }
            return check(url, isPrivate: page.isPrivate) { [weak self] _, to in self?.firefox.open(to, in: page.tab) }
        }
        guard BrowserTab.canRead(id), !isLooking else { return }
        isLooking = true
        Task {
            defer { isLooking = false }
            if await BrowserTab.access(to: id, asking: false) == .notAsked { _ = await BrowserTab.access(to: id, asking: true) }
            switch await BrowserTab.front(of: id) {
            case .page(let url, let isPrivate):
                check(url, isPrivate: isPrivate) { from, to in BrowserTab.go(from: from, to: to, in: id) }
            case .refused:
                guard toldAbout.insert(id).inserted else { return }
                let name = app.localizedName ?? "this browser"
                model.show(Banner(id: "access:" + id, symbol: "hand.raised.fill", title: "\(name) isn't covered", detail: "Taand may not see its open page",
                                  seconds: 12, actions: [.init("Open Settings", isMain: true) { NSWorkspace.shared.openSettings("Privacy_Automation") }]))
            case .nothing: break
            }
        }
    }

    private func check(_ url: URL, isPrivate: Bool, go: @escaping (_ from: URL, _ to: URL) -> Void) {
        guard end != nil else { return }   // it may have stopped while the browser answered
        switch gate.verdict(on: url, list: model.blockList, now: Date()) {
        case .fine: break
        case .blocked(let key):
            let blank = URL(string: "about:blank")!
            go(url, blank)
            tell(key) { go(blank, url) }
        case .judge(let video): judge(video, isPrivate: isPrivate)
        }
    }

    /// Says what was blocked, with two ways to let it through.
    private func tell(_ key: String, reopen: @escaping () -> Void) {
        guard let end else { return }
        let isVideo = key.hasPrefix(Gatekeeper.key(video: ""))
        let allow = { [weak self] (until: Date) in
            guard let self, self.end != nil else { return }
            gate.allow(key, until: until)
            reopen()
        }
        model.show(Banner(id: "blocked:" + key, symbol: "moon.fill", title: isVideo ? "This video is blocked" : "\(key) is blocked",
                          detail: "Until \(end.formatted(date: .omitted, time: .shortened))", seconds: 8,
                          actions: [.init("5 min") { allow(min(end, Date().addingTimeInterval(300))) },
                                    .init("Allow") { allow(end) }]))
    }

    private func judge(_ video: String, isPrivate: Bool) {
        guard let end, judging.insert(video).inserted else { return }
        let key = Gatekeeper.key(video: video)
        Task {
            // A private page stays private, so nobody is asked about it.
            let about = isPrivate ? nil : await VideoJudge.details(of: video)
            var isLearning = false
            if let about { isLearning = await VideoJudge.isLearning(title: about.title, channel: about.author_name) }
            guard self.end == end else { return }
            if isLearning {
                gate.allow(key, until: end)
                judging.remove(video)
                return
            }
            let refuse = { [self] in
                guard self.end == end else { return }
                gate.refuse(video: video)
                judging.remove(video)
            }
            model.show(Banner(id: "ask:" + key, symbol: "questionmark.circle.fill", title: about?.title ?? "A YouTube video", detail: "Is this useful right now?", seconds: 15,
                              actions: [.init("No", action: refuse),
                                        .init("Yes", isMain: true) { [self] in
                                            guard self.end == end else { return }
                                            gate.allow(key, until: end)
                                            judging.remove(video)
                                        }], onDismiss: refuse))
        }
    }

    /// The phone keeps the end time, so its block ends even if this Mac sleeps.
    private func tellPhone(_ end: Date?) {
        guard let address = model.phoneAddress, let message = PhoneSignal.message(to: address, end: end, now: Date()) else { return }
        Task {
            let answer = try? await URLSession(configuration: .ephemeral).data(from: message).1 as? HTTPURLResponse
            guard answer?.statusCode != 200 else { return }
            model.show(Banner(id: "phone", symbol: "iphone.slash", title: "Your phone didn't get that", detail: end == nil ? "It may stay blocked until the end" : "Only this Mac is blocked", seconds: 8))
        }
    }
}

/// Reads and changes the front tab of browsers that take Apple events.
/// Everything waits on its own queue, since a browser may be slow to answer.
enum BrowserTab {
    enum Front { case page(URL, isPrivate: Bool), nothing, refused }
    enum Access { case allowed, notAsked, refused }

    private static let chromium: Set = ["com.brave.Browser", "com.google.Chrome", "ai.perplexity.comet", "com.microsoft.edgemac"]
    private static let safari = "com.apple.Safari"
    private static let queue = DispatchQueue(label: "taand.browser")

    static func canRead(_ id: String) -> Bool { chromium.contains(id) || id == safari }

    static func access(to id: String, asking: Bool) async -> Access {
        await onQueue {
            var target = AEAddressDesc()
            let name = Array(id.utf8)
            guard AECreateDesc(typeApplicationBundleID, name, name.count, &target) == noErr else { return .refused }
            defer { AEDisposeDesc(&target) }
            switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, asking) {
            case noErr: return .allowed
            case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
            default: return .refused
            }
        }
    }

    static func front(of id: String) async -> Front {
        guard await access(to: id, asking: false) == .allowed else { return .refused }
        return await onQueue {
            guard let (place, window) = tab(of: id), let text = place.get() as? String, let url = URL(string: text) else { return .nothing }
            return .page(url, isPrivate: window?.property(withCode: code("mode")).get() as? String == "incognito")
        }
    }

    /// Only if the tab still shows `from`, as the person may have moved on.
    static func go(from: URL, to: URL, in id: String) {
        queue.async {
            guard let (place, _) = tab(of: id), let now = place.get() as? String, URL(string: now) == from else { return }
            place.setTo(to.absoluteString)
        }
    }

    /// Where the front tab keeps its address, and its window if that says more.
    private static func tab(of id: String) -> (SBObject, SBObject?)? {
        guard let app = SBApplication(bundleIdentifier: id), app.isRunning else { return nil }
        app.timeout = 120   // ticks, so two seconds
        func first(_ kind: String) -> SBObject? {
            let all = app.elementArray(withCode: code(kind))
            return all.count > 0 ? all.object(at: 0) as? SBObject : nil
        }
        if id == safari { return first("docu").map { ($0.property(withCode: code("pURL")), nil) } }
        return first("cwin").map { ($0.property(withCode: code("acTa")).property(withCode: code("URL ")), $0) }
    }

    /// The four letters Apple events use for a name.
    private static func code(_ letters: String) -> AEKeyword { letters.utf8.reduce(0) { $0 << 8 | AEKeyword($1) } }

    private static func onQueue<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }
}

/// Sorts a YouTube video into learning or not, on this Mac.
enum VideoJudge {
    struct Details: Decodable { let title: String; let author_name: String }

    /// YouTube's own public answer about a video, which needs no account.
    static func details(of video: String) async -> Details? {
        var address = URLComponents(string: "https://www.youtube.com/oembed")!
        address.queryItems = [URLQueryItem(name: "format", value: "json"), URLQueryItem(name: "url", value: "https://www.youtube.com/watch?v=" + video)]
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 6
        guard let (data, _) = try? await URLSession(configuration: settings).data(from: address.url!) else { return nil }
        return try? JSONDecoder().decode(Details.self, from: data)
    }

    /// False also when there is no model to ask, so the person is asked instead.
    static func isLearning(title: String, channel: String) async -> Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            // The stricter setting refuses some harmless titles. This one is meant for sorting text that already exists.
            let model = SystemLanguageModel(guardrails: .permissiveContentTransformations)
            guard model.isAvailable else { return false }
            let session = LanguageModelSession(model: model, instructions: VideoQuestion.instructions)
            let answer = try? await session.respond(to: VideoQuestion.ask(title: title, channel: channel),
                                                    options: GenerationOptions(sampling: .greedy, maximumResponseTokens: 5))
            return answer.map { VideoQuestion.isLearning($0.content) } ?? false
        }
        #endif
        return false
    }
}

extension NSWorkspace {
    func openSettings(_ page: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + page) { open(url) }
    }
}
