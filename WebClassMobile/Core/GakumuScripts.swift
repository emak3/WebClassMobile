/// 学務システムのページを裏で開き、必要な部分だけを読み取るスクリプト。
/// 画面を進めるたびに一度きりの合言葉が変わるため、毎回メニューの入口から順に進む。
enum GakumuScripts {
    /// どの処理の前にも置く共通部分。body は最後に値を返す
    static func wrap(_ body: String) -> String {
        """
        const fail = (kind, text) => { const e = new Error(text || kind); e.kind = kind; throw e; };
        const text = el => {
          if (!el) return '';
          const c = el.cloneNode(true);
          c.querySelectorAll('br').forEach(b => b.replaceWith('\\u0001'));
          c.querySelectorAll('script,style').forEach(s => s.remove());
          return c.textContent.replace(/[\\s\\u00a0]+/g, ' ').split('\\u0001').map(s => s.trim()).join('\\n').trim();
        };
        const half = s => s.replace(/[\\uFF10-\\uFF19\\uFF21-\\uFF3A\\uFF41-\\uFF5A]/g, c => String.fromCharCode(c.charCodeAt(0) - 0xFEE0));
        const parse = async response => {
          const d = new DOMParser().parseFromString(await response.text(), 'text/html');
          const title = d.title.trim();
          if (title.startsWith('システムエラー')) {
            const message = text(d.querySelector('form')) || text(d.body);
            if (message.includes('UNM000910E') || message.includes('ログアウト')) fail('login');
            fail('site', message.replace(/\\[UNM\\w+\\]/g, '').split('\\n').filter(Boolean).slice(0, 2).join('\\n').slice(0, 200));
          }
          // iPhone には、ログインが切れたときも「エラーが発生したため、トップに戻り…」というページが返る。
          // 本当のエラーと見分けられないので、ログインし直してから判断する
          if (title === 'Error') fail('lost');
          if (!response.ok) fail('site', '学務システムを開けませんでした(' + response.status + ')。');
          d.isLogin = !!d.querySelector('input[name="pwdPsw"]');
          return d;
        };
        const send = async (url, options) => {
          let response;
          try { response = await fetch(url, { credentials: 'same-origin', cache: 'no-store', signal: AbortSignal.timeout(30000), ...options }); }
          catch (e) { fail('network'); }
          return parse(response);
        };
        const visit = async path => { const d = await send(path); if (d.isLogin) fail('login'); return d; };
        const press = async (d, button, values) => {
          const form = d.forms[0], el = form && form.querySelector(`[name="${button}"]`);
          if (!el) fail('page');
          const body = new URLSearchParams(new FormData(form));
          for (const [k, v] of Object.entries(values || {})) body.set(k, v);
          if (el.type === 'image') { body.append(button + '.x', '5'); body.append(button + '.y', '5'); } else body.append(button, el.value);
          return send(new URL(form.getAttribute('action'), location.href), { method: 'POST', body });
        };
        const step = async (d, button, values) => { const n = await press(d, button, values); if (n.isLogin) fail('login'); return n; };
        const message = d => text(d.querySelector('.errormessage')).replace(/\\[UNM\\w+\\]/g, '').trim();
        const table = (d, caption) => [...d.querySelectorAll('table')].find(t => t.caption && text(t.caption).startsWith(caption));
        const cells = tr => [...tr.children].filter(c => c.tagName === 'TD');
        const notice = d => {
          const runs = [], root = d.querySelector('.academy_listinformation');
          const add = (t, strong, url) => {
            const last = runs[runs.length - 1];
            if (last && last.strong === strong && last.url === url) last.text += t; else runs.push({ text: t, strong, url });
          };
          const walk = (node, strong, url) => {
            if (node.nodeType === 3) { const t = node.nodeValue.replace(/[\\s\\u00a0]+/g, ' '); if (t.trim()) add(t.trim(), strong, url); return; }
            if (node.nodeType !== 1) return;
            if (node.tagName === 'BR') return add('\\n', false, '');
            const color = node.style && node.style.color;
            for (const c of node.childNodes) walk(c, strong || color === 'red' || /^(B|STRONG)$/.test(node.tagName), node.tagName === 'A' ? node.getAttribute('href') || '' : url);
          };
          if (root) walk(root, false, '');
          if (runs.length) { runs[0].text = runs[0].text.replace(/^\\s+/, ''); }
          return { runs: runs.filter(r => r.text) };
        };
        const isMenu = d => !!d.querySelector('form[name^="CMA020"]');
        try {
          const main = async () => { \(body) };
          return JSON.stringify({ value: await main() });
        } catch (e) {
          return JSON.stringify({ kind: e.kind || 'page', message: e.kind ? e.message : String(e) });
        }
        """
    }

    /// 利用者が入力した ID とパスワードで、学務システムのログインページにログインする
    static let login = wrap("""
    const page = await send('CMA010.do');
    if (!page.isLogin) fail('page');
    // ログインボタンはページのスクリプトが後から作るので、押したときと同じ値を足して送る
    const form = page.forms[0], body = new URLSearchParams(new FormData(form));
    body.set('txtUsrId', user); body.set('pwdPsw', password); body.set('ELogin.x', '5'); body.set('ELogin.y', '5');
    const d = await send(new URL(form.getAttribute('action'), location.href), { method: 'POST', body });
    if (isMenu(d)) return notice(d);
    if (message(d)) fail('rejected', message(d));
    // 失敗しても理由が書かれないことがある
    if (d.isLogin) fail('rejected', 'ログインできませんでした。ユーザー ID とパスワードを確認してください。');
    fail('page');
    """)

    static let menu = wrap("""
    const d = await visit('CMA020PCT01Action.do');
    if (!isMenu(d)) fail('page');
    return notice(d);
    """)

    static let logout = wrap("await send('UnLogout'); return true;")

    private static let attendancePage = """
    const d = await visit('AAA030.do?REQ_PRFR_MNU_ID=MNUIDSTD010605');
    """

    static let attendance = wrap(attendancePage + """
    const courses = [];
    let t = table(d, '履修授業情報'), page = d;
    if (!t) { if (message(d)) return { period: '', courses }; fail('page'); }
    for (let n = 0; n < 5 && t; n++) {
      for (const tr of t.querySelectorAll('tr')) {
        const c = cells(tr), key = tr.querySelector('[name$=".ereferIndex"]');
        if (!key || c.length < 9) continue;
        const slots = text(c[7]).split('\\n'), counts = text(c[8]).split('\\n');
        courses.push({
          key: key.value, code: text(c[1]), term: text(c[2]), name: half(text(c[4])), teacher: text(c[6]).replace(/\\n/g, '、') || text(c[5]),
          slots: slots.map((s, i) => {
            const parts = half(s).split('/'), m = (counts[i] || '').match(/(\\d+)\\s*\\/\\s*(\\d+)/);
            return { term: parts.length > 1 ? parts[0] : '', slot: parts[parts.length - 1], attended: m ? +m[1] : 0, held: m ? +m[2] : 0 };
          }).filter(s => s.slot || s.held),
        });
      }
      const next = page.querySelector('input[name="ENext"]');
      if (!next || next.disabled) break;
      page = await step(page, 'ENext'); t = table(page, '履修授業情報');
    }
    const period = d.querySelector('[name="lblFcyStrmStdAtnRat"]');
    return { period: period ? period.value : '', courses };
    """)

    /// 授業を1つ選び、日ごとの出欠を読む
    static let attendanceRecords = wrap(attendancePage + """
    const n = await step(d, 'ERefer', { ereferIndex: key });
    const t = table(n, '出席状況');
    if (!t) fail(message(n) ? 'site' : 'page', message(n));
    const columns = [[], []];
    for (const tr of t.querySelectorAll('tr')) {
      [...tr.querySelectorAll('th')].forEach((th, i) => {
        const m = half(text(th)).match(/(\\d+\\/\\d+)\\s*(?:[(\\uFF08](.*?)[)\\uFF09])?/), mark = text(th.nextElementSibling);
        if (m && mark) (columns[i] || (columns[i] = [])).push({ date: m[1], slot: m[2] || '', mark });
      });
    }
    return columns.flat();
    """)

    static let grades = wrap("""
    const d = await visit('ASB131PVI01Action.do?REQ_PRFR_MNU_ID=MNUIDSTD010106');
    const labelled = name => { const th = [...d.querySelectorAll('th')].find(t => half(text(t)) === name); return th ? text(th.nextElementSibling) : ''; };
    const section = name => [...d.querySelectorAll('.tablearea')].find(a => { const h = a.querySelector('h2'); return h && text(h).startsWith(name); });
    const list = section('成績情報'), stats = section('統計'), remark = section('所見');
    if (!list) fail(message(d) ? 'site' : 'page', message(d));
    const terms = [];
    if (stats) for (const tr of stats.querySelectorAll('tr')) {
      const c = cells(tr).map(text);
      if (tr.querySelector('th')) continue;
      for (let i = 0; i + 2 < c.length; i += 3) if (c[i]) terms.push({ year: c[i], term: c[i + 1], gpa: c[i + 2] });
    }
    let group = '', part = '';
    const grades = [];
    for (const tr of list.querySelectorAll('tr')) {
      const c = cells(tr).map(text);
      if (c.length < 10) continue;
      const heading = c[2].match(/^【(.*)】$/);
      if (!c[0] && !c[5] && !c[6]) {
        // 「【一般科目】」の下に「【1年】」が並ぶ
        if (heading && /^\\d年$/.test(half(heading[1]))) part = half(heading[1]);
        else if (heading) { group = heading[1].replace(/_/g, ' '); part = ''; }
        continue;
      }
      grades.push({ group: [group, part].filter(Boolean).join(' '), code: c[0], name: half(c[2]), year: half(c[3]), credits: c[4], score: c[5], mark: c[6], teacher: c[7], taken: c[8], term: c[9] });
    }
    return { taken: labelled('通算受講科目数'), earned: labelled('通算取得科目数'), gpa: labelled('通算GPA'), terms, remark: remark ? text(remark.querySelector('td')) : '', grades };
    """)

    /// 指定した日を含む週の予定
    static let week = wrap("""
    let d = await visit('ARF010.do?REQ_PRFR_MNU_ID=MNUIDSTD010104');
    if (year) d = await step(d, 'EPageSet', { selTypeCal: '0', txtYear: year, txtMonth: month, txtDay: day });
    const t = d.querySelector('table.output_curriculum'), range = d.querySelector('[name="lblSpcfProd"]');
    if (!t || !range) fail(message(d) ? 'site' : 'page', message(d));
    const rows = [...t.querySelectorAll('tr')], lessons = [];
    const query = (href, name) => { const m = (href || '').match(new RegExp('[?&]' + name + '=([^&\\']*)')); return m ? m[1] : ''; };
    const link = el => { const m = ((el && (el.getAttribute('onclick') || el.getAttribute('href'))) || '').match(/execPopupWindowOpen\\('([^']+)'/); return m ? m[1] : ''; };
    for (const tr of rows.slice(1)) {
      const period = parseInt(half(text(tr.querySelector('th'))), 10);
      if (!period) continue;
      cells(tr).forEach((td, column) => {
        const all = name => [...td.querySelectorAll(`[name$="].${name}"]`)];
        const names = all('lblSbjKnjNm'), links = [...td.querySelectorAll('a')].filter(link);
        const flags = names.map(() => []);
        for (const img of td.querySelectorAll('img')) {
          const title = (img.getAttribute('title') || '').trim();
          if (!title || title.startsWith('詳細')) continue;
          const before = names.filter(n => n.compareDocumentPosition(img) & Node.DOCUMENT_POSITION_FOLLOWING).length;
          if (names.length) flags[Math.max(0, before - 1)].push(title);
        }
        names.forEach((name, i) => {
          const v = key => { const e = all(key)[i]; return e ? e.value.trim() : ''; }, path = link(links[i]);
          if (!name.value.trim()) return;
          lessons.push({ day: column, period, name: half(name.value.trim()), teacher: v('lblTchKnjfn'), room: v('lblClrNm'), term: v('lblAc201ScrDispNm02'),
            code: query(path, 'LSN_CD') || v('hdnLsnCd1'), year: query(path, 'LSN_OPC_FCY') || v('hdnLsnOpcFcy1'), path, flags: flags[i] });
        });
      });
    }
    const extras = [], more = table(d, '集中');
    if (more) for (const tr of more.querySelectorAll('tr')) {
      const c = cells(tr); if (c.length < 9) continue;
      const path = link(c[0].querySelector('a'));
      extras.push({ term: text(c[2]), name: half(text(c[5])), teacher: text(c[6]), span: text(c[7]), note: text(c[8]), path, code: query(path, 'LSN_CD'), year: query(path, 'LSN_OPC_FCY') });
    }
    return { range: range.value, days: [...rows[0].querySelectorAll('th')].slice(1).map(th => text(th).replace('\\n', ' ')), lessons, extras };
    """)

    /// 授業の詳細。見出しと値の並びをそのまま返す
    static let lesson = wrap("""
    if (!path.startsWith('ARF020PVI01Action.do?')) fail('page');
    const d = await visit(path), t = table(d, '授業時間割情報');
    if (!t) fail(message(d) ? 'site' : 'page', message(d));
    return [...t.querySelectorAll('tr')].map(tr => ({ title: text(tr.querySelector('th')), text: half(text(tr.querySelector('td'))) })).filter(f => f.title && f.text);
    """)

    private static let syllabusSearch = """
    const search = async values => step(await visit('AGA030.do?REQ_PRFR_MNU_ID=MNUIDSTD010401'), 'ESearch',
      { selTypeCalLsnOpcFcy: '0', selTypeCalLsnEndFcy: '0', selStdDvCd: '', selFclCd: '', selDprCd: '', selSpcoCd: '', ...values });
    const results = d => table(d, 'シラバス情報');
    """

    static let departments = wrap("""
    const d = await visit('AGA030.do?REQ_PRFR_MNU_ID=MNUIDSTD010401'), s = d.querySelector('select[name="selLsnMngPostCd"]');
    if (!s) fail('page');
    return [...s.options].map(o => ({ code: o.value.trim(), name: half(text(o)) })).filter(o => o.code && o.name);
    """)

    static let syllabusList = wrap(syllabusSearch + """
    let d = await search({ txtLsnNm: name, txtTchKnjfn_02: teacher, txtSlbSrchKwd: keyword, selLsnMngPostCd: department, selTacTrmCd: term, txtLsnOpcFcy: year, txtLsnEndFcy: year });
    if (!results(d)) {
      if (message(d).includes('存在しません')) return { page: 1, pages: 1, rows: [] };
      fail(message(d) ? 'site' : 'page', message(d));
    }
    if (page > 1) d = await step(d, 'EPageSet', { txtDispPage: String(page) });
    const t = results(d); if (!t) fail('page');
    const count = half(text(d.querySelector('.searcharea li'))).match(/(\\d+)\\s*\\/\\s*(\\d+)/);
    const rows = [...t.querySelectorAll('tr')].map(tr => cells(tr).map(text)).filter(c => c.length >= 10)
      .map(c => ({ department: c[1], year: half(c[2]).replace('年度', ''), term: c[3], schedule: half(c[4]).replace(/\\n/g, ' '), code: c[5], name: half(c[6]), teacher: c[9] }));
    return { page: count ? +count[1] : 1, pages: count ? +count[2] : 1, rows };
    """)

    static let syllabus = wrap(syllabusSearch + """
    const list = await search({ txtLsnCd_01: code, txtLsnCd_02: code, txtLsnOpcFcy: year, txtLsnEndFcy: year });
    if (!results(list)) fail(message(list) ? 'site' : 'page', message(list).includes('存在しません') ? 'この授業のシラバスは見つかりませんでした。' : message(list));
    const button = [...list.querySelectorAll('[name="ERefer"]')].map(b => ((b.getAttribute('onclick') || '').match(/'(.*)'/) || [])[1]).find(v => v && v.startsWith(code));
    if (!button) fail('site', 'この授業のシラバスは見つかりませんでした。');
    const d = await step(list, 'ERefer', { ereferIndex: button });
    if (message(d)) fail('site', message(d));
    const t = d.querySelector('#contents table.output'); if (!t) fail('page');
    const fields = [], plan = [];
    for (const tr of t.querySelectorAll('tr')) {
      const heads = [...tr.children].filter(c => c.tagName === 'TH').map(text), values = cells(tr).map(text);
      const number = heads.find(h => /^【.*】$/.test(h));
      if (number) plan.push({ title: half(number).replace(/[【】]/g, ''), content: '', prepare: '', prepareTime: '', review: '', reviewTime: '' });
      const now = plan[plan.length - 1];
      if (now && heads.includes('授業内容')) { now.content = values[0] || ''; continue; }
      if (now && heads.includes('予習内容')) { now.prepare = values[0] || ''; now.prepareTime = values[1] || ''; continue; }
      if (now && heads.includes('復習内容')) { now.review = values[0] || ''; now.reviewTime = values[1] || ''; continue; }
      const title = (heads[0] || '').split('\\n')[0], value = values.filter(Boolean).join(' ');
      if (title === '授業計画') continue;
      if (title && values.length) fields.push({ title, text: value });
      else if (!title && value && fields.length) fields[fields.length - 1].text += '\\n' + value;
    }
    return { fields: fields.filter(f => f.text), plan: plan.filter(p => p.content || p.prepare || p.review) };
    """)
}
