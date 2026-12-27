import Foundation
import UniformTypeIdentifiers

/// 掲示板のテーマ一覧
struct ForumIndex: Decodable {
    struct Topic: Decodable, Hashable, Identifiable {
        let id, title, summary, author, date: String
        let unread, count: Int
    }
    let topics: [Topic]
    /// 次のページがあるか
    let hasMore: Bool
    let canPost: Bool
}

struct ForumPost: Decodable, Hashable, Identifiable {
    let id, title, author, date: String
    let body: [TextRun]
    let attachments: [Attachment]
    /// 返信元の投稿の ID。テーマの最初の投稿では空
    let parent: String
    let isUnread, canReply: Bool
    /// 画像や表など、文字だけでは伝わらない内容を含む
    let hasMedia: Bool

    var shortDate: String { Self.short(date) }
    /// 「2026-01-23 18:46:14」を「1月23日(金) 18:46」に直す
    static func short(_ text: String) -> String {
        guard let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2}) (\d{2}):(\d{2})(:\d{2})?/) else { return text }
        let calendar = Calendar(identifier: .gregorian)
        guard let date = calendar.date(from: DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3), hour: Int(match.4), minute: Int(match.5)))
        else { return text }
        return (calendar.isDate(date, equalTo: .now, toGranularity: .year) ? "" : "\(match.1)年") + date.jpDateTime
    }
}

struct ForumDraft: Decodable { let title, body: String }

extension WebClassClient {
    private func forum(_ item: CourseItem) throws -> [String: Any] {
        guard let id = item.contentsID else { throw ClientError.unsupported }
        return ["course": item.courseID, "forum": id]
    }

    func forumTopics(_ item: CourseItem, page: Int) async throws -> ForumIndex {
        var arguments = try forum(item)
        arguments["page"] = page
        return try await read(ForumIndex.self, Scripts.forumTopics, arguments)
    }

    /// 開いただけでは既読にならない
    func forumPosts(_ item: CourseItem, topic: String) async throws -> [ForumPost] {
        var arguments = try forum(item)
        arguments["topic"] = topic
        return try await read([ForumPost].self, Scripts.forumPosts, arguments)
    }

    func searchForum(_ item: CourseItem, _ keyword: String) async throws -> [ForumPost] {
        var arguments = try forum(item)
        arguments["keyword"] = keyword
        return try await read([ForumPost].self, Scripts.forumSearch, arguments)
    }

    func markForumRead(_ item: CourseItem, topic: String) async throws {
        var arguments = try forum(item)
        arguments["topic"] = topic
        _ = try await read(Bool.self, Scripts.forumRead, arguments, retries: false)
    }

    /// `replyTo` が nil なら新しいテーマ
    func forumDraft(_ item: CourseItem, replyTo: String?) async throws -> ForumDraft {
        var arguments = try forum(item)
        arguments["reply"] = replyTo ?? ""
        return try await read(ForumDraft.self, Scripts.forumDraft, arguments)
    }

    /// 一度だけ投稿する。どこで失敗しても自動では送り直さない
    func postToForum(_ item: CourseItem, topic: String?, replyTo: String?, title: String, body: String, file: PickedFile?) async throws -> SendResult {
        // 先に投稿の画面を読めることを確かめ、ログイン切れはここで直しておく
        _ = try await forumDraft(item, replyTo: replyTo)
        if let file { try await stage(file) }
        var arguments = try forum(item)
        arguments["reply"] = replyTo ?? ""
        arguments["topic"] = topic ?? ""
        arguments["title"] = title
        arguments["message"] = body
        arguments["fileName"] = file?.name ?? ""
        arguments["fileType"] = file.flatMap { UTType(filenameExtension: $0.url.pathExtension)?.preferredMIMEType } ?? "application/octet-stream"
        return try await read(SendResult.self, Scripts.forumPost, arguments, retries: false)
    }
}

private extension Scripts {
    /// 掲示板はコースに入っていないと読めない。別のコースを読んだ後に戻ってくることがあるので、毎回入り直す
    static let forumPage = coursePage + """
    await fetch('/webclass/course.php/' + course + '/login', { credentials: 'same-origin' });
    const at = action => '/webclass/forum.php?set_contents_id=' + encodeURIComponent(forum) + '&action=' + action;
    const open = async (path, options) => {
      const doc = await load(path, options);
      if (!doc.querySelector('#main')) throw new Error('not a forum');
      return doc;
    };
    const query = (a, name) => new URL(a.getAttribute('href'), location.href).searchParams.get(name) || '';
    const readTopics = doc => [...doc.querySelectorAll('table.listtable tr')].map(tr => {
      const a = tr.querySelector('a[href*="action=showThread"]');
      if (!a) return null;
      const box = tr.querySelector('.ltThreadRecent'), author = tx(box && box.querySelector('.author')), all = tx(box);
      const date = (all.match(/\\((\\d{4}-\\d\\d-\\d\\d \\d\\d:\\d\\d:\\d\\d)\\)\\s*$/) || [])[1] || '';
      const cells = [...tr.querySelectorAll('.ltcountnum')].map(c => Number(tx(c)) || 0);
      return { id: query(a, 'thread_id'), title: tx(a), author: author.replace(/^by\\s+/, ''), date,
        summary: all.replace(/\\s*by\\s+[^]*$/, author ? '' : '$&').trim(), unread: cells[0] || 0, count: cells[1] || 0 };
    }).filter(Boolean);
    const readPosts = doc => [...doc.querySelectorAll('#main .wbox[id^=MID]')].map(box => {
      const article = box.querySelector('.article'), parent = box.querySelector('.parent_link a');
      const files = [...box.querySelectorAll('a[href]')].filter(a => !article?.contains(a) && !a.closest('.parent_link, .wfoot')
        && /download|attach|file/i.test(a.getAttribute('href') + (a.getAttribute('onclick') || '')));
      const real = a => (/^javascript:/.test(a.getAttribute('href')) ? a.getAttribute('href') : a.getAttribute('onclick') || '').match(/['"]([^'"]*(?:download|attach|file)[^'"]*\\.php[^'"]*|[^'"]+\\?[^'"]*)['"]/i);
      return { id: box.id.slice(3), title: tx(box.querySelector('.whead .title')), author: tx(box.querySelector('.author')), date: tx(box.querySelector('.date')),
        body: rich(article).map(r => ({ ...r, text: r.text.replace(/\\\\\\\\(?=[()\\[\\]])/g, '\\\\') })), attachments: files.map(a => ({ name: tx(a) || '添付ファイル', url: abs((real(a) || [])[1] || a.getAttribute('href')) })).filter(f => /^https?:/.test(f.url)),
        parent: parent ? (parent.getAttribute('href') || '').replace(/^#MID/, '') : '',
        isUnread: !!box.querySelector('.markAsReadButton'), canReply: !!box.querySelector('a[href*="action=showReplyForm"]'),
        hasMedia: !!article && !!article.querySelector('img, table, iframe, video, audio, object, embed') };
    });
    const form = async () => {
      const doc = reply ? await open(at('showReplyForm') + '&message_id=' + encodeURIComponent(reply)) : await open(at('showPostNewThread') + '&treeview_mode=0', { method: 'POST' });
      const f = doc.querySelector('form[name=postform]');
      return f && f.elements.title && f.elements.message ? f : null;
    };
    """

    static let forumTopics = forumPage + """
    const doc = await open(at('index') + '&o=date_sort_desc&limit=50&p=' + page);
    const topics = readTopics(doc);
    return JSON.stringify({ topics, canPost: !!doc.querySelector('form[action*="action=showPostNewThread"]'),
      hasMore: topics.length >= 50 || [...doc.querySelectorAll('#main a[href*="action=index"]')].some(a => Number(query(a, 'p')) > page) });
    """

    static let forumPosts = forumPage + "return JSON.stringify(readPosts(await open(at('showThread') + '&thread_id=' + encodeURIComponent(topic))));"

    static let forumSearch = forumPage + """
    return JSON.stringify(readPosts(await open(at('searchMessagesByKeyword'), { method: 'POST', body: new URLSearchParams({ keyword }) })));
    """

    static let forumRead = forumPage + """
    await open(at('saveReadMessageAll') + '&thread_id=' + encodeURIComponent(topic), { method: 'POST' });
    return 'true';
    """

    static let forumDraft = forumPage + """
    const f = await form();
    return f && JSON.stringify({ title: f.elements.title.value, body: f.elements.message.value.replace(/^\\n/, '') });
    """

    /// 投稿を一度だけ送り、一覧かテーマに増えたかを確かめる
    static let forumPost = forumPage + """
    const mine = async () => topic
      ? readPosts(await open(at('showThread') + '&thread_id=' + encodeURIComponent(topic))).map(p => ({ id: p.id, title: p.title }))
      : readTopics(await open(at('index') + '&o=date_sort_desc&limit=50&p=1')).map(t => ({ id: t.id, title: t.title }));
    const before = new Set((await mine()).map(p => p.id));
    const f = await form();
    if (!f) return null;
    const data = new FormData(f);
    data.set('title', title); data.set('message', message); data.set('post', '投稿');
    data.delete('cancel'); data.delete('reset');
    if (fileName) {
      if (!window.__wcmParts) return null;
      data.set('attachement', new File(window.__wcmParts, fileName, { type: fileType }));
      window.__wcmParts = null;
    }
    const answer = (state, message) => JSON.stringify({ state, message: message || '' });
    let again = null;
    try {
      const doc = await load(f.getAttribute('action'), { method: 'POST', body: data });
      if (doc.querySelector('form[name=postform]')) again = doc;
    } catch {}
    const wanted = plainWidth(title).replace(/\\s+/g, ' ').trim();
    for (let i = 0; i < 3; i++) {
      try { if ((await mine()).some(p => !before.has(p.id) && p.title === wanted)) return answer('sent'); } catch {}
      await new Promise(done => setTimeout(done, 1200));
    }
    return again ? answer('rejected', tx(again.querySelector('#errorBlock'))) : answer('unknown');
    """
}
