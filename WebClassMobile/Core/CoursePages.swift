import Foundation
import UniformTypeIdentifiers

// メッセージと、コースの成績・提出物・ノートなど。どれも WebClass のページを裏で読み、必要な部分だけを取り出す

enum MessageBox: String, CaseIterable, Identifiable, Codable {
    case inbox, outbox, recyclebox
    var id: String { rawValue }
    var title: String { switch self { case .inbox: "受信"; case .outbox: "送信済み"; case .recyclebox: "ごみ箱" } }
}

struct Message: Codable, Hashable, Identifiable {
    let id, course, person, subject, date: String
    let unread, hasAttachment: Bool

    /// 自動の通知は「… [コース / 課題 / ファイル / 大きさ]」の形なので、一覧では課題から先だけを出す
    var shortSubject: String {
        guard let m = subject.wholeMatch(of: /(.+?) ?\[.+? \/ (.+?)\](.*)/), m.2.contains(" / ") || m.1.contains("再提出") else { return subject }
        return "\(m.1): \(m.2)\(m.3)"
    }

    /// 「26/12/22 18:17」。今年のものは年を省く
    var dateText: String {
        let year = String(Calendar.current.component(.year, from: .now) % 100)
        return date.hasPrefix(year + "/") ? String(date.dropFirst(year.count + 1)) : date
    }
}

struct MessageList: Decodable {
    let messages: [Message]
    let pages: Int
    let unread: Int?
}

struct MessageDocument: Decodable {
    let subject, date, from, to, course: String
    let body: [TextRun]
    let hasMedia: Bool
    let attachments: [Attachment]
    /// 返信のページ。返信できないものでは空
    let reply: String
}

struct MessageDraft: Decodable {
    var to, subject, body: String
}

struct Recipient: Decodable, Hashable, Identifiable {
    let id, name: String
    let isTeacher: Bool
}

struct SendResult: Decodable {
    /// sent = 送信済みに載った / rejected = 受け付けられなかった / unknown = 届いたか分からない
    let state: String
    let message: String
}

struct ScoreRow: Decodable, Hashable {
    /// head = 種類の見出し / item = 教材 / foot = 合計
    let kind, title, score, average: String
}

struct SubmittedReport: Decodable, Hashable {
    let title, question, date, result, points, comment, text: String
    let files, returned: [Attachment]
}

struct PlainTable: Decodable, Hashable {
    let head: [String]
    let rows: [[String]]
}

struct PlainPage: Decodable {
    let message: String
    let tables: [PlainTable]
    /// 登録など、ページ上での操作がある
    let hasForm: Bool
    var isEmpty: Bool { message.isEmpty && tables.isEmpty && !hasForm }
}

struct CourseInfo: Decodable {
    struct Entry: Decodable, Hashable { let name, value: String }
    let entries: [Entry]
    let teachers: [Recipient]
}

struct NoteResult: Decodable {
    /// saved / changed = 別の場所で書き換えられていた / failed
    let state: String
    let text: String
}

extension WebClassClient {
    private func box(_ box: MessageBox, course: String?) -> String {
        "/webclass/messages.php/" + (course.map { "course/\($0)/" } ?? "") + box.rawValue
    }

    func messages(_ kind: MessageBox, course: String?, page: Int = 1) async throws -> MessageList {
        try await read(MessageList.self, Scripts.messages, ["path": box(kind, course: course) + "?page=\(page)"])
    }

    func message(_ id: String, in kind: MessageBox) async throws -> MessageDocument {
        try await read(MessageDocument.self, Scripts.message, ["path": box(kind, course: nil) + "/\(id)"])
    }

    func markUnread(_ id: String) async throws {
        _ = try await read(Bool.self, Scripts.markUnread, ["path": box(.inbox, course: nil), "id": id], retries: false)
    }

    /// 一覧の「削除」。確認のページで一度だけ進め、一覧から消えたかを確かめる。ごみ箱に移るだけで、消えはしない
    func moveToTrash(_ id: String, from kind: MessageBox) async throws {
        guard kind != .recyclebox else { return }
        try await move(id, in: kind, button: "COMFIRM_SELECTED")
    }
    /// ごみ箱から元の箱に戻す
    func restore(_ id: String) async throws { try await move(id, in: .recyclebox, button: "RETURN_SELECTED") }

    private func move(_ id: String, in kind: MessageBox, button: String) async throws {
        guard try await read(Bool.self, Scripts.moveMessage, ["path": box(kind, course: nil), "id": id, "button": button], retries: false) else {
            throw ClientError.rejected("WebClass で変更できたか確認できませんでした。一覧を更新して確かめてください。")
        }
    }

    func draft(path: String) async throws -> MessageDraft {
        try await read(MessageDraft.self, Scripts.draft, ["path": path])
    }

    func recipients(course: String) async throws -> [Recipient] {
        try await read([Recipient].self, Scripts.recipients, ["path": "/webclass/messages.php/course/\(course)/selectUser"])
    }

    /// 一度だけ送る。どこで失敗しても自動では送り直さない
    func send(path: String, to: String, subject: String, body: String, file: PickedFile?) async throws -> SendResult {
        // 先にページを読めることを確かめ、ログイン切れはここで直しておく
        _ = try await draft(path: path)
        if let file { try await stage(file) }
        let type = file.flatMap { UTType(filenameExtension: $0.url.pathExtension)?.preferredMIMEType } ?? "application/octet-stream"
        return try await read(SendResult.self, Scripts.sendMessage, [
            "path": path, "to": to, "subject": subject, "message": body, "fileName": file?.name ?? "", "fileType": type,
        ], retries: false)
    }

    func scores(course: String) async throws -> [ScoreRow] {
        try await read([ScoreRow].self, Scripts.scores, coursePath(course, "scores"))
    }
    func submittedReports(course: String) async throws -> [SubmittedReport] {
        try await read([SubmittedReport].self, Scripts.submittedReports, coursePath(course, "my-reports"))
    }
    func plainPage(course: String, _ name: String) async throws -> PlainPage {
        try await read(PlainPage.self, Scripts.plainPage, coursePath(course, name))
    }
    func info(course: String) async throws -> CourseInfo {
        try await read(CourseInfo.self, Scripts.courseInfo, coursePath(course, "info"))
    }
    func note(course: String) async throws -> String {
        try await read(NoteResult.self, Scripts.note, coursePath(course, "my-note/")).text
    }
    func saveNote(course: String, original: String, text: String) async throws -> NoteResult {
        var arguments = coursePath(course, "my-note/")
        arguments["original"] = original
        arguments["text"] = text
        return try await read(NoteResult.self, Scripts.saveNote, arguments, retries: false)
    }
    func courseNotices(_ course: String) async throws -> NoticeList {
        try await read(NoticeList.self, Scripts.courseNotices, ["path": "/webclass/information.php/course/\(course)/"])
    }

    private func coursePath(_ course: String, _ name: String) -> [String: Any] {
        ["path": "/webclass/course.php/\(course)/\(name)", "course": course]
    }
}

extension Scripts {
    /// ページを裏で読む。コースの外にいてコースのページを読めないときは、一度コースに入る
    private static let fetching = common + rich + """
    const load = async (path, options) => {
      const r = await fetch(path, { credentials: 'same-origin', ...(options || {}) });
      if (!r.ok) throw new Error('status ' + r.status);
      const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
      if (/\\/login(\\.php)?$/.test(new URL(r.url).pathname) || doc.querySelector('input[type=password]')) throw new Error('login');
      return doc;
    };
    const loadCourse = async wanted => {
      let doc = null;
      try { doc = await load(path); } catch {}
      if (doc && doc.querySelector(wanted)) return doc;
      await fetch('/webclass/course.php/' + course + '/login', { credentials: 'same-origin' });
      doc = await load(path);
      return doc.querySelector(wanted) ? doc : null;
    };
    // 元のページの改行を残した文字
    const lines = e => rich(e).map(r => r.text).join('').trim();
    // 利用者が書いた文章。改行が文字のまま入っている
    const written = e => {
      const c = e.cloneNode(true);
      if (!/\\n/.test(c.textContent.trim())) return lines(e);
      c.querySelectorAll('br').forEach(b => b.remove());
      return c.textContent.replace(/\\r/g, '').trim();
    };
    const abs = h => { const u = new URL(h, location.href); u.searchParams.delete('acs_'); return u.href; };
    """

    private static let rows = """
    const readRows = doc => [...doc.querySelectorAll('#MsgListTable tr')].map(tr => {
      const box = tr.querySelector('input[name="id[]"]'), a = tr.querySelector('a[href*="messages.php/"]');
      if (!box || !a) return null;
      const cells = [...tr.cells].map(tx), n = cells.length;
      return { id: box.value, course: cells[1], person: cells[2], subject: tx(a), date: cells[n - 1],
        unread: !!tr.querySelector('b'), hasAttachment: !!cells[n - 2] || !!tr.cells[n - 2].querySelector('img, .glyphicon') };
    }).filter(Boolean);
    """

    static let messages = fetching + rows + """
    const doc = await load(path);
    if (!doc.querySelector('#side-nav')) return null;
    const pager = tx(doc.querySelector('.page-current')).match(/\\/\\s*(\\d+)/);
    const inbox = [...doc.querySelectorAll('#side-nav a')].find(a => /\\/inbox$/.test(new URL(a.getAttribute('href'), location.href).pathname));
    return JSON.stringify({ messages: readRows(doc), pages: pager ? Number(pager[1]) : 1,
      unread: inbox ? Number(tx(inbox.querySelector('.badge'))) || 0 : null });
    """

    static let message = fetching + """
    const doc = await load(path), header = doc.querySelector('.msg-detail-header'), body = doc.querySelector('.msg-detail-body');
    if (!header || !body) return null;
    const field = name => tx([...header.children].find(e => tx(e).startsWith(name))).replace(/^[^::]*[::]\\s*/, '');
    const reply = doc.querySelector('a[href*="messages.php/reply"]');
    const files = [...header.parentElement.querySelectorAll('a[href]')].filter(a => !body.contains(a) && !a.closest('.toolbar')
      && /download|attach|file/i.test(a.getAttribute('href')));
    return JSON.stringify({
      subject: tx(header.previousElementSibling), date: field('日付'), from: field('送信者'), to: field('宛先'), course: field('コース'),
      body: rich(body), hasMedia: !!body.querySelector('img, table, iframe, video, object, embed'),
      attachments: files.map(a => ({ name: tx(a), url: abs(a.getAttribute('href')) })), reply: reply ? reply.getAttribute('href') : ''
    });
    """

    static let markUnread = fetching + """
    const form = new URLSearchParams();
    form.append('id[]', id); form.append('RESET_UNREADFLAG', '1');
    await load(path, { method: 'POST', body: form });
    return 'true';
    """

    /// arguments: path, id, button。確認のページが返ってきたら、同じメッセージについての「削除」か「はい」だけを押す
    static let moveMessage = fetching + rows + """
    const has = async () => readRows(await load(path)).some(m => m.id === id);
    if (!await has()) return 'false';
    const data = new URLSearchParams(); data.append('id[]', id); data.append(button, '1');
    const page = await load(path, { method: 'POST', body: data });
    if (!page.querySelector('#MsgListTable input[name="id[]"]:not([type=hidden])') || page.querySelector('[name*="DELETE"]')) {
      for (const form of page.querySelectorAll('form')) {
        const ids = [...form.querySelectorAll('[name="id[]"]')].map(e => e.value);
        const go = [...form.querySelectorAll('button, input[type=submit]')].find(b => /^(削除(する)?|はい|OK|実行)$/i.test(tx(b) || b.value || '') && b.name !== button);
        if (!go || ids.length !== 1 || ids[0] !== id) continue;
        const next = new URLSearchParams(new FormData(form));
        if (!next.getAll('id[]').includes(id)) next.append('id[]', id);
        if (go.name) next.set(go.name, go.value || '1');
        await load(new URL(form.getAttribute('action') || path, new URL(path, location.href)).href, { method: 'POST', body: next });
        break;
      }
    }
    return String(!await has());
    """

    static let draft = fetching + """
    const form = (await load(path)).querySelector('#compose-form');
    if (!form || !form.elements.to || !form.elements.message) return null;
    return JSON.stringify({ to: form.elements.to.value.trim(), subject: form.elements.subject.value, body: form.elements.message.value });
    """

    static let recipients = fetching + """
    const doc = await load(path), seen = new Set();
    return JSON.stringify([...doc.querySelectorAll('.recipient-user-row')].map(row => {
      const id = row.querySelector('input').value, text = tx(row);
      if (!id || seen.has(id)) return null;
      seen.add(id);
      return { id, name: text.split(/[((]/)[0].trim(), isTeacher: /\\/\\s*author/.test(text) };
    }).filter(Boolean));
    """

    /// arguments: path, to, subject, message, fileName, fileType。送信を一度だけ行い、送信済みに載ったかを確かめる
    static let sendMessage = fetching + rows + """
    const outbox = '/webclass/messages.php/outbox';
    const before = new Set(readRows(await load(outbox)).map(m => m.id));
    const form = (await load(path)).querySelector('#compose-form');
    if (!form || !form.elements.to || !form.elements.message) return null;
    const data = new FormData(form);
    data.set('to', to); data.set('subject', subject); data.set('message', message); data.set('confirm', '1');
    if (fileName) {
      if (!window.__wcmParts) return null;
      data.set('attachment', new File(window.__wcmParts, fileName, { type: fileType }));
      window.__wcmParts = null;
    }
    const answer = (state, message) => JSON.stringify({ state, message: message || '' });
    const wait = ms => new Promise(done => setTimeout(done, ms));
    const buttons = f => [...f.querySelectorAll('button, input[type=submit]')];
    const target = f => new URL(f.getAttribute('action') || path, new URL(path, location.href)).href;
    let editable = null;
    try {
      const reply = await load(target(form), { method: 'POST', body: data });
      // 確認のページが返ってきたら、その「送信」を一度だけ押す
      for (const f of reply.querySelectorAll('form[method=POST i]')) {
        const go = buttons(f).find(b => b.name !== 'confirm' && /^(この内容で)?送信(する)?$/.test(tx(b) || b.value || ''));
        if (!go) continue;
        const next = new FormData(f);
        if (go.name) next.set(go.name, go.value || '1');
        await load(target(f), { method: 'POST', body: next });
        editable = null;
        break;
      }
      const again = reply.querySelector('#compose-form');
      if (again && buttons(again).some(b => b.name === 'confirm')) editable = reply;
    } catch {}
    for (let i = 0; i < 3; i++) {
      try {
        const wanted = plainWidth(subject).replace(/\\s+/g, ' ').trim();
        if (readRows(await load(outbox)).some(m => !before.has(m.id) && m.subject === wanted)) return answer('sent');
      } catch {}
      await wait(1200);
    }
    if (!editable) return answer('unknown');
    return answer('rejected', [...editable.querySelectorAll('.alert, .red_moji, .attention, .error')].map(tx).filter(Boolean).join('\\n'));
    """

    static let scores = fetching + """
    const doc = await loadCourse('#PersonalScoreSheet, main .page-header');
    if (!doc) return null;
    return JSON.stringify([...doc.querySelectorAll('#PersonalScoreSheet tbody tr')].map(tr => {
      const c = [...tr.cells].map(tx), kind = tr.classList.contains('unittitle') ? 'head' : tr.classList.contains('foot') ? 'foot' : 'item';
      return { kind, title: c[0] || '', score: c[1] || '', average: c[2] || '' };
    }));
    """

    static let submittedReports = fetching + """
    const doc = await loadCourse('main .table-responsive');
    if (!doc) return null;
    return JSON.stringify([...doc.querySelectorAll('main tbody tr')].filter(tr => tr.cells.length >= 6).map(tr => {
      const c = tr.cells, files = [], returned = [], text = [], comment = [];
      let kind = 'レポート';
      for (const n of c[2].querySelectorAll('h4, a[href], .text-report-reader')) {
        if (n.tagName === 'H4') kind = tx(n);
        else if (n.tagName === 'A') { if (/download/.test(n.getAttribute('href'))) (kind === '添削ファイル' ? returned : files).push({ name: tx(n), url: abs(n.getAttribute('href')) }); }
        else (n.classList.contains('comment') ? comment : text).push(written(n));
      }
      return { title: tx(c[0]), question: tx(c[1]), files, returned, text: text.join('\\n'), comment: comment.join('\\n'),
        date: tx(c[3]).replace(/-/g, '/').replace(/:\\d\\d$/, ''), result: tx(c[4]), points: tx(c[5]) };
    }));
    """

    /// コースのページを読む道具と、表をそのまま取り出す `plain`
    static let coursePage = fetching + """
    const plain = main => {
    const tables = [...main.querySelectorAll('table')].filter(t => !t.querySelector('table')).map(t => {
      const all = [...t.rows], first = all[0];
      const head = first && [...first.cells].every(c => c.tagName === 'TH') ? [...first.cells].map(tx) : [];
      return { head, rows: all.slice(head.length ? 1 : 0).map(r => [...r.cells].map(tx)) };
    }).filter(t => t.rows.length);
    const rest = main.cloneNode(true);
    rest.querySelectorAll('table, ul.nav, .page-header, script, style, form').forEach(e => e.remove());
    return { message: lines(rest), tables, hasForm: !!main.querySelector('form, input:not([type=hidden]), button') };
    };
    """

    static let plainPage = coursePage + """
    const doc = await loadCourse('main .page-header');
    return doc && JSON.stringify(plain(doc.querySelector('main')));
    """

    static let courseInfo = fetching + """
    const doc = await loadCourse('main dl');
    if (!doc) return null;
    const entries = [];
    for (const dt of doc.querySelectorAll('main dt')) {
      const value = dt.nextElementSibling && dt.nextElementSibling.tagName === 'DD' ? lines(dt.nextElementSibling) : '';
      if (value && !['コースへの参加', '権限'].includes(tx(dt))) entries.push({ name: tx(dt), value });
    }
    const teachers = [...doc.querySelectorAll('main li a[href*="compose?username="]')].map(a => (
      { id: new URL(a.getAttribute('href'), location.href).searchParams.get('username'), name: tx(a), isTeacher: true }));
    return JSON.stringify({ entries, teachers });
    """

    static let note = fetching + """
    const doc = await loadCourse('textarea[name=notebook_str]');
    return doc && JSON.stringify({ state: 'saved', text: doc.querySelector('textarea[name=notebook_str]').value.replace(/^\\s+$/, '') });
    """

    /// arguments: path, course, original, text。読んだ後に別の場所で書き換えられていれば、上書きしない。
    /// WebClass は空の内容を保存しないため、空にするときは空白を1文字送る
    static let saveNote = fetching + """
    const same = (a, b) => a.replace(/\\r\\n?/g, '\\n').trimEnd() === b.replace(/\\r\\n?/g, '\\n').trimEnd();
    const now = await loadCourse('textarea[name=notebook_str]');
    if (!now) return null;
    const area = now.querySelector('textarea[name=notebook_str]');
    if (!same(area.value, original)) return JSON.stringify({ state: 'changed', text: area.value });
    const data = new URLSearchParams();
    for (const [k, v] of new FormData(area.form)) if (typeof v === 'string') data.append(k, v);
    data.set('notebook_str', text.trim() ? text : ' '); data.set('save', '保存');
    await fetch(path, { method: 'POST', credentials: 'same-origin', body: data });
    const after = (await load(path)).querySelector('textarea[name=notebook_str]');
    return JSON.stringify({ state: after && same(after.value, text) ? 'saved' : 'failed', text: after ? after.value.replace(/^\\s+$/, '') : '' });
    """

    static let courseNotices = fetching + "const document = await load(path);\n" + noticeRows
}
