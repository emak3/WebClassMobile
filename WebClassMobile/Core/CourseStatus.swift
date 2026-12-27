import Foundation

/// WebClass の「課題実施状況一覧」。1年度分の、コースごとの課題
struct CourseStatusList: Decodable {
    struct Course: Decodable, Identifiable {
        let id, name: String
        let items: [Item]
    }
    struct Item: Decodable, Identifiable {
        let id, title: String
        /// 締切と実施日。「2026-10-14 10:29:43」の形で、ないときは空
        let end, answered: String
        /// 合格点。決められていない教材では nil
        let border: Double?
        /// 最高点。先生が見せない設定のときと、まだ点がないときは nil
        let score: Double?
        /// 実施したかを記録しない、無記名のアンケート
        let isAnonymous: Bool

        var endDate: Date? { Self.date(end) }
        var answeredDate: Date? { Self.date(answered) }
        /// 合格点がある教材だけ、合格か不合格かが決まる
        var isPassed: Bool? {
            guard let border, let score else { return nil }
            return score >= border
        }
        /// WebClass の「合格/回答済み」と「不合格/未実施/未回答」と同じ分け方。無記名のものはどちらでもない
        var isDone: Bool? { isAnonymous ? nil : isPassed ?? !answered.isEmpty }

        private static func date(_ text: String) -> Date? {
            try? Date(text, strategy: Date.ParseStrategy(
                format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits):\(second: .twoDigits)",
                locale: Locale(identifier: "en_US_POSIX"), timeZone: TimeZone(identifier: "Asia/Tokyo")!))
        }
    }
    let years: [Int]
    let year: Int
    let courses: [Course]
    /// 読めなかったコースの数
    let failed: Int
}

extension WebClassClient {
    /// `year` が nil なら一番新しい年度
    func courseStatus(year: Int?) async throws -> CourseStatusList {
        try await read(CourseStatusList.self, Scripts.courseStatus, ["year": year ?? 0])
    }
}

private extension Scripts {
    /// arguments: year。一覧のページが使っているのと同じデータを読む
    static let courseStatus = """
    const get = async path => {
      const r = await fetch('/webclass/ip_mods.php/plugin/score_summary_table/' + path, { credentials: 'same-origin', headers: { Accept: 'application/json' } });
      if (!r.ok) throw new Error('status ' + r.status);
      return r.json();
    };
    const all = await get('courses');
    if (!Array.isArray(all)) return null;
    const years = [...new Set(all.map(c => Number(c.year)).filter(y => y > 0))].sort((a, b) => b - a);
    const wanted = years.includes(year) ? year : years[0] || 0;
    const list = all.filter(c => Number(c.year) === wanted), courses = [];
    let failed = 0;
    const number = v => v === null || v === undefined || v === '' || isNaN(Number(v)) ? null : Number(v);
    for (let i = 0; i < list.length; i += 4) {
      courses.push(...await Promise.all(list.slice(i, i + 4).map(async c => {
        let rows = [];
        try { rows = await get('contents?group_id=' + encodeURIComponent(c.group_id)); } catch { failed++; }
        const items = (Array.isArray(rows) ? rows : []).flatMap(e => (e.scores || []).slice(0, 1).map(s => ({
          id: String(e.contents_id), title: String(e.contents_name || ''), end: e.end_date || '', answered: s.answer_datetime || '',
          border: e.hidden_score ? null : number(e.border), score: e.hidden_score ? null : number(s.max_score),
          isAnonymous: !!(e.enquete && e.enquete.anonymous)
        })));
        return { id: String(c.group_id), name: String(c.group_name || ''), items };
      })));
    }
    if (failed && failed === list.length) return null;
    return JSON.stringify({ years, year: wanted, courses, failed });
    """
}
