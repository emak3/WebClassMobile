import Foundation

extension Scripts {
    /// 今の問題を読む。確実に扱える形でなければ supported を false にする
    static let quizPage = common + rich + answerFrame + media + EmbedScripts.findPlayer + """
    const result = o => JSON.stringify(Object.assign({
      state: '', note: [], canStart: false, ready: true, supported: true, page: 0, pages: [], hasNext: false,
      canCheck: false, canJump: false, review: null, hasPrevious: false, canSave: false, gradeLabel: '', points: '', media: [], fields: [], layout: [], reason: '', limitLeft: null, deadlineLeft: null }, o));
    if (!answerDoc) {
      if (findPlayer()) return result({ state: 'player' });
      for (const d of frames) {
        const info = d.querySelector('#ContentInfo');
        if (d.readyState !== 'complete' || !info) continue;
        const form = info.closest('form') || d;
        return result({
          state: 'info', note: rich(info.querySelector('td')),
          canStart: !!form.querySelector('input[name=next]') && !form.querySelector('input[type=password], input[type=text]')
        });
      }
      if (!frames.every(d => d.readyState === 'complete')) return null;
      const login = frames.some(d => /\\/login(\\.php)?$/.test(d.location.pathname) || d.querySelector('input[type=password], input[name=loginfmt]'));
      return result({ state: login ? 'login' : 'closed' });
    }
    if (answerDoc.readyState !== 'complete' || answerDoc.defaultView.__wcmSent) return null;
    const form = answerDoc.answer_form, has = name => !!form.querySelector('[onclick*="' + name + '"]');
    const reasons = [];
    const no = why => { if (!reasons.includes(why)) reasons.push(why); };
    // WebClass と同じ数え方: ページを開いたときの残り秒数から、開いてからの時間を引く
    const config = Object.assign({}, ...[...answerDoc.querySelectorAll('.js-config')].map(e => { try { return JSON.parse(e.textContent); } catch { return {}; } }));
    const opened = answerDoc.defaultView.performance.now() / 1000;
    const left = v => config.extratime_mode || !(parseInt(v) > -1) ? null : Math.max(0, parseInt(v) - opened);
    const atStart = answerDoc.getElementById('RemainSecondAtStart');
    const limitLeft = left(atStart && atStart.value);
    const deadlineLeft = parseInt(config.deadlineRemainTime) > 0 ? left(config.deadlineRemainTime) : null;
    if (form.time_limit && Number(form.time_limit.value) > 0 && limitLeft === null && !config.extratime_mode) no('制限時間の残りを読み取れない');
    const fields = [], byName = {}, layout = [], labels = new Set();
    const media = '__MEDIA__';
    // 回答欄かどうか。保存などのボタンは回答欄に数えない
    const isField = e => !!e.type && !/^(hidden|button|submit|reset|image|fieldset)$/.test(e.type);
    const inputs = n => [...n.querySelectorAll('input, select, textarea')].filter(isField);
    // 表の中の欄に対応する、列の見出し。結合したマスがある表では決められない
    const heads = new Set();
    const heading = e => {
      const cell = e.closest('td, th'), row = cell && cell.parentElement, table = row && row.closest('table');
      if (!table || !form.contains(table) || table.querySelector('[colspan]:not([colspan="1"]), [rowspan]:not([rowspan="1"])')) return '';
      const first = table.rows[0];
      if (!first || first === row || inputs(first).length || first.cells.length !== row.cells.length) return '';
      const text = tx(first.cells[cell.cellIndex]);
      if (text) heads.add(first);
      return text;
    };
    // 「1.」や「ア」のように、番号だけで中身のない選択肢
    const bare = s => /^[(（]?([0-9]{1,2}|[A-Za-zア-コ①-⑳])[)）.、:]?$/.test(s);
    // 選択肢や回答欄に添えられた図と音声
    const hasMedia = n => [...n.querySelectorAll(media)].some(e => !e.closest(mathSel));
    const pics = new Map(), used = new Set();
    const grab = (e, box) => {
      const g = pick(box, true);
      if (g.other || g.list.some(m => m.kind !== 'image' && m.kind !== 'audio')) return false;
      pics.set(e, (pics.get(e) || []).concat(g.list));
      g.nodes.forEach(([n]) => used.add(n));
      return true;
    };
    // 選択肢の文字。その入力だけを含む一番近い枠から読む
    const label = e => {
      const tied = e.id && answerDoc.querySelector('label[for="' + CSS.escape(e.id) + '"]');
      let box = tied || e.closest('label');
      if (!box || !tx(box) && !hasMedia(box)) {
        box = null;
        for (let n = e.parentElement; n && n !== form; n = n.parentElement) {
          if (inputs(n).length > 1) break;
          if (tx(n) || hasMedia(n)) { box = n; break; }
        }
      }
      if (!box) return heading(e);
      if (hasMedia(box) && !grab(e, box)) return '';
      labels.add(box);
      const mark = tx(box);
      if (!bare(mark) || pics.has(e)) return mark;
      // 番号だけなら、選択肢の文は同じ行や隣のマスに分けて書かれている
      for (let n = e.parentElement; n && n !== form && !/^(TABLE|FIELDSET)$/.test(n.nodeName); n = n.parentElement) {
        if (inputs(n).length > 1) break;
        if (tx(n) && (tx(n) !== mark || hasMedia(n))) { if (hasMedia(n) && !grab(e, n)) return ''; labels.add(n); return [...n.childNodes].map(c => tx(c)).filter(Boolean).join(' '); }
      }
      const cell = e.closest('td, th'), parts = [mark];
      for (let c = cell && cell.nextElementSibling; c && !inputs(c).length; c = c.nextElementSibling) if (tx(c) || hasMedia(c)) {
        if (hasMedia(c) && !grab(e, c)) return '';
        if (tx(c)) parts.push(tx(c));
        labels.add(c);
      }
      return parts.join(' ');
    };
    for (const e of form.elements) {
      if (!isField(e)) continue;
      if (!e.name || e.disabled || e.readOnly) { no('使えない回答欄がある'); continue; }
      if (e.type === 'radio' || e.type === 'checkbox') {
        const text = label(e);
        if (!text && !pics.has(e)) no('選択肢の文字を読み取れない');
        const f = byName[e.name] || (byName[e.name] = { name: e.name, kind: e.type, options: [], values: [], minLength: null, maxLength: null, multiline: false });
        if (!f.options.length) fields.push(f);
        if (f.options.some(o => o.value === e.value)) no('選択肢を区別できない');
        f.options.push({ value: e.value, label: text, media: pics.get(e) || [] });
        if (e.checked) f.values.push(e.value);
      } else if (e.type === 'select-one') {
        fields.push({ name: e.name, kind: 'select', values: [e.value], minLength: null, maxLength: null, multiline: false,
          options: [...e.options].map(o => ({ value: o.value, label: tx(o), media: [] })) });
      } else if (/^(textarea|text|number|tel|email|url|search)$/.test(e.type)) {
        // 字数制限。属性にないときは、欄の近くの「字数制限 : 最小 100 文字, 最大 20000 文字」から読む
        const written = word => {
          for (let n = e.parentElement; n && inputs(n).length === 1; n = n.parentElement) {
            const m = tx(n).match(new RegExp('字数制限[^。]*?' + word + '\\\\s*([\\\\d,]+)\\\\s*文字'));
            if (m) return Number(m[1].replace(/,/g, '')) || null;
            if (n === form) break;
          }
          return null;
        };
        const limit = (k, word) => Number(e.dataset[k]) > 0 ? Number(e.dataset[k]) : written(word);
        fields.push({ name: e.name, kind: 'text', options: [], values: [e.value], minLength: limit('minLength', '最小'), maxLength: limit('maxLength', '最大'), multiline: e.type === 'textarea', input: e.type });
      } else no('対応していない回答欄がある(' + e.type + ')');
    }
    // 一問一答で「解答チェック」を押した後のページ。正誤と選んだ答えが載り、正解と解説は隣の枠に入る
    const verdict = form.querySelector('#ViewTitle'), idOf = u => new URL(u, answerDoc.location.href).searchParams.get('text_id');
    let review = null, reviewReady = true;
    if (!fields.length && verdict && /結果/.test(tx(verdict))) {
      const d = frames.find(d => /reslt_description/.test(d.location.pathname) && d.readyState === 'complete'
        && idOf(d.location.href) && (!form.question_url || idOf(d.location.href) === idOf(form.question_url.value)));
      reviewReady = !!d;
      const blocks = d ? [...d.querySelectorAll('.section1')] : [], key = blocks.find(b => /^正解は/.test(tx(b)));
      const right = (key ? tx(key) : '').replace(/^正解は\\s*|\\s*です。?$/g, '').split(/\\s*[,、]\\s*/);
      const about = blocks.filter(b => b !== key && tx(b));
      const rowsOf = b => [...b.querySelectorAll('.seloptions tr')].map(r => ({
        no: tx(r.querySelector('.prefix')).replace(/[.．]$/, ''), text: tx(r.querySelector('[class^=option-label]')), box: r.querySelector('[class^=option-label]'), mine: !!tx(r.querySelector('.userSelect')) }));
      const mineBox = form.querySelector('.section1'), options = mineBox ? rowsOf(mineBox) : [];
      // 選択肢ごとの解説は、番号で選択肢と組にする
      const notes = about.length === 1 ? rowsOf(about[0]) : [], paired = options.length > 0 && notes.length === options.length;
      const known = options.length > 0 && right.every(n => options.some(o => o.no === n));
      const copy = mineBox && mineBox.cloneNode(true);
      if (copy) { copy.querySelectorAll('.point').forEach(e => e.remove()); if (copy.firstElementChild && tx(copy.firstElementChild) === '回答') copy.firstElementChild.remove(); }
      for (const o of options) o.media = o.box ? pick(o.box).list : [];
      const inside = [mineBox, ...about].filter(Boolean).map(b => pick(b));
      // 選択肢の図は、その選択肢の行に出す
      const extra = inside.flatMap(x => x.nodes).filter(([n]) => !options.some(o => o.box && o.box.contains(n))).map(([, m]) => m);
      if (options.some(o => !o.text && !o.media.length) || inside.some(x => x.other)) no('結果に、アプリで表示できない図などがある');
      review = {
        mark: tx(verdict).replace(/^結果\\s*/, '').replace(/\\s*です。?$/, ''),
        options: options.map((o, i) => ({ text: o.no + '. ' + o.text, isMine: o.mine, isCorrect: known && right.includes(o.no), note: paired ? notes[i].text : '', media: o.media })),
        mine: options.length ? [] : rich(copy), correct: known || !key ? '' : rich(key).map(r => r.text).join('').trim().replace(/^正解は\\s*/, '').replace(/\\s*です。?$/, ''),
        note: paired ? [] : about.flatMap((b, i) => [...(i ? [{ text: '\\n', href: null }] : []), ...rich(b)]),
        media: extra.filter((m, i) => extra.findIndex(x => x.url === m.url) === i)
      };
    }
    // 同じ名前の欄が複数あると、どれに入れるか決められない
    if (!fields.length && !review) no('回答欄が見つからない');
    if (new Set(fields.map(f => f.name)).size !== fields.length) no('回答欄を区別できない');
    const added = review ? { nodes: [], other: '' } : pick(form, true), laid = [];
    if (added.other) no('回答欄に、アプリで表示できない図などがある(' + added.other + ')');
    // 説明文と回答欄を、ページに書かれた順に並べる
    const placed = new Set(), sets = [...form.querySelectorAll('fieldset[id^=QF_]')];
    let line = '';
    const flush = () => {
      const s = line.replace(/\\s+/g, ' ').trim();
      // 字数制限は、文字数と一緒に回答欄の下に出す
      if (s && !(/^字数制限\\s*[::]/.test(s) && fields.some(f => f.minLength || f.maxLength))) layout.push({ text: s, field: null });
      line = '';
    };
    const walk = n => {
      if (n.nodeType === 3) { line += n.data; return; }
      if (n.nodeType !== 1) return;
      const tex = mathOf(n);
      if (tex !== null) { line += tex; return; }
      const f = n.name && fields.find(f => f.name === n.name);
      if (f) {
        const column = columns.get(f.name);
        if (column && !placed.has(f.name)) { flush(); line = column; }
        if (!placed.has(f.name)) { flush(); placed.add(f.name); layout.push({ text: null, field: f.name }); }
        return;
      }
      const own = added.nodes.find(([e]) => e === n);
      if (own && !used.has(n)) { flush(); laid.push(n); layout.push({ text: null, field: null, media: own[1] }); return; }
      if (heads.has(n)) return;
      if (n.matches('.textLengthInfo, .hint, button, script, style, select, textarea, input')) return;
      if (labels.has(n)) { n.querySelectorAll('input').forEach(walk); return; }
      const block = /^(DIV|P|TR|LI|BR|TABLE|UL|OL|H[1-6])$/.test(n.nodeName);
      if (block) flush();
      n.childNodes.forEach(walk);
      if (block) flush(); else if (n.nodeName === 'TD' || n.nodeName === 'TH') line += ' ';
    };
    // 1行に回答欄が並ぶ表では、どの列の欄かを見出しで示す
    const columns = new Map();
    for (const row of form.querySelectorAll('fieldset tr')) {
      const inside = inputs(row).filter(e => e.closest('tr') === row);
      if (new Set(inside.map(e => e.name)).size < 2) continue;
      for (const e of inside) {
        const text = heading(e);
        if (text) columns.set(e.name, text); else no('表に回答欄が並んでいて、列の見出しを読み取れない');
      }
    }
    for (const s of sets) { walk(s); flush(); }
    if (placed.size !== fields.length) no('回答欄の並びを読み取れない');
    if (added.nodes.some(([n]) => !used.has(n) && !laid.some(e => e.contains(n)))) no('回答欄の外に図や音声がある');
    // 選択肢の番号と文が離れて書かれているとき。番号が順に並び、すぐ後の文の数と同じときだけ組にする
    const order = s => {
      const c = s.replace(/[(（)）.、:]/g, '');
      if (/^[0-9]+$/.test(c)) return Number(c);
      for (const list of ['ABCDEFGHIJKLMNOPQRSTUVWXYZ', 'abcdefghijklmnopqrstuvwxyz', 'アイウエオカキクケコ', '①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮⑯⑰⑱⑲⑳']) if (list.includes(c)) return list.indexOf(c) + 1;
      return 0;
    };
    for (const f of fields) {
      if (f.kind !== 'radio' && f.kind !== 'checkbox' || f.options.length < 2 || f.options.some(o => o.media.length) || !f.options.every((o, i) => bare(o.label) && order(o.label) === i + 1)) continue;
      const at = layout.findIndex(p => p.field === f.name);
      let end = at + 1;
      while (end < layout.length && layout[end].text) end++;
      if (at < 0 || end - at - 1 !== f.options.length) continue;
      const texts = layout.splice(at + 1, f.options.length).map(p => p.text);
      f.options.forEach((o, i) => {
        const own = texts[i].match(/^[(（]?([0-9]{1,2}|[A-Za-zア-コ①-⑳])[)）.、:]\\s*/);
        o.label = own && order(own[0].trim()) === i + 1 ? texts[i] : o.label + ' ' + texts[i];
      });
    }
    const id = u => new URL(u, answerDoc.location.href).searchParams.get('text_id');
    const want = form.question_url ? id(form.question_url.value) : null;
    const q = frames.find(d => d.readyState === 'complete' && /dqstn_question/.test(d.location.pathname) && (!want || id(d.location.href) === want));
    const text = q && q.querySelector('.question');
    const shown = q ? pick(q.body) : { list: [], other: '' };
    if (q && !text && !shown.list.length) no('問題文が見つからない');
    if (shown.other) no('問題文に、アプリで表示できない図や数式などがある(' + shown.other + ')');
    const numbers = new Map();
    for (const d of frames) for (const b of d.querySelectorAll('input[name=page_num]')) {
      const mark = b.parentElement.querySelector('font');
      numbers.set(Number(b.value), { number: Number(b.value), answered: !!mark && !/eeeeee/i.test(mark.getAttribute('color') || '') });
    }
    const page = Number(form.page && form.page.value) || 1;
    const canJump = numbers.size > 1;
    // 一問一答では、問題の番号はボタンではなく「× Q. 1」のような文字で並ぶ
    if (!numbers.size) {
      const last = form.button_url ? Number(new URL(form.button_url.value, answerDoc.location.href).searchParams.get('end_page')) : 0;
      for (let n = 1; n <= last && n <= 500; n++) numbers.set(n, { number: n, answered: false });
      for (const d of frames) if (/dqstn_button/.test(d.location.pathname)) for (const c of d.querySelectorAll('td')) {
        const m = tx(c).match(/^(\\S?)\\s*Q\\.\\s*(\\d+)$/);
        if (m) numbers.set(Number(m[2]), { number: Number(m[2]), answered: /[^*>]/.test(m[1]) });
      }
    }
    if (!numbers.has(page)) numbers.set(page, { number: page, answered: false });
    return result({
      state: 'question', ready: !!q && reviewReady, canCheck: has('checkAnswer'), canJump, review, supported: !reasons.length, reason: reasons.join('うえ、'), limitLeft, deadlineLeft, note: rich(text), media: shown.list, fields, layout, page,
      pages: [...numbers.values()].sort((a, b) => a.number - b.number),
      hasNext: has('nextPage'), hasPrevious: has('prevPage'), canSave: has('bookmarkAndClose'),
      gradeLabel: tx(answerDoc.querySelector('#GradeBtn')), points: tx(form.querySelector('.point')).replace(/[()\\s]/g, '')
    });
    """.replacingOccurrences(of: "__MEDIA__", with: "img, embed, object, iframe, audio, video, canvas, math")

    static let fill = """
    const form = answerDoc && answerDoc.answer_form;
    if (!form) return false;
    const w = answerDoc.defaultView;
    for (const e of form.elements) {
      const v = e.name && answers[e.name];
      if (!v) continue;
      if (e.type === 'radio' || e.type === 'checkbox') e.checked = v.includes(e.value);
      else if (/^(textarea|text|number|tel|email|url|search|select-one)$/.test(e.type)) e.value = v.length ? v[0] : '';
      else continue;
      e.dispatchEvent(new w.Event('input', { bubbles: true }));
      e.dispatchEvent(new w.Event('change', { bubbles: true }));
    }
    """

    /// arguments: answers。回答を欄に入れるだけで、送らない
    static let fillQuiz = rich + answerFrame + fill + "return true;"

    /// arguments: answers, command (nextPage / prevPage / bookmarkAndClose / gradeAndClose / setPage), number。
    /// 回答を入れ、WebClass のページにあるのと同じ操作をする
    static let sendQuiz = rich + answerFrame + fill + """
    if (command !== 'setPage' && !answerDoc.querySelector('[onclick*="' + command + '"]')) return false;
    if (typeof w[command] !== 'function') return false;
    w.__wcmSent = true;
    command === 'setPage' ? w.setPage(number) : w[command]();
    return true;
    """

    /// arguments: answers。時間切れの直前に最後の回答を入れ、次のページに変わるのを待つ状態にする
    static let expireQuiz = rich + answerFrame + fill + "w.__wcmSent = true; return true;"

    /// WebClass のページが自分で時間切れを送らないとき、同じ処理を呼ぶ。二重には送らない
    static let forceTimeup = rich + answerFrame + """
    const w = answerDoc && answerDoc.defaultView;
    if (!w || !w.__wcmSent || w.submitting || typeof w.timeup !== 'function') return false;
    w.timeup();
    return true;
    """

    /// 警告で送信が止まったときに、同じページの続きから操作できるようにする
    static let resumeQuiz = rich + answerFrame + """
    if (!answerDoc) return;
    const w = answerDoc.defaultView;
    w.__wcmSent = false;
    w.submitting = false;
    answerDoc.answer_form.sendCmd.value = '';
    """

    /// arguments: courseID, contentsID
    static let quizResults = document + """
    const r = await fetch('/webclass/course.php/' + courseID + '/contents/' + contentsID + '/results', { credentials: 'same-origin' });
    if (!r.ok || !/\\/results/.test(r.url)) return null;
    const doc = await documentOf(r);
    const links = [...doc.querySelectorAll('a[href*="mbl.php/question_results"]')];
    return JSON.stringify(links.map(a => {
      const href = a.getAttribute('href'), row = a.closest('tr');
      return { id: new URL(href, location.href).searchParams.get('answer_id') || '', href, row: (row || a).textContent.replace(/\\s+/g, ' ').trim() };
    }).filter(l => l.id));
    """

    /// arguments: href
    static let quizResult = common + """
    const r = await fetch(href, { credentials: 'same-origin' });
    const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
    const box = doc.querySelector('[data-role=content]');
    if (!r.ok || !box) return null;
    const cells = [...box.querySelectorAll('h3 > div')].map(tx), facts = [];
    for (let i = 0; i + 1 < cells.length; i += 2) facts.push({ label: cells[i].replace(/^◇/, ''), value: cells[i + 1] });
    const questions = [...box.querySelectorAll('a[href*="question_results/answer"]')].map((a, i) => {
      const t = tx(a), m = t.match(/^(\\d+)\\.\\s*\\(\\s*(.*?)\\s*\\)\\s*得点:\\s*([\\d.-]+)\\s*\\/\\s*配点:\\s*([\\d.-]+)/);
      return { number: m ? Number(m[1]) : i + 1, mark: m ? m[2] : '', points: m ? m[3] + ' / ' + m[4] : '', href: a.getAttribute('href') };
    });
    const rest = box.cloneNode(true);
    rest.querySelectorAll('h2, h3, ul').forEach(e => e.remove());
    return JSON.stringify({ facts, message: tx(rest), questions });
    """

    static let readAnswer = common + rich + media + """
    const readAnswer = async href => {
    const r = await fetch(href, { credentials: 'same-origin' });
    const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
    const box = doc.querySelector('[data-role=content]');
    if (!r.ok || !box) return null;
    const head = box.querySelector('.wcl_sectionTitle'), status = tx(head && head.querySelector('span'));
    const shown = pick(box);
    // 中身のない「1.」だけの行は省く
    for (const d of box.querySelectorAll('div')) if (/^\\d+\\.$/.test(tx(d)) && !d.querySelector('img, embed, audio')) d.remove();
    let points = '';
    const parts = [{ title: '問題', node: doc.createElement('div') }];
    for (const n of [...box.childNodes]) {
      if (n.nodeName === 'H2') continue;
      if (n.nodeName === 'H3') { parts.push({ title: tx(n), node: doc.createElement('div') }); continue; }
      const m = !points && n.nodeName === 'P' && tx(n).match(/^(\\S+ \\/ [\\d.]+) ?点$/);
      if (m) { points = m[1]; continue; }
      parts[parts.length - 1].node.appendChild(n);
    }
    // 自分の回答の改行は br ではなく改行文字で書かれているので、読む前に置きかえる
    for (const p of parts) {
      if (!/回答/.test(p.title) || /正解|正答|解説/.test(p.title)) continue;
      const texts = [], walker = doc.createTreeWalker(p.node, 4);
      while (walker.nextNode()) texts.push(walker.currentNode);
      for (const t of texts) {
        const lines = t.data.replace(/^\\s*\\n\\s*|\\s*\\n\\s*$/g, ' ').split(/\\r\\n?|\\n/);
        if (lines.length > 1) t.replaceWith(...lines.flatMap((s, i) => i ? [doc.createElement('br'), s] : [s]));
      }
    }
    return {
      status, points, media: shown.list,
      parts: parts.map(p => ({ title: p.title, text: rich(p.node) })).filter(p => p.text.length)
    };
    };
    """

    /// arguments: href
    static let quizAnswer = readAnswer + "return JSON.stringify(await readAnswer(href));"

    /// arguments: hrefs。4件ずつ読む。読めなかったものは null
    static let quizAnswers = readAnswer + """
    const list = [];
    for (let i = 0; i < hrefs.length; i += 4) {
      list.push(...await Promise.all(hrefs.slice(i, i + 4).map(h => readAnswer(h).catch(() => null))));
    }
    return JSON.stringify(list);
    """
}
