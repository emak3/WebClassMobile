import Foundation

/// 出題分野ごとの成績
struct AreaScores: Decodable {
    struct Row: Decodable, Hashable, Identifiable {
        let name, average, lowest, highest, total, rate: String
        var id: String { name }
        /// 正答率(0〜100)
        var percent: Double? { Double(rate.replacing("%", with: "")) }
    }
    let rows: [Row]
    let total: Row?
}

/// 名前を選んで開く、SCORM の成績と学習カルテ
struct ChoicePage: Decodable {
    struct Choice: Decodable, Hashable, Identifiable {
        let id, name: String
    }
    let choices: [Choice]
    let page: PlainPage
}

struct ManualPage: Decodable {
    struct Section: Decodable, Hashable { let title: String; let body: [TextRun] }
    let sections: [Section]
    let files: [Attachment]
}

struct AccountPage: Decodable {
    struct Entry: Decodable, Hashable { let name, value: String }
    struct Setting: Decodable, Hashable, Identifiable {
        struct Option: Decodable, Hashable, Identifiable { let value, name: String; var id: String { value } }
        let id, name: String
        let options: [Option]
        var value: String
    }
    let entries: [Entry]
    let settings: [Setting]
}

struct OpenCourses: Decodable {
    struct Entry: Decodable, Hashable, Identifiable { let id, title, memo, info, url: String }
    struct Group: Decodable, Hashable { let title: String; let courses: [Entry] }
    let years: [TermOption]
    let groups: [Group]
}

extension WebClassClient {
    func areaScores(course: String, from start: Date, to end: Date) async throws -> AreaScores {
        let calendar = Calendar(identifier: .gregorian)
        let (a, b) = (calendar.dateComponents([.year, .month, .day], from: start), calendar.dateComponents([.year, .month, .day], from: end))
        return try await read(AreaScores.self, Scripts.areaScores, [
            "path": "/webclass/course.php/\(course)/area-score", "course": course,
            "start": [a.year!, a.month!, a.day!], "end": [b.year!, b.month!, b.day!],
        ])
    }
    func scormScores(course: String, choice: String?) async throws -> ChoicePage {
        try await read(ChoicePage.self, Scripts.scormScores, ["course": course, "choice": choice ?? ""])
    }
    func carte(course: String, choice: String?) async throws -> ChoicePage {
        try await read(ChoicePage.self, Scripts.carte, ["course": course, "choice": choice ?? ""])
    }
    func manual() async throws -> ManualPage { try await read(ManualPage.self, Scripts.manual, [:]) }
    func account() async throws -> AccountPage { try await read(AccountPage.self, Scripts.account, [:]) }
    /// 画面表示の設定だけを変える。保存した後のページを返す
    func saveAccount(_ settings: [AccountPage.Setting]) async throws -> AccountPage {
        let values = Dictionary(uniqueKeysWithValues: settings.map { ($0.id, $0.value) })
        return try await read(AccountPage.self, Scripts.saveAccount, ["values": values], retries: false)
    }
    func openCourses(year: String?) async throws -> OpenCourses {
        try await read(OpenCourses.self, Scripts.openCourses, ["year": year ?? ""])
    }
}

private extension Scripts {
    static let enter = coursePage + """
    if (typeof course === 'string') await fetch('/webclass/course.php/' + course + '/login', { credentials: 'same-origin' });
    """

    /// arguments: path, course, start, end
    static let areaScores = coursePage + """
    const first = await loadCourse('form[name=condition]');
    if (!first) return null;
    const form = first.querySelector('form[name=condition]'), data = new URLSearchParams();
    for (const [key, value] of [['start', start], ['end', end]]) ['year', 'month', 'day'].forEach((part, i) => {
      // 選べる年より前や後は、端の年に寄せる
      const list = [...(form.elements[key + '[' + part + ']']?.options || [])].map(o => Number(o.value)).filter(n => n > 0);
      const v = list.length ? Math.min(Math.max(value[i], Math.min(...list)), Math.max(...list)) : value[i];
      data.set(key + '[' + part + ']', String(v));
    });
    data.set('re_display', '再表示');
    const doc = await load(form.getAttribute('action') || path, { method: 'POST', body: data });
    if (!doc.querySelector('main')) return null;
    const table = [...doc.querySelectorAll('main table')].find(t => /正答率/.test(tx(t.rows[0])));
    const row = tr => { const c = [...tr.cells].map(tx); return { name: c[0] || '', average: c[1] || '', lowest: c[2] || '', highest: c[3] || '', total: c[4] || '', rate: c[5] || '' }; };
    const foot = table && table.querySelector('tfoot tr');
    return JSON.stringify({ rows: table ? [...table.querySelectorAll('tbody tr')].map(row) : [], total: foot ? row(foot) : null });
    """

    /// arguments: course, choice
    static let scormScores = enter + """
    let doc = await load('/webclass/scormResultView.php');
    const select = doc.querySelector('select[name=resultViewScorm]');
    if (!select) return null;
    const choices = [...select.options].filter(o => o.value).map(o => ({ id: o.value, name: tx(o) }));
    if (choice) {
      const data = new URLSearchParams(new FormData(select.form));
      data.set('resultViewScorm', choice);
      doc = await load(new URL(select.form.getAttribute('action'), location.origin + '/webclass/').href, { method: 'POST', body: data });
    }
    const box = doc.querySelector('.content');
    return JSON.stringify({ choices, page: choice && box ? plain(box) : { message: '', tables: [], hasForm: false } });
    """

    static let carte = enter + """
    const doc = await load(choice || '/webclass/carte.php'), none = /利用できるカルテはありません/.test(tx(doc.body));
    if (!choice && !/カルテ/.test(tx(doc.body))) return null;
    const choices = choice || none ? [] : [...doc.querySelectorAll('a[href]')].filter(a => /carte/.test(a.getAttribute('href')) && tx(a))
      .map(a => ({ id: new URL(a.getAttribute('href'), location.origin + '/webclass/').href, name: tx(a).replace(/^»\\s*/, '') }));
    return JSON.stringify({ choices, page: choice || !none && !choices.length ? plain(doc.body) : { message: '', tables: [], hasForm: false } });
    """

    static let manual = coursePage + """
    const main = (await load('/webclass/user.php/manual')).querySelector('main');
    if (!main) return null;
    const files = [...main.querySelectorAll('.downloadable a[href], a[href*="/manual/download/"]')].map(a => ({ name: tx(a).replace(/^»\\s*/, ''), url: abs(a.getAttribute('href')) }));
    main.querySelectorAll('.downloadable').forEach(e => e.remove());
    const sections = [];
    for (const e of main.querySelectorAll('h2, h3, h4, p, ul, ol')) {
      if (e.parentElement.closest('ul, ol, p')) continue;
      if (/^H/.test(e.tagName)) { sections.push({ title: tx(e), body: [] }); continue; }
      if (!sections.length) sections.push({ title: '', body: [] });
      const last = sections[sections.length - 1];
      if (last.body.length) last.body.push({ text: '\\n', href: null });
      last.body.push(...rich(e));
    }
    return JSON.stringify({ files: files.filter((f, i) => files.findIndex(x => x.url === f.url) === i), sections: sections.filter(s => s.body.length) });
    """

    static let accountPage = coursePage + """
    const readAccount = doc => {
      const form = doc.querySelector('form[name=psnalacccountedit]');
      if (!form) return null;
      const entries = [], settings = [];
      for (const group of form.querySelectorAll('.form-group')) {
        const label = tx(group.querySelector('.control-label')).replace(/\\s*\\*$/, ''), radios = [...group.querySelectorAll('input[type=radio]')];
        if (radios.length) {
          settings.push({ id: radios[0].name, name: label, value: (radios.find(r => r.checked) || radios[0]).value,
            options: radios.map(r => ({ value: r.value, name: tx(group.querySelector('label[for="' + r.id + '"]')) || r.value })) });
          continue;
        }
        const box = (group.querySelector('.form-control-static') || group.querySelector('[class*=col-sm-9]'))?.cloneNode(true);
        if (!box || /パスワード/.test(label)) continue;
        box.querySelectorAll('.attention, input, script').forEach(e => e.remove());
        if (tx(box)) entries.push({ name: label, value: tx(box) });
      }
      return JSON.stringify({ entries, settings });
    };
    const config = '/webclass/user.php/config';
    """
    static let account = accountPage + "return readAccount(await load(config));"
    /// arguments: values。ほかの欄は、ページに入っている値のまま送る
    static let saveAccount = accountPage + """
    const form = (await load(config)).querySelector('form[name=psnalacccountedit]');
    if (!form) return null;
    const data = new URLSearchParams(new FormData(form));
    for (const [key, value] of Object.entries(values)) if (form.querySelector('input[type=radio][name="' + key + '"]')) data.set(key, value);
    const button = form.querySelector('input[type=submit][name=u_edit]');
    data.set('u_edit', button ? button.value : '更新');
    await load(form.getAttribute('action'), { method: 'POST', body: data });
    return readAccount(await load(config));
    """

    static let openCourses = coursePage + """
    const path = '/webclass/index.php/courses/?mode=list';
    let doc = await load(path);
    const wanted = year, form = doc.querySelector('form[name=condition]');
    if (!form) return null;
    if (wanted) {
      const data = new URLSearchParams(new FormData(form));
      data.set('year', wanted);
      doc = await load(form.getAttribute('action'), { method: 'POST', body: data });
    }
    const tree = doc.querySelector('course-tree'), json = tree ? tree.getAttribute('course_tree_json') : null;
    if (json === null) return null;
    const groups = [], text = html => { const e = document.createElement('div'); e.innerHTML = new DOMParser().parseFromString(String(html || ''), 'text/html').body.innerHTML; return tx(e); };
    // 科目の区分は何段かに分かれることがあるので、見出しをつなげて1段にする
    const walk = (nodes, titles) => Object.values(nodes || {}).forEach(n => {
      const names = n.title ? [...titles, text(n.title)] : titles;
      const courses = Object.values(n.courses || {}).map(c => ({ id: String(c.id), title: text(c.title), memo: text(c.memo), info: text(c.class_info), url: abs(c.open_url) }));
      if (courses.length) groups.push({ title: names.join(' '), courses });
      walk(n.children, names);
    });
    walk(JSON.parse(json || '[]'), []);
    return JSON.stringify({ groups,
      years: [...(doc.querySelector('select[name=year]')?.options || [])].map(o => ({ value: o.value, label: tx(o), selected: o.selected })) });
    """
}
