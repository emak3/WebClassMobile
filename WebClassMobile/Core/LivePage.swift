import SwiftUI
import WebKit

/// ページから読み取った部品。SwiftUI の部品に置き換えて表示する
struct PageBlock: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable { case heading, text, alert, control, table, image, media, embed, file, live }
    struct Cell: Decodable, Hashable { let head: String; let blocks: [PageBlock] }
    struct Row: Decodable, Hashable, Identifiable { let id: String; let cells: [Cell] }
    let id: String
    let kind: Kind
    var runs: [TextRun]?
    var control: PageControl?
    var rows: [Row]?
    var url: String?
    /// 動画か音声か
    var media: MediaKind?
    /// 埋め込みが置かれていたページと、そこでの大きさ
    var base: String?
    var width: Double?
    var height: Double?

    var text: String { (runs ?? []).map(\.text).joined() }
}

struct PageControl: Decodable, Hashable, Identifiable {
    enum Kind: String, Decodable { case text, number, date, time, multiline, password, radio, checkbox, select, file, button, link }
    struct Option: Decodable, Hashable { let value: String; let label: String }
    let id: String
    let kind: Kind
    let label: String
    let value: String
    let options: [Option]
    let disabled: Bool
    let maxLength: Int?
    /// 項目名がなく、表の行の内容を名前にしたもの。画面には行がそのまま出ているので、読み上げにだけ使う
    let namedByRow: Bool
    /// 押すと、ページが自分で確認を出す
    let asksItself: Bool

    /// 押すと内容が登録されたり消えたりするもの。押す前に確かめる
    var isConsequential: Bool {
        guard !asksItself, kind == .button || kind == .link else { return false }
        if label.contains(/確認表|通知書|検索|一覧|戻る|表示|ダウンロード/) { return false }
        return label.contains(/申請|登録|提出|送信|削除|確定|採点|回答|投稿|書き込|書込|保存|更新|変更|取消|取り消|実行|終了|参加|退出/)
    }
    var isDestructive: Bool { label.contains(/削除|取消|取り消/) }
}

/// 学務システムの一覧に付く、ページ送りと表示件数。1ページに収まるときは出さない
struct PagePager: Decodable, Equatable {
    let page, pages: Int
    /// 押せないときは nil
    let previous, next: String?
    let field, go: String
    let size: PageControl?
    let apply: String?
}

struct PageContent: Decodable, Equatable {
    /// 別のページに移ったことを見分ける印
    let token: String
    let title: String
    let ready: Bool
    let blocks: [PageBlock]
    var pager: PagePager?
}

/// WebClass や学務システムのページを裏で開いたまま、内容を読み取り、操作を本物の部品に伝える。
/// 送信の手順やページの検査は、元のページのものがそのまま働く
@Observable
final class LivePage {
    private(set) var content: PageContent?
    /// 操作に応じてページが変わるのを待っている
    private(set) var isWorking = true
    /// 入力した内容。ページが変わるまで、ページの値より優先する
    private(set) var edits: [String: String] = [:]
    var errorMessage: String?

    @ObservationIgnored private let view: () -> WKWebView?
    @ObservationIgnored private var last = ""
    @ObservationIgnored private var actedAt = Date.now
    @ObservationIgnored private var pushes: [String: Task<Void, Never>] = [:]

    init(view: @escaping () -> WKWebView?) { self.view = view }

    var webView: WKWebView? { view() }
    /// 図を大きく開くときのページの最小の幅。問題のページは、狭くすると別のページに移る
    @ObservationIgnored var leastWidth = 0.0

    func value(_ control: PageControl) -> String { edits[control.id] ?? control.value }

    /// 画面に出ている間、ページの変化を追いかける
    func follow() async {
        while !Task.isCancelled {
            await read()
            try? await Task.sleep(for: .milliseconds(content == nil || isWorking ? 250 : 800))
        }
    }

    private func read() async {
        guard let view = view(), view.url != nil else { return }
        let loading = view.isLoading
        guard let json = try? await view.callAsyncJavaScript(LivePageScripts.read, arguments: [:], in: nil, contentWorld: .defaultClient) as? String,
              let next = try? JSONDecoder().decode(PageContent.self, from: Data(json.utf8)) else { return }
        if json != last, next.ready || !next.blocks.isEmpty {
            // 移動の途中の空のページで、今の内容を消さない
            guard next.ready || content == nil else { return }
            last = json
            if content?.token != next.token { edits = [:] }
            content = next
            if !loading { isWorking = false }
        } else if !loading, next.ready, Date.now.timeIntervalSince(actedAt) > 1.2 {
            if content == nil { content = next }
            isWorking = false
        }
    }

    func set(_ control: PageControl, _ value: String) {
        edits[control.id] = value
        // 入力した順にページへ伝える
        let previous = pushes[control.id]
        previous?.cancel()
        pushes[control.id] = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            _ = await run(LivePageScripts.set, ["id": control.id, "value": value])
        }
    }

    func press(_ control: PageControl) async { await press(id: control.id) }

    /// 値を入れてから押す。ページ番号や表示件数を選んだら、すぐに移る
    func apply(_ value: String, to field: String, press button: String) async {
        guard !isWorking else { return }
        guard await run(LivePageScripts.set, ["id": field, "value": value]) else { return }
        await press(id: button)
    }

    func press(id: String) async {
        guard !isWorking else { return }
        begin()
        // 直前の入力が届く前に送信しない
        for task in pushes.values { await task.value }
        for (field, value) in edits { _ = await run(LivePageScripts.set, ["id": field, "value": value]) }
        guard await run(LivePageScripts.press, ["id": id]) else {
            isWorking = false
            errorMessage = "ページの内容が変わっていたため、操作できませんでした。もう一度お試しください。"
            return
        }
    }

    func attach(_ url: URL, to control: PageControl) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count <= 30_000_000 else {
            errorMessage = "ファイルを読み込めないか、大きすぎます(30 MB まで)。"
            return
        }
        guard await run(LivePageScripts.attach, ["id": control.id, "name": url.lastPathComponent, "data": data.base64EncodedString()]) else {
            errorMessage = "ページがファイルを受け付けませんでした。"
            return
        }
        edits[control.id] = url.lastPathComponent
    }

    /// 読み込みを始めたときや、戻るとき
    func begin() {
        actedAt = .now
        isWorking = true
    }

    private func run(_ script: String, _ arguments: [String: Any]) async -> Bool {
        (try? await view()?.callAsyncJavaScript(script, arguments: arguments, in: nil, contentWorld: .defaultClient) as? Bool) ?? false
    }
}

enum LivePageScripts {
    private static let shared = """
    const docs = [];
    const collect = w => { try { docs.push(w.document); for (let i = 0; i < w.frames.length; i++) collect(w.frames[i]); } catch {} };
    collect(window);
    const find = id => { for (const d of docs) { const e = d.querySelector('[data-swc="' + CSS.escape(id) + '"]'); if (e) return e; } return null; };
    const changed = (e, w) => { for (const t of ['input', 'change']) e.dispatchEvent(new w.Event(t, { bubbles: true })); };
    """

    static let read = EmbedScripts.math + EmbedScripts.embeds + """
    const skip = 'script,style,noscript,template,nav,header,footer,#navigation,#menu,#top-info,#ctx-bar,#side-nav,#drawer-overlay,#top-drawer,#tt-overlay,.textLengthInfo';
    const quiet = /^(ログアウト|印刷画面|メインメニューへ戻る|閉じる)$/, noise = /^(ログイン日時|All Rights Reserved|(\\[(前|次)のページ\\] ?)+$|\\( ?\\d+ ?\\)$|\\([A-Z]{3}\\d{3}[A-Z0-9]+\\)$)/;
    // 学務システムが文の後に付ける番号は、利用者には意味がない
    const clean = s => (s || '').replace(/\\[[A-Z]{3}\\d{6}[A-Z]\\]/g, '').replace(/[\\s\\u00a0]+/g, ' ').trim();
    const isGakumu = location.pathname.startsWith('/unias/');
    // 「授業アンケート入力 履修授業一覧画面」のような、画面の管理用の名前を省く
    const headline = s => isGakumu ? s.replace(/[\\s　]+\\S*画面$/, '') : s;
    let pager = null, pagerSeen = false;
    const isPager = n => {
      if (!isGakumu || !/^(DIV|UL|P|TABLE)$/.test(n.tagName) || !n.querySelector('[name=txtDispPage]') || !n.querySelector('[name=EPageSet]') || n.querySelector('h1,h2,h3,h4,a[href],textarea')) return false;
      return [...n.querySelectorAll('input,select,button')].every(e => e.type === 'hidden' || /^(txtDispPage|selCasePerPage|E(Previous|Next|First|Last|Top|PageSet|DispNumberSet))$/.test(e.name));
    };
    const readPager = n => {
      const get = x => n.querySelector('[name=' + x + ']'), on = e => e && !e.disabled ? name(e) : null;
      const count = clean(n.textContent).normalize('NFKC').match(/(\\d+) ?\\/ ?(\\d+)/), size = get('selCasePerPage'), apply = get('EDispNumberSet');
      if (pagerSeen) return;
      pagerSeen = true;
      if (!count || Number(count[2]) < 2) return;
      pager = { page: Number(count[1]), pages: Number(count[2]), previous: on(get('EPrevious')), next: on(get('ENext')), field: name(get('txtDispPage')), go: name(get('EPageSet')),
        size: size && apply ? { id: name(size), kind: 'select', label: '表示件数', value: String(size.selectedIndex), options: [...size.options].map((o, i) => ({ value: String(i), label: clean(o.textContent) + '件' })), disabled: false, maxLength: null, namedByRow: false, asksItself: false } : null,
        apply: apply ? name(apply) : null };
    };
    // 「1.」や「ア」のように、番号だけで中身のない選択肢
    const bare = s => /^[(（]?([0-9０-９]{1,2}|[A-Za-zａ-ｚＡ-Ｚア-コ①-⑳])[)）.．、:：]?$/.test(s);
    const shown = e => e.checkVisibility ? e.checkVisibility({ visibilityProperty: true }) : true;
    const roots = [], seen = new Set();
    const isFrameset = d => !!d.querySelector('frameset');
    const top = window;
    const gather = w => {
      try {
        const d = w.document;
        if (!isFrameset(d)) { if (d.body) roots.push(d); return; }
        for (const f of d.querySelectorAll('frame')) {
          if (f.name === 'button') continue;
          let open = false;
          try { open = !!f.contentWindow.document; } catch {}
          if (open) gather(f.contentWindow); else roots.push({ outside: f });
        }
      } catch {}
    };
    gather(top);
    let ready = true, serial = 0;
    const tokens = [], known = new Set();
    const name = (e, prefix) => {
      const root = e.ownerDocument.documentElement;
      if (!root.dataset.swct) { root.dataset.swct = Math.random().toString(36).slice(2, 10); root.dataset.swcn = '0'; }
      if (!e.dataset.swc) { root.dataset.swcn = String(Number(root.dataset.swcn) + 1); e.dataset.swc = root.dataset.swct + '-' + root.dataset.swcn; }
      return e.dataset.swc;
    };
    const isInput = e => /^(INPUT|SELECT|TEXTAREA|BUTTON)$/.test(e.tagName) && e.type !== 'hidden';
    const asks = e => /\\bconfirm\\s*\\(/.test((e.getAttribute('onclick') || '') + (e.type === 'submit' && e.form && e.form.getAttribute('onsubmit') || ''));
    const labelNodes = new Set(), rowNamed = new Set();
    const own = e => {
      const c = e.cloneNode(true);
      c.querySelectorAll('input,select,textarea,button,style,script:not([type^="math/"])').forEach(n => n.remove());
      return clean(flat(c));
    };
    // 番号の文字だけが見つかったときは、同じ枠や隣のマスから選択肢の文を足す
    const bodies = new Map();
    const withBody = (e, mark) => {
      if (!mark || !bare(mark)) return mark;
      const fields = 'input:not([type=hidden]),select,textarea,button';
      for (let n = e.parentElement; n && !/^(TR|TABLE|FORM|BODY|FIELDSET)$/.test(n.tagName); n = n.parentElement) {
        if (n.querySelectorAll(fields).length > 1) break;
        const text = own(n);
        if (text && text !== mark) { n.childNodes.forEach(c => labelNodes.add(c)); return text; }
      }
      const cell = e.closest('td'), table = cell && cell.closest('table');
      if (!table || [...table.rows].some(r => r.cells.length > 1 && [...r.cells].every(c => c.tagName === 'TH'))) return mark;
      const parts = [];
      for (let c = cell.nextElementSibling; c && !c.querySelector(fields); c = c.nextElementSibling) if (own(c)) { parts.push(own(c)); c.childNodes.forEach(x => labelNodes.add(x)); }
      return [mark, ...parts].join(' ');
    };
    const labelOf = e => {
      const text = labelText(e);
      if (e.type !== 'radio' && e.type !== 'checkbox') return text;
      if (!bodies.has(e)) bodies.set(e, withBody(e, text));
      return bodies.get(e);
    };
    const labelText = e => {
      const l = (e.labels && e.labels[0]) || e.closest('label');
      if (l && own(l)) { labelNodes.add(l); return own(l); }
      if (e.type === 'radio' || e.type === 'checkbox') {
        const parts = [];
        for (let n = e.nextSibling; n; n = n.nextSibling) {
          if (n.nodeType === 1 && (n.tagName === 'BR' || isInput(n) || n.querySelector('input,select,textarea,button'))) break;
          if (n.nodeType === 1 && /^(DIV|P|TABLE|UL|OL)$/.test(n.tagName)) break;
          if (n.nodeType === 1 || n.nodeType === 3) { parts.push(flat(n)); if (clean(n.textContent)) labelNodes.add(n); }
        }
        if (clean(parts.join(''))) return clean(parts.join(''));
        const row = e.closest('tr');
        if (row && row.querySelectorAll('input:not([type=hidden])').length === 1) { rowNamed.add(e); return [...row.cells].map(own).filter(Boolean).join('、'); }
      }
      return clean(e.getAttribute('aria-label') || e.placeholder || e.title || '');
    };
    // 絵だけのボタンは、絵の種類から名前を付ける
    const iconName = e => {
      const kinds = [...e.querySelectorAll('[class],use'), e].map(n => (n.getAttribute('class') || '') + ' ' + (n.getAttribute('href') || '')).join(' ');
      if (!/icon|fa-|\\bbi-/.test(kinds)) return '';
      for (const [rule, label] of [[/refresh|repeat|reload|arrow-clockwise|rotate/, '更新'], [/pencil|pen\\b|edit/, '書く'], [/trash|remove|delete/, '削除'], [/plus|add/, '追加'], [/search/, '検索'], [/download/, 'ダウンロード'], [/cog|gear|setting|slider|filter/, '条件'], [/paperclip|attach/, '添付'], [/menu-|caret|chevron-down|ellipsis|option/, 'メニュー']])
        if (rule.test(kinds)) return label;
      return '名前のないボタン';
    };
    const buttonName = e => clean(e.tagName === 'INPUT' ? (e.type === 'image' ? e.alt || e.title : e.value) : clean(e.innerText) || own(e) || e.textContent)
      || clean(e.title || e.getAttribute('aria-label') || [...e.querySelectorAll('img')].map(i => i.alt).join(' '))
      || iconName(e);
    const build = root => {
      const out = [];
      let runs = [], alert = false;
      const push = b => { b.id = b.id0 || 'b' + serial++; out.push(b); };
      const flush = () => {
        while (runs.length && !runs[0].text.trim()) runs.shift();
        while (runs.length && !runs[runs.length - 1].text.trim()) runs.pop();
        if (runs.length) {
          runs[0].text = runs[0].text.trimStart(); runs[runs.length - 1].text = runs[runs.length - 1].text.trimEnd();
          for (const r of runs) r.text = r.text.replace(/\\[[A-Z]{3}\\d{6}[A-Z]\\]/g, '');
          const all = runs.map(r => r.text).join('').replace(/^・/, '').trim();
          // 画面の番号と名前だけの行
          if (isGakumu && /^(\\([A-Z]{3}\\d{3}[A-Z0-9]+\\)|\\S*画面)$/.test(all)) { runs = []; return; }
          if (!noise.test(all) && !quiet.test(all) && /[^\\s|/\\-–>»・]/.test(all)) push({ kind: alert ? 'alert' : 'text', runs });
        }
        runs = [];
      };
      const put = (text, href) => {
        const last = runs[runs.length - 1];
        if (!last && !text.trim()) return;
        if (last && last.href === href) last.text += text; else runs.push({ text, href });
      };
      const control = e => {
        const type = e.type || '', base = { id: name(e), label: '', value: '', options: [], disabled: !!e.disabled, maxLength: null, namedByRow: false, asksItself: asks(e) };
        if (e.tagName === 'BUTTON' || /^(button|submit|image|reset)$/.test(type)) {
          const label = buttonName(e);
          if (!label || quiet.test(label)) return;
          return { ...base, kind: 'button', label };
        }
        if (type === 'radio') {
          const key = (e.form ? name(e.form) : '') + '|' + e.name;
          const group = [...e.ownerDocument.querySelectorAll('input[type=radio]')].filter(r => r.name === e.name && r.form === e.form && shown(r));
          const chosen = group.find(r => r.checked), text = labelOf(e);
          // 表の行ごとに1つずつ置かれた選択肢は、その行で選べるようにする
          if (rowNamed.has(e)) return { ...base, id: name(group[0]), kind: 'radio', value: chosen ? name(chosen) : '', namedByRow: true, options: [{ value: name(e), label: text }] };
          if (known.has(key)) return;
          known.add(key);
          return { ...base, kind: 'radio', value: chosen ? name(chosen) : '', disabled: group.every(r => r.disabled),
                   options: group.map((r, i) => ({ value: name(r), label: labelOf(r) || '選択肢 ' + (i + 1) })) };
        }
        base.label = labelOf(e);
        if (type === 'checkbox') return { ...base, namedByRow: rowNamed.has(e), kind: 'checkbox', value: e.checked ? '1' : '' };
        if (type === 'file') return { ...base, kind: 'file', value: e.files && e.files[0] ? e.files[0].name : '' };
        if (e.tagName === 'SELECT') return { ...base, kind: 'select', value: String(e.selectedIndex), options: [...e.options].map((o, i) => ({ value: String(i), label: clean(o.textContent) || '未選択' })) };
        if (!/^(text|search|email|url|tel|number|date|time|datetime-local|month|password|textarea)$/.test(type)) return;
        return { ...base, kind: e.tagName === 'TEXTAREA' ? 'multiline' : type === 'password' || type === 'number' || type === 'date' || type === 'time' ? type : 'text', value: e.value,
                 disabled: e.disabled || e.readOnly, maxLength: e.maxLength > 0 ? e.maxLength : null };
      };
      const isData = t => {
        if (t.querySelector('table')) return false;
        const rows = [...t.rows];
        return rows.some(r => r.cells.length > 1) && (rows.length > 1 || !!t.caption || !!t.querySelector('th'));
      };
      const table = t => {
        let heads = [];
        const rows = [];
        for (const r of t.rows) {
          if (!shown(r)) continue;
          const cells = [...r.cells];
          if (cells.length > 1 && cells.every(c => c.tagName === 'TH')) { heads = cells.flatMap(c => Array(c.colSpan || 1).fill(clean(c.textContent))); continue; }
          let pair = '', column = 0;
          const list = [];
          for (const c of cells) {
            const at = column; column += c.colSpan || 1;
            if (c.tagName === 'TH' && cells.length > 1) { pair = clean(c.textContent); continue; }
            const blocks = build(c);
            if (blocks.length) list.push({ head: pair || heads[at] || '', blocks });
            pair = '';
          }
          if (list.length) rows.push({ id: 'r' + serial++, cells: list });
        }
        if (!rows.length) return;
        if (t.caption && clean(t.caption.textContent)) push({ kind: 'heading', runs: [{ text: clean(t.caption.textContent), href: null }] });
        push({ kind: 'table', rows });
      };
      const embed = n => {
        const b = embedBlock(n, name);
        if (b) { flush(); push(b); }
      };
      const walk = (node, href) => {
        for (const n of [...node.childNodes]) {
          if (labelNodes.has(n)) { if (n.nodeType === 1 && n.querySelector('input,select,textarea,button')) for (const e of n.querySelectorAll('input,select,textarea,button')) if (isInput(e) && !seen.has(e)) emit(e); continue; }
          if (n.nodeType === 3) { put(n.nodeValue.replace(/[\\s\\u00a0]+/g, ' '), href); continue; }
          const formula = n.nodeType === 1 && shown(n.tagName === 'SCRIPT' ? n.parentElement : n) ? mathOf(n) : null;
          if (formula !== null) { put(formula, href); continue; }
          if (n.nodeType !== 1 || n.matches(skip)) continue;
          if (n.tagName === 'BR') { put('\\n', href); continue; }
          if (!shown(n)) continue;
          if (isInput(n)) { emit(n); continue; }
          if (/^H[1-6]$/.test(n.tagName) && !n.querySelector('input,select,textarea,button,a[href],table')) {
            flush();
            const text = headline(clean(flat(n)));
            if (text) push({ kind: 'heading', runs: [{ text, href: null }] });
            continue;
          }
          if (isPager(n)) { flush(); readPager(n); continue; }
          if (n.tagName === 'TABLE' && isData(n)) { flush(); table(n); continue; }
          if (n.tagName === 'IMG') {
            if (n.complete && n.naturalWidth > 48 && n.naturalHeight > 48 && n.getBoundingClientRect().width > 48 && !/logo/i.test(n.src)) { flush(); push({ kind: 'image', url: n.src, runs: [{ text: clean(n.alt), href: null }] }); }
            continue;
          }
          if (n.tagName === 'IFRAME' || n.tagName === 'FRAME') {
            let d = null;
            try { d = n.contentDocument; } catch {}
            const box = n.getBoundingClientRect(), raw = n.getAttribute('src') || '';
            if (d && d.body && !mediaKind(n.src, '') && !isDocument(n.src, '')) { if (box.width > 1 && box.height > 1) { flush(); tokens.push(d); walk(d.body, null); flush(); } }
            else embed(n);
            continue;
          }
          if (/^(CANVAS|VIDEO|AUDIO|OBJECT|EMBED|SVG)$/i.test(n.tagName)) { embed(n); continue; }
          // スクリプトで動く部品には行き先がないので、押せる見た目かどうかで見分ける
          const clicky = !(n.tagName === 'A' && n.hasAttribute('href')) && /^(A|SPAN|DIV|P|LI|I|B)$/.test(n.tagName) && getComputedStyle(n).cursor === 'pointer'
            && !(n.parentElement && getComputedStyle(n.parentElement).cursor === 'pointer') && !n.querySelector('input,select,textarea,button,a[href],table') && clean(n.textContent).length <= 40;
          if (n.tagName === 'A' && (n.hasAttribute('href') || n.onclick) || clicky) {
            const label = buttonName(n).replace(/^[»≫>\\s]+/, ''), raw = n.getAttribute('href') || '';
            if (!label || quiet.test(label) || /logout/i.test(raw)) continue;
            if (n.href && /^https?:/.test(n.href) && n.host !== location.host || /^(mailto|tel):/.test(raw)) { put(label, n.href); continue; }
            flush();
            push({ kind: 'control', control: { id: name(n), kind: 'link', label, value: '', options: [], disabled: n.classList.contains('disabled'), maxLength: null, namedByRow: false, asksItself: asks(n) } });
            continue;
          }
          const block = !/^(SPAN|B|STRONG|I|EM|U|FONT|SMALL|SUB|SUP|LABEL|ABBR|CODE|TT|INS|DEL|MARK|BIG|A)$/.test(n.tagName);
          const warns = block && n.matches('.errormessage,.alert,.error,.alert-danger,.alert-warning');
          if (block) flush();
          const before = alert;
          if (warns) alert = true;
          if (n.tagName === 'LI' && !n.querySelector('input,select,textarea,button,a[href],table')) put('・', null);
          walk(n, href);
          if (block) flush();
          alert = before;
        }
      };
      const emit = e => {
        if (seen.has(e) || !(shown(e) || e.type === 'file' && e.labels && e.labels[0] && shown(e.labels[0]))) return;
        seen.add(e);
        const c = control(e);
        if (!c) return;
        flush();
        // 欄のすぐ前に書かれた項目名が欄の名前と同じなら、一度だけ見せる
        const before = out[out.length - 1];
        if (c.label && before && before.kind === 'text' && clean(before.runs.map(r => r.text).join('')).replace(/[:：]$/, '') === c.label) out.pop();
        // 名前のない欄は、すぐ前の短い文を項目名にする
        if (!c.label && /^(text|number|date|time|multiline|select|file)$/.test(c.kind) && before && before.kind === 'text') {
          const text = clean(before.runs.map(r => r.text).join(''));
          if (text.length <= 30 && !/[。？?！!]$/.test(text)) { c.label = text.replace(/[:：]$/, ''); out.pop(); }
        }
        push({ kind: 'control', control: c });
      };
      // 項目名を先に決め、文章として二重に出さない
      for (const e of root.querySelectorAll('input,select,textarea')) if (isInput(e) && !/^(button|submit|image|reset)$/.test(e.type)) labelOf(e);
      walk(root, null);
      flush();
      return out;
    };
    let blocks = [];
    for (const d of roots) {
      if (d.outside) { const b = embedBlock(d.outside, name); if (b) blocks.push({ ...b, id: b.id0 || 'b' + serial++ }); continue; }
      if (d.readyState !== 'complete') ready = false;
      tokens.push(d);
      // タイムラインは教材の一覧と同じページにあるので、その部分だけを読む
      let root = d.body;
      if (d.location.hash === '#timeline') {
        let part = [...d.querySelectorAll('h1,h2,h3,h4,h5')].find(h => clean(h.textContent) === 'タイムライン');
        while (part && part.parentElement && part.parentElement !== d.body && !part.parentElement.querySelector('.cl-contentsList_listGroupItem')) part = part.parentElement;
        if (part && part.children.length) root = part;
      }
      blocks = blocks.concat(build(root));
    }
    await Promise.all(later);
    for (const d of tokens) name(d.documentElement);
    return JSON.stringify({ token: tokens.map(d => d.documentElement.dataset.swct).join('/'), title: clean(document.title), ready, blocks, pager });
    """

    /// 選択肢は、選んだものの印を value で受け取る
    static let set = shared + """
    const e = find(id);
    if (!e) return false;
    const w = e.ownerDocument.defaultView;
    if (e.type === 'radio') { const r = find(value); if (!r || r.type !== 'radio' || r.name !== e.name) return false; if (!r.checked) r.click(); return true; }
    if (e.type === 'checkbox') { if (e.checked !== (value === '1')) e.click(); return true; }
    if (e.type === 'file') return true;
    if (e.tagName === 'SELECT') { const i = Number(value); if (e.selectedIndex !== i) { e.selectedIndex = i; changed(e, w); } return true; }
    if (e.value === value) return true;
    const proto = e.tagName === 'TEXTAREA' ? w.HTMLTextAreaElement.prototype : w.HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, value);
    changed(e, w);
    return true;
    """

    static let press = shared + """
    const e = find(id);
    if (!e || e.disabled) return false;
    // 確認の画面が出ると処理が止まるので、呼び出しを先に終える
    setTimeout(() => e.click(), 0);
    return true;
    """

    static let attach = shared + """
    const e = find(id);
    if (!e || e.type !== 'file') return false;
    const w = e.ownerDocument.defaultView;
    const bytes = Uint8Array.from(atob(data), c => c.charCodeAt(0));
    const transfer = new w.DataTransfer();
    transfer.items.add(new w.File([bytes], name));
    e.files = transfer.files;
    changed(e, w);
    return e.files.length === 1;
    """
}
