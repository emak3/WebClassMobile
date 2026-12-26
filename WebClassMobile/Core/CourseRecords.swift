import Foundation

// コースの出席とタイムライン。WebClass のページを裏で読み、必要な部分だけを取り出す

/// 出席の教材1つ分。ふつうは授業1回にあたる
struct CourseAttendanceRecord: Decodable, Hashable, Identifiable {
    let title, href, state, limit, password, address: String
    /// 「出席扱い : 2026/10/07 09:00 - 09:15」
    let windows: [String]
    let count: Int
    let history: String

    var id: String { href + title }

    struct Window: Hashable {
        let name: String
        let start, end: Date?
        let text: String
    }

    var periods: [Window] {
        windows.map { line in
            guard let match = line.wholeMatch(of: /([^:：]*?)\s*[:：]\s*(\d{4}\/\d{2}\/\d{2}) (\d{1,2}:\d{2})\s*-\s*(?:(\d{4}\/\d{2}\/\d{2}) )?(\d{1,2}:\d{2})?\s*/) else {
                return Window(name: "", start: nil, end: nil, text: line)
            }
            let start = Self.date(match.2, match.3)
            let end = match.5.flatMap { Self.date(match.4 ?? match.2, $0) }
            return Window(name: String(match.1), start: start, end: end, text: "")
        }
    }

    private static func date(_ day: Substring, _ time: Substring) -> Date? {
        let parts = (day.split(separator: "/") + time.split(separator: ":")).compactMap { Int($0) }
        guard parts.count == 5 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo") ?? .current
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))
    }

    var start: Date? { periods.compactMap(\.start).min() }
    /// 出席か遅刻として登録できる最後の時刻
    private var end: Date? { periods.filter { !$0.name.contains("欠席") }.compactMap(\.end).max() }
    var isOpen: Bool {
        guard state.isEmpty, let start, let end else { return false }
        return start <= .now && .now <= end
    }
    var isUpcoming: Bool { state.isEmpty && (start.map { $0 > .now } ?? false) }

    var day: String { start?.jpDay ?? title }
    /// 「2026/10/07 出席確認」のような決まった題名は、日付と同じことしか言っていない
    var note: String {
        guard start != nil else { return "" }
        let rest = title.replacing(/^\d{4}\/\d{2}\/\d{2}\s*/, with: "")
        return ["出席", "出席確認"].contains(rest) ? "" : rest
    }
}

struct CourseAttendance: Decodable {
    struct Total: Decodable, Hashable { let name: String; let count: Int }
    let records: [CourseAttendanceRecord]
    let totals: [Total]
    /// 出席の表がないときは、ページの内容をそのまま見せる
    let page: PlainPage
}

struct TimelinePost: Decodable, Hashable {
    let author, date, day: String
    let body: [TextRun]
    let hasMedia: Bool

    var dateText: String {
        guard let match = date.wholeMatch(of: /(\d{4})\/(\d{2})\/(\d{2}) (\d{1,2}):(\d{2})/), let year = Int(match.1),
              let value = Calendar(identifier: .gregorian).date(from: DateComponents(
                year: year, month: Int(match.2), day: Int(match.3), hour: Int(match.4), minute: Int(match.5))) else { return date.isEmpty ? day : date }
        // 今年でなければ年も添える
        return (Calendar(identifier: .gregorian).isDate(value, equalTo: .now, toGranularity: .year) ? "" : "\(year)年") + value.jpDateTime
    }
}

struct TimelinePage: Decodable {
    let exists, busy, hasMore, canWrite: Bool
    let posts: [TimelinePost]
}

extension Scripts {
    static let courseAttendance = coursePage + """
    const doc = await loadCourse('main .page-header');
    if (!doc) return null;
    const main = doc.querySelector('main');
    const table = [...main.querySelectorAll('table')].find(t => t.rows[0] && ['教材名', '状態'].every(n => [...t.rows[0].cells].some(c => tx(c) === n)));
    const records = [], totals = [];
    if (table) {
      const head = [...table.rows[0].cells].map(tx), at = n => head.findIndex(h => h.startsWith(n));
      const [name, state, limit, pass, ip, time, log] = ['教材名', '状態', '回数制限', 'パスワード', 'IPアドレス制限', '開始', '履歴'].map(at);
      for (const row of [...table.rows].slice(1)) {
        const c = row.cells, text = i => i >= 0 && c[i] ? tx(c[i]) : '';
        const a = c[name] && c[name].querySelector('a[href]'), h = log >= 0 && c[log] && c[log].querySelector('a[href]');
        if (/^合計/.test(text(name))) {
          for (const line of lines(c[state]).split('\\n')) { const m = line.match(/^(.+?)\\s*[:：]\\s*(\\d+)/); if (m) totals.push({ name: m[1].trim(), count: Number(m[2]) }); }
          continue;
        }
        if (c.length < 2 || !text(name)) continue;
        const path = e => { if (!e) return ''; const u = new URL(abs(e.getAttribute('href'))); return u.pathname + u.search; };
        records.push({ title: text(name).replace(/^[»≫]\\s*/, ''), href: path(a), state: text(state).replace(/^-$/, ''), limit: text(limit), password: text(pass), address: text(ip),
          windows: time >= 0 && c[time] ? lines(c[time]).split('\\n').map(s => s.trim()).filter(Boolean) : [],
          count: Number((text(log).match(/\\d+/) || [0])[0]), history: path(h) });
      }
    }
    return JSON.stringify({ records, totals, page: plain(main) });
    """

    /// 開いているコースのページから、タイムラインを読む
    static let timeline = common + rich + """
    const list = document.querySelector('.timeline-messages'), visible = e => !!e && getComputedStyle(e).display !== 'none' && (!e.parentElement || e.parentElement === document.body || visible(e.parentElement));
    const exists = !!list || [...document.querySelectorAll('h1,h2,h3,h4,h5')].some(h => h.textContent.trim() === 'タイムライン');
    if (!list) return JSON.stringify({ exists, busy: true, hasMore: false, canWrite: false, posts: [] });
    const acts = [...document.querySelectorAll('.timeline-action')];
    const busy = acts.some(a => [...a.querySelectorAll('img[src*="loading"]')].some(visible));
    const more = acts.flatMap(a => [...a.querySelectorAll('a')]).find(a => /もっと見る|過去の記録/.test(a.textContent) && visible(a));
    const area = document.querySelector('.timeline-post-form textarea');
    const posts = [...list.querySelectorAll('.timeline-message')].map(m => {
      const foot = m.querySelector('.timeline-message-foot'), spans = foot ? [...foot.children].map(e => e.textContent.trim()) : [];
      const stamp = spans.map(s => s.match(/^([^]*?)\\s*[:：]\\s*(\\d{4}\\/\\d{2}\\/\\d{2} \\d{1,2}:\\d{2})/)).find(Boolean);
      const body = m.cloneNode(true);
      body.querySelectorAll('.timeline-message-head, .timeline-message-foot, button, input, textarea, script, style').forEach(e => e.remove());
      const runs = rich(body);
      while (runs.length && !runs[runs.length - 1].text.trim()) runs.pop();
      if (runs.length) runs[runs.length - 1].text = runs[runs.length - 1].text.trimEnd();
      // 行の頭に残る空白と、3行以上の空きを詰める
      for (const r of runs) r.text = r.text.replace(/\\n +/g, '\\n').replace(/\\n{3,}/g, '\\n\\n');
      return { author: stamp ? stamp[1].trim() : '', date: stamp ? stamp[2] : '', day: spans[0] || '', body: runs, hasMedia: !!body.querySelector('img, video, audio, iframe, object, embed') };
    }).filter(p => p.body.length || p.hasMedia);
    return JSON.stringify({ exists, busy, hasMore: !!more, canWrite: !!area && !area.disabled && !/書き込みできません/.test(area.placeholder), posts });
    """

    static let olderTimeline = """
    const a = [...document.querySelectorAll('.timeline-action a')].find(a => /もっと見る|過去の記録/.test(a.textContent));
    if (!a) return false;
    a.click();
    return true;
    """
}

extension WebClassClient {
    func attendance(course: String) async throws -> CourseAttendance {
        try await read(CourseAttendance.self, Scripts.courseAttendance, ["path": "/webclass/course.php/\(course)/attendance", "course": course])
    }
}
