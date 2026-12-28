import WebKit

extension WebClassClient {
    /// 資料を開き、目次とファイルの場所を読む。`start` は説明ページの「開始」まで進める
    func material(_ item: CourseItem, start: Bool) async throws -> MaterialDocument {
        guard item.isMaterial else { throw ClientError.unsupported }
        return try await serial {
            try await self.open(Site.course(item.courseID)) {
                $0.complete && $0.path.contains("/course.php/\(item.courseID)") && !$0.path.hasSuffix("/login")
            }
            self.acceptsPopup = true
            defer { self.acceptsPopup = self.holdsPlayer }
            guard try await self.run(Scripts.openItem, ["target": item.href]) as? Bool == true else { throw ClientError.unsupported }
            let document = self.hold(try await self.waitForMaterial { _ in true })
            guard start, document.state == "info", document.canStart else { return document }
            _ = try await self.run(Scripts.startMaterial)
            return self.hold(try await self.waitForMaterial { $0.state != "info" })
        }
    }

    // MARK: SCORM などの動く教材

    /// 動く教材を開いたら、閉じるまで裏の読み込みで別のページに移らないようにする
    func hold(_ document: MaterialDocument) -> MaterialDocument {
        if document.state == "player", !holdsPlayer {
            holdsPlayer = true
            interactive += 1
        }
        return document
    }

    var playsInWindow: Bool { popup != nil }

    func isPlaying() async -> Bool {
        if popup != nil { return true }
        return (try? await run(EmbedScripts.player)) as? Bool ?? true
    }

    /// ページを離れる動きをさせて、教材に学習の記録を送らせる
    func closePlayer() async {
        for view in [popup, webView].compactMap({ $0 }) {
            _ = try? await view.callAsyncJavaScript(EmbedScripts.leave, arguments: [:], in: nil, contentWorld: .page)
            try? await Task.sleep(for: .milliseconds(500))
            view.load(URLRequest(url: URL(string: "about:blank")!))
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(150))
                if view.url?.absoluteString == "about:blank", !view.isLoading { break }
            }
        }
        popup = nil
        acceptsPopup = false
        if holdsPlayer {
            holdsPlayer = false
            interactive = max(0, interactive - 1)
        }
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard acceptsPopup, popup == nil else { return nil }
        let child = WKWebView(frame: CGRect(x: 0, y: 0, width: 1024, height: 1024), configuration: configuration)
        child.uiDelegate = self
        child.navigationDelegate = self
        popup = child
        return child
    }

    func webViewDidClose(_ webView: WKWebView) { if webView === popup { popup = nil } }

    func waitForMaterial(_ accept: (MaterialDocument) -> Bool) async throws -> MaterialDocument {
        let started = Date.now
        while Date.now.timeIntervalSince(started) < 15 {
            if interactive > 0 { webView.stopLoading(); throw ClientError.interrupted }
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(200))
            if let document = try? await decode(MaterialDocument.self, Scripts.material), accept(document) { return document }
        }
        throw ClientError.unsupported
    }
}
