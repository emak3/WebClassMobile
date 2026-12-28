import WebKit

extension WebClassClient {
    func open(_ url: URL, ready: @escaping (Probe) -> Bool) async throws {
        do {
            try await load(url)
            try await wait(until: ready)
        } catch ClientError.needsLogin {
            // Microsoft 側のログインが残っていれば、画面を出さずに復帰できる
            let login = WebClassLogin.shared.usable
            try await load(Site.login)
            if let login {
                do { try await enter(login) } catch {
                    WebClassLogin.shared.failed(error)
                    // 利用者の操作が要るときだけ、ログインを求める
                    throw WebClassLogin.shared.problem == nil ? error : ClientError.needsLogin
                }
                WebClassLogin.shared.succeeded()
            } else {
                do { try await wait { $0.loggedIn && $0.complete } } catch ClientError.needsLogin where WebClassLogin.shared.isWaiting {
                    throw ClientError.loginStuck("")
                }
            }
            if url != Site.root {
                try await load(url)
                try await wait(until: ready)
            }
        }
    }

    func signIn(_ login: SavedLogin) async throws {
        try await serial {
            try await self.load(Site.login)
            try await self.enter(login)
        }
    }

    /// ログインページに ID とパスワードを入れ、WebClass に着くまで進める。パスワードを送るのは一度だけ
    func enter(_ login: SavedLogin) async throws {
        var clock = ActiveClock(), sent = false, page = "", since = 0.0
        // 学校のページで止まったときの開き直し先
        var reopens = [Site.root, Site.login]
        while clock.seconds < 60 {
            if interactive > 0 { webView.stopLoading(); throw ClientError.interrupted }
            if let failure { throw ClientError.network(failure) }
            try await Task.sleep(for: .milliseconds(300))
            clock.tick()
            guard let step = await LoginStep.run(in: webView, login, sent: sent) else { continue }
            switch step.state {
            case "done": return
            case "sent": sent = true
            case "rejected":
                if let message = step.message, !message.isEmpty { throw ClientError.loginRejected(message) }
                // 理由が書かれずにもう一度聞かれただけでは、間違いとは限らない
                throw School.shared.usesSSO ? ClientError.loginStuck(step.heading ?? "") : ClientError.loginRejected("ID かパスワードが正しくありません。")
            case "extra": throw ClientError.extraStep
            default: break
            }
            // 同じ画面のまま進まないとき
            if step.state != "wait" || step.page != page { (page, since) = (step.page ?? "", clock.seconds) }
            guard !page.isEmpty, clock.seconds - since > (step.atSchool == true ? 8 : 15) else { continue }
            guard step.atSchool == true, !reopens.isEmpty else { throw ClientError.loginStuck(step.heading ?? "") }
            (page, since) = ("", clock.seconds)
            try await load(reopens.removeFirst())
        }
        throw sent ? ClientError.loginStuck("") : ClientError.timeout
    }
}
