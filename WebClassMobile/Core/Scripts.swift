/// WebClass のページで使う JavaScript。提出の部分(attach〜finishReport)のほかは、読み取りだけを行う。
enum Scripts {
    static let common = EmbedScripts.math + """
    // 丸数字は数字に直すと「①6問」が「16問」になってしまうので、そのまま残す
    const plainWidth = s => s.replace(/[^①-⓿❶-➓㉑-㊿℀-⅏]+/g, x => x.normalize('NFKC'));
    const tx = e => plainWidth(flat(e)).replace(/\\s+/g, ' ').trim();
    const cid = a => ((a.getAttribute('href') || '').match(/course\\.php\\/([^\\/?#]+)/) || [])[1];
    const norm = h => {
      try {
        const u = new URL(h, location.href);
        u.hash = '';
        if (/\\/contents\\//.test(u.pathname)) { u.search = ''; return u.href; }
        u.searchParams.delete('acs_');
        u.searchParams.sort();
        return u.href;
      } catch { return h; }
    };
    """

    /// ログインが切れていても、WebClass は正常な応答で、ログインへ移るだけの空のページを返す
    private static let document = """
    const documentOf = async r => {
      const text = await r.text();
      if (text.length < 4000 && /location\\.(href|replace)[^\\n]*login\\.php/.test(text)) throw new Error('signed out');
      return new DOMParser().parseFromString(text, 'text/html');
    };

    """

    /// ログインページを1段階だけ進める。決まった場所のページでなければ何もしない。
    /// ID とパスワードが別の画面に分かれるもの(Microsoft)と、1画面のもの(WebClass 自身)の両方を扱う
    static let signIn = """
    const reply = (state, message) => {
      const complete = document.readyState === 'complete' && !window.__wcmStale && location.protocol !== 'about:';
      const title = [...document.querySelectorAll('[role=heading],h1')].find(el => el.getClientRects().length && el.textContent.trim());
      const heading = complete ? (title ? title.textContent : document.title).replace(/\\s+/g, ' ').trim().slice(0, 40) : '';
      return JSON.stringify({ state, message: message || '', heading, page: complete ? location.pathname + '|' + heading + '|' + performance.timeOrigin : '', atSchool: location.origin === origins[0] });
    };
    if (window !== window.top || !origins.includes(location.origin) || document.readyState !== 'complete' || window.__wcmStale) return reply('wait');
    const $ = s => [...document.querySelectorAll(s)].find(el => el.getClientRects().length && !el.closest('.moveOffScreen,[aria-hidden=true]')
      && getComputedStyle(el).visibility !== 'hidden');
    if (location.origin === origins[0] && document.querySelector('a[href*="logout.php"]')) return reply('done');
    const put = (el, value) => {
      el.focus();
      Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, value);
      for (const type of ['input', 'change']) el.dispatchEvent(new Event(type, { bubbles: true }));
    };
    const press = el => {
      const button = $('#idSIButton9') || [...(el.form || document).querySelectorAll('button[type=submit],input[type=submit],input[type=image],button:not([type])')].find(b => b.getClientRects().length);
      if (button) button.click(); else if (el.form) el.form.requestSubmit();
    };
    // Microsoft のページは、画面が横に流れ終わった合図で次へ進む。画面に出していないページでは動きが止まり、合図が出ないので代わりに送る
    if (document.hidden && location.origin !== origins[0]) {
      const moving = document.querySelector('#lightbox .animate:is(.slide-out-next,.slide-out-back)');
      if (moving) { moving.dispatchEvent(new Event('animationend', { bubbles: true })); return reply('wait'); }
    }
    const steps = window.__wcmSteps = window.__wcmSteps || {};
    const error = $('#usernameError,#passwordError,.alert-error');
    if (error && error.textContent.trim() && (sent || steps.user)) return reply('rejected', error.textContent.replace(/\\s+/g, ' ').trim().slice(0, 200));
    if ($('input[name=otc],[id^="idDiv_SAOTC"],[id^="idDiv_SAASDS"],#idRichContext_DisplaySign,#ProofUpDescription,#ChangePasswordDescription,#iNewPassword,input[name=newpasswd],input[name=NewPassword]')) return reply('extra');
    const pass = $('input[type=password]');
    // 共通アカウントの ID とパスワードは、学校自身のログイン欄には入れない
    if (pass && origins.length > 1 && location.origin === origins[0]) return reply('wait');
    if (pass) {
      if (steps.pass) return reply('wait');
      // 送った後の新しいページで、もう一度聞かれている
      if (sent) return reply('rejected');
      const id = pass.form && [...pass.form.querySelectorAll('input[type=text],input[type=email],input:not([type])')].find(el => el.getClientRects().length && !el.closest('.moveOffScreen') && !el.readOnly);
      if (id) put(id, user);
      put(pass, password);
      steps.pass = true;
      press(pass);
      return reply('sent');
    }
    if (location.origin === origins[0]) return reply('wait');
    if ($('#KmsiDescription,#KmsiCheckboxField,input[name=DontShowAgain]')) {
      if (!steps.stay) { steps.stay = true; $('#idSIButton9')?.click(); }
      return reply('wait');
    }
    const id = $('input[name=loginfmt],input[type=email]');
    if (id) {
      if (sent) return reply('rejected');
      if (!steps.user) { steps.user = true; put(id, user); press(id); }
      return reply('wait');
    }
    // 前に使ったアカウントの一覧
    const tiles = [...document.querySelectorAll('[data-test-id]')].filter(el => el.getClientRects().length);
    if (!steps.tile && (tiles.length || $('#otherTile'))) {
      const mine = tiles.find(el => el.dataset.testId.toLowerCase() === user.toLowerCase()) || $('#otherTile');
      if (mine) { steps.tile = true; mine.click(); }
    }
    return reply('wait');
    """

    static let probe = """
    return JSON.stringify({
      stale: !!window.__wcmStale,
      host: location.hostname,
      path: location.pathname,
      complete: document.readyState === 'complete',
      loggedIn: !!document.querySelector('a[href*="logout.php"]'),
      rows: document.querySelectorAll('.cl-contentsList_listGroupItem').length,
      form: !!document.querySelector('input[type=password], input[type=email], input[name=loginfmt]')
    });
    """

    static let home = common + """
    const days = ['月曜日','火曜日','水曜日','木曜日','金曜日','土曜日','日曜日'];
    const course = a => {
      let name = tx(a).replace(/^»\\s*/, '').replace(/\\s*新着メッセージ\\s*\\(\\d+\\)\\s*$/, '');
      const m = name.match(/^(.*?)\\s*\\((\\d{4}-[^()]*)\\)$/);
      return m ? { id: cid(a), name: m[1], detail: m[2] } : { id: cid(a), name, detail: '' };
    };
    const slots = [], seen = new Set();
    const add = (day, period, a) => {
      if (!cid(a)) return;
      const key = day + '|' + period + '|' + cid(a);
      if (seen.has(key)) return;
      seen.add(key);
      slots.push({ day, period, course: course(a) });
    };
    for (const table of document.querySelectorAll('table')) {
      let map = null;
      for (const tr of table.rows) {
        const cells = [...tr.cells];
        const idx = cells.map(c => days.indexOf(tx(c)));
        if (idx.filter(i => i >= 0).length >= 5) { map = idx; continue; }
        if (!map) continue;
        const period = tx(cells[0]);
        cells.forEach((c, i) => {
          if (map[i] >= 0) c.querySelectorAll('a[href*="course.php/"]').forEach(a => add(map[i], period, a));
        });
      }
    }
    const inTable = new Set(slots.map(s => s.course.id));
    const others = [], seenOther = new Set();
    for (const a of document.querySelectorAll('a[href*="course.php/"]')) {
      const id = cid(a);
      if (!id || inTable.has(id) || seenOther.has(id) || !tx(a)) continue;
      seenOther.add(id);
      others.push(course(a));
    }
    const notices = new Map();
    for (const a of document.querySelectorAll('a[href*="information.php/post/"]')) {
      const id = (a.getAttribute('href').match(/post\\/(\\d+)/) || [])[1];
      if (!id) continue;
      const title = tx(a), old = notices.get(id);
      if (old) { if (title.length > old.title.length) old.title = title; continue; }
      const li = a.closest('li') || a.parentElement;
      const rest = li.cloneNode(true);
      rest.querySelectorAll('a').forEach(e => e.remove());
      const m = tx(rest).match(/^(.*?)\\s*-\\s*(\\d{1,2}\\/\\d{1,2})$/);
      notices.set(id, {
        id, title, source: m ? m[1] : tx(rest), date: m ? m[2] : '',
        important: !!li.querySelector('[class*="mark1"]')
      });
    }
    const options = s => s ? [...s.options].map(o => ({ value: o.value, label: tx(o), selected: o.selected })) : [];
    const selects = [...document.querySelectorAll('select')];
    const sem = selects.find(s => [...s.options].some(o => tx(o) === '前期'));
    const year = selects.find(s => s !== sem && [...s.options].some(o => /^20\\d\\d$/.test(tx(o))));
    return JSON.stringify({ slots, others, notices: [...notices.values()], years: options(year), semesters: options(sem) });
    """

    /// arguments: year, semester
    static let selectTerm = common + """
    const selects = [...document.querySelectorAll('select')];
    const sem = selects.find(s => [...s.options].some(o => tx(o) === '前期'));
    const yr = selects.find(s => s !== sem && [...s.options].some(o => /^20\\d\\d$/.test(tx(o))));
    if (!sem || !yr || !sem.form) return false;
    yr.value = year; sem.value = semester;
    window.__wcmStale = true;
    sem.form.submit();
    return true;
    """

    /// arguments: courseID
    static let course = common + """
    const scores = {};
    try {
      const r = await fetch('/webclass/course.php/' + courseID + '/scores', { credentials: 'same-origin' });
      if (r.ok) {
        const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
        for (const tr of doc.querySelectorAll('#PersonalScoreSheet tr')) {
          // 同じ題名の教材があるので、題名ではなく教材の ID で結び付ける
          const a = tr.querySelector('.contents-title a'), td = tr.querySelector('td');
          const id = ((a && a.getAttribute('href') || '').match(/contents\\/([^\\/?#]+)/) || [])[1];
          if (id && td) scores[id] = tx(td);
        }
      }
    } catch {}
    const date = '(\\\\d{4}/\\\\d{2}/\\\\d{2} \\\\d{2}:\\\\d{2})';
    const items = [];
    for (const row of document.querySelectorAll('.cl-contentsList_listGroupItem')) {
      const nameBox = row.querySelector('.cm-contentsList_contentName');
      const skip = a => tx(a) === '詳細' || /利用回数/.test(tx(a)) || /\\/history/.test(a.getAttribute('href') || '');
      const link = [...(nameBox || row).querySelectorAll('a[href]')].find(a => !skip(a))
        || [...row.querySelectorAll('a[href*="do_contents.php"], a[href*="/contents/"]')].find(a => !skip(a));
      const box = (link || nameBox || row).cloneNode(true);
      box.querySelectorAll('.cl-contentsList_new').forEach(e => e.remove());
      const title = tx(box);
      if (!title) continue;
      let start = null, end = null, again = false;
      for (const label of row.querySelectorAll('.cm-contentsList_contentDetailListItemLabel')) {
        const value = tx(label.nextElementSibling);
        if (tx(label).includes('再提出が必要')) again = true;
        const range = value.match(new RegExp(date + ' ?- ?' + date));
        if (range) { start = range[1]; if (!end || range[2] > end) end = range[2]; }
        const due = value.match(new RegExp('締め切り ?: ?' + date));
        if (due && (!end || due[1] > end)) end = due[1];
      }
      const folder = row.closest('.cl-contentsList_folder');
      const score = scores[row.dataset.contentsId];
      let status = 'unknown';
      // 「*[0]」は採点待ちでも、開いただけで未提出でも同じ表示になる。点が付くまでは提出済みとみなさない
      if (/提出済/.test(tx(row).replace(title, '')) || /[1-9]/.test(score || '')) status = 'confirmed';
      else if (score !== undefined) status = (score === '未' || score === '') ? 'pending' : 'opened';
      items.push({
        folder: tx(folder && folder.querySelector('.panel-title')),
        title, category: tx(row.querySelector('.cl-contentsList_categoryLabel')),
        href: link ? norm(link.getAttribute('href')) : '',
        isNew: !!row.querySelector('.cl-contentsList_new'),
        start, end, needsResubmission: again, status, score: score === undefined ? null : score,
        execCount: row.dataset.execCount === undefined ? null : Number(row.dataset.execCount)
      });
    }
    return JSON.stringify(items);
    """

    /// arguments: target。コースページにある教材のリンクを選ぶ
    static let openItem = common + """
    for (const a of document.querySelectorAll('.cl-contentsList_listGroupItem a[href]')) {
      if (norm(a.getAttribute('href')) === target) { a.click(); return true; }
    }
    return false;
    """

    /// arguments: courseID, contentsID。レポートの回答ページを読み、提出したファイルがあるかを調べる。ファイルは開かない
    static let report = document + """
    const wait = ms => new Promise(done => setTimeout(done, ms));
    const page = async path => {
      const r = await fetch(path, { credentials: 'same-origin' });
      if (!r.ok || !r.url.includes(contentsID)) throw new Error('unexpected page');
      return documentOf(r);
    };
    const answer = (state, files) => JSON.stringify({ state, files, fileName: (files.find(f => f.id) || {}).name || null });
    const list = await page('/webclass/course.php/' + courseID + '/contents/' + contentsID + '/results');
    const results = [...list.querySelectorAll('a[href*="mbl.php/question_results"]')].map(a => a.getAttribute('href'));
    const files = [];
    let clear = results.length > 0 && results.length <= 10;
    for (const href of results.slice(0, 10)) {
      await wait(400);
      const detail = await page(href);
      const questions = detail.querySelectorAll('a[href*="question_results/answer"]');
      if (questions.length !== 1) { clear = false; continue; }
      await wait(400);
      const body = await page(questions[0].getAttribute('href'));
      const links = body.querySelectorAll('a[href*="file_down.php"][href*="target_type=report"]');
      const q = links.length === 1 ? new URL(links[0].getAttribute('href'), location.href).searchParams : null;
      if (!q || !q.has('file')) { clear = false; continue; }
      files.push({ id: q.get('file'), name: q.get('file_name') || '' });
    }
    // 何度も開いた課題で、ファイルのある回とない回が混じるときは決めつけない
    if (!clear) return answer('unclear', files);
    if (files.every(f => f.id)) return answer('submitted', files);
    return answer(files.some(f => f.id) ? 'unclear' : 'empty', files);
    """

    /// arguments: courseID, contentsID, strict。結果を1問ずつ読み、答え残し、採点待ち、点を調べる。
    /// strict なら、回によって判定が違うときは決めつけない
    static let quizCheck = common + document + """
    const wait = ms => new Promise(done => setTimeout(done, ms));
    const page = async path => {
      const r = await fetch(path, { credentials: 'same-origin' });
      if (!r.ok || !r.url.includes('/webclass/') || /login\\.php/.test(r.url)) throw new Error('unexpected page');
      return documentOf(r);
    };
    // 答えていれば true、「未解答」なら false、読み取れなければ null
    const answered = async href => {
      const box = (await page(href)).querySelector('[data-role=content]');
      const head = box && [...box.querySelectorAll('h3')].find(h => /回答|解答/.test(tx(h)) && !/正解|正答|解説/.test(tx(h)));
      if (!head) return null;
      let text = '', media = false;
      for (let n = head.nextSibling; n && n.nodeName !== 'H3'; n = n.nextSibling) {
        text += n.textContent;
        if (n.nodeType !== 1) continue;
        const all = [n, ...n.querySelectorAll('*')];
        for (const a of all.filter(e => e.matches('a[href*="file_down.php"][href*="target_type=report"]'))) {
          if (!new URL(a.getAttribute('href'), location.href).searchParams.has('file')) return false;
          media = true;
        }
        if (all.some(e => e.matches('img, audio, video, embed'))) media = true;
      }
      text = text.replace(/\\s+/g, '');
      return media || !(text === '' || /^([(（]?\\d*[)）.．:：]?未[解回]答)+$/.test(text));
    };
    const list = await page('/webclass/course.php/' + courseID + '/contents/' + contentsID + '/results');
    const runs = [...list.querySelectorAll('a[href*="mbl.php/question_results"]')].map(a => {
      const row = a.closest('tr'), cell = i => row && row.cells[i] ? tx(row.cells[i]) : '';
      return { href: a.getAttribute('href'), date: tx(a), mark: cell(2), point: Number(cell(3)) || 0 };
    }).sort((a, b) => b.point - a.point || (a.date < b.date ? 1 : a.date > b.date ? -1 : 0));
    const none = JSON.stringify({ state: 'unclear', fileName: null });
    if (!runs.length || strict && runs.length > 5) return none;
    for (const run of runs.slice(0, 5)) {
      await wait(300);
      const box = (await page(run.href)).querySelector('[data-role=content]');
      run.all = [...(box ? box.querySelectorAll('a[href*="question_results/answer"]') : [])].map(a => {
        const m = tx(a).match(/^\\d+\\.\\s*\\(\\s*(.*?)\\s*\\)\\s*得点:\\s*([\\d.-]+)\\s*\\/\\s*配点:\\s*([\\d.-]+)/);
        return m && { href: a.getAttribute('href'), mark: m[1], got: Number(m[2]) || 0, max: Number(m[3]) || 0 };
      });
    }
    const read = runs.filter(r => r.all && r.all.length && r.all.every(q => q));
    if (!read.length) return none;
    // 途中でやめた回は、出た問題までしか載らない
    const most = Math.max(...read.map(r => r.all.length));
    let best = null;
    const states = new Set();
    for (const run of read) {
      // 配点のある教材では、0点の問題(自由な感想など)は答えなくてもよい
      const scored = run.all.some(q => q.max > 0);
      const need = run.all.filter(q => !scored || q.max > 0);
      let missing = most - run.all.length, unread = 0;
      const doubtful = need.filter(q => q.mark !== '○' && !(q.got > 0));
      for (let i = 0; i < doubtful.length; i += 4) {
        await wait(300);
        for (const a of await Promise.all(doubtful.slice(i, i + 4).map(q => answered(q.href)))) {
          if (a === null) unread++; else if (!a) missing++;
        }
      }
      const total = need.length + most - run.all.length;
      const state = missing >= total ? 'empty' : missing ? 'partial' : unread ? 'unclear' : 'submitted';
      states.add(state);
      const sum = key => Math.round(need.reduce((s, q) => s + q[key], 0) * 100) / 100;
      const grade = { got: sum('got'), max: sum('max'), total, missing, ungraded: need.filter(q => q.mark === '未').length,
                      passed: run.mark === '合' ? true : run.mark === '否' ? false : null };
      if (!best || missing < best.grade.missing) best = { state, fileName: null, grade };
      if (!strict && state === 'submitted') break;
    }
    return strict && states.size > 1 ? none : JSON.stringify(best);
    """

    /// レポートの提出ページを読む。ファイルを1つ出すだけの形でなければ unsupported とする
    static let reportPage = common + rich + answerFrame + media + """
    const result = o => JSON.stringify(Object.assign(
      { state: '', note: [], canStart: false, hasMedia: false, media: [], ready: true, tips: [], overwrites: false }, o));
    if (answerDoc) {
      if (answerDoc.readyState !== 'complete') return null;
      const form = answerDoc.answer_form;
      const inputs = [...form.elements].filter(e => !/^(hidden|button|submit|reset|fieldset)$/.test(e.type || ''));
      const styles = [...form.elements].filter(e => /^QuestionAnswer\\[\\d+\\]\\[style\\]$/.test(e.name || ''));
      const buttons = form.querySelectorAll('input[name=report_upload]');
      const simple = inputs.length === 1 && inputs[0].type === 'file' && styles.length === 1 && styles[0].value === 'report'
        && buttons.length === 1 && !form.querySelector('[onclick*="nextPage"], [onclick*="prevPage"]');
      if (!simple) return result({ state: 'unsupported' });
      const q = frames.find(d => /dqstn_question/.test(d.location.pathname) && d.readyState === 'complete');
      const text = q && (q.querySelector('.question') || q.body), shown = q ? pick(q.body) : { list: [], other: '' };
      return result({
        state: 'form', ready: !!q, note: rich(text),
        hasMedia: !!shown.other, media: shown.list,
        tips: [...form.querySelectorAll('.tips')].map(tx).filter(Boolean),
        overwrites: /,\\s*true\\s*\\)/.test(buttons[0].getAttribute('onclick') || '')
      });
    }
    for (const d of frames) {
      const info = d.querySelector('#ContentInfo');
      if (d.readyState !== 'complete' || !info) continue;
      const form = info.closest('form') || d;
      return result({
        state: 'info', note: rich(info.querySelector('td')),
        canStart: !!form.querySelector('input[name=next]') && !form.querySelector('input[type=password], input[type=text]')
      });
    }
    return null;
    """

    /// arguments: chunk (Base64), first。大きなファイルを分けて受け取る
    static let attachPart = """
    if (first) window.__wcmParts = [];
    window.__wcmParts.push(Uint8Array.from(atob(chunk), c => c.charCodeAt(0)));
    """

    /// arguments: name, type。受け取った内容を、ページのファイル欄に入れる
    static let attachFile = rich + answerFrame + """
    const w = answerDoc && answerDoc.defaultView;
    const input = answerDoc && answerDoc.answer_form.querySelector('input[type=file]');
    if (!input || !window.__wcmParts) return false;
    const box = new w.DataTransfer();
    box.items.add(new w.File(window.__wcmParts, name, { type }));
    window.__wcmParts = null;
    input.files = box.files;
    input.dispatchEvent(new w.Event('input', { bubbles: true }));
    input.dispatchEvent(new w.Event('change', { bubbles: true }));
    return true;
    """

    /// arguments: name, bytes。送る直前に、欄の中身が選んだファイルのままかを確かめる
    static let attached = rich + answerFrame + """
    const input = answerDoc && answerDoc.answer_form.querySelector('input[type=file]');
    return !!input && input.files.length === 1 && input.files[0].name === name && input.files[0].size === bytes;
    """

    /// WebClass の「レポート提出」を押す
    static let sendReport = rich + answerFrame + """
    const button = answerDoc && answerDoc.answer_form.querySelector('input[name=report_upload]');
    if (!button) return false;
    answerDoc.defaultView.__wcmSent = true;
    button.click();
    return true;
    """

    /// 送信後のページ。null = まだ切り替わっていない / true = ファイルが登録された
    static let reportSent = rich + answerFrame + """
    if (!answerDoc || answerDoc.readyState !== 'complete' || answerDoc.defaultView.__wcmSent) return null;
    const form = answerDoc.answer_form, button = form.querySelector('input[name=report_upload]');
    const link = form.querySelector('a[href*="file_down.php"][href*="target_type=report"]');
    const named = !!link && !!new URL(link.getAttribute('href'), answerDoc.location.href).searchParams.get('file');
    return named || (!!button && /,\\s*true\\s*\\)/.test(button.getAttribute('onclick') || ''));
    """

    /// WebClass の「終了」を押す
    static let finishReport = rich + answerFrame + """
    const button = answerDoc && answerDoc.querySelector('#GradeBtn');
    if (!button) return false;
    button.click();
    return true;
    """

    // MARK: 自習・テスト・アンケート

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

    /// 問題に添えられた音声と画像。それ以外の埋め込みがあれば other を立てる
    private static let media = """
    const pick = (root, inForm) => {
      const list = [], seen = new Set(), nodes = [];
      // ページの末尾に置かれた、見えない部品は数えない
      const all = s => [...root.querySelectorAll(s)].filter(e => !e.closest('[data-v-app], [hidden], [style*="display: none"], [style*="display:none"]') && !e.closest(mathSel));
      // 数式の部品などは、大きさのない図をページに置く。見えているものだけを数える
      const live = !!root.ownerDocument.defaultView;
      const seen1 = e => {
        if (!live) return true;
        const r = e.getBoundingClientRect(), s = root.ownerDocument.defaultView.getComputedStyle(e);
        return r.width > 1 && r.height > 1 && s.visibility !== 'hidden' && s.opacity !== '0';
      };
      const odd = all('canvas, math, svg' + (inForm ? '' : ', input:not([type=hidden]), textarea, select')).find(seen1);
      let other = odd ? odd.nodeName.toLowerCase() : '';
      let at = null;
      const add = (kind, url) => { if (!url) return; nodes.push([at, { kind, url }]); if (!seen.has(url)) { seen.add(url); list.push({ kind, url }); } };
      for (const e of all('img, embed, object, audio, video, iframe')) {
        at = e;
        const inner = e.querySelector('source[src]');
        const raw = e.getAttribute('src') || e.getAttribute('data') || (inner && inner.getAttribute('src'));
        if (!raw || /^data:/.test(raw)) { if (!e.closest('object, audio, video') || e.tagName === 'OBJECT') other = other || e.nodeName.toLowerCase(); continue; }
        const url = new URL(raw, root.baseURI || location.href).href;
        if (e.tagName === 'IMG') add('image', url);
        else if (e.tagName === 'AUDIO' || /^audio/.test(e.type || '') || /\\.(mp3|m4a|wav|aac)([?&]|$)/i.test(url)) add('audio', url);
        else if (e.tagName === 'VIDEO' && !e.querySelector('track') || /^video/.test(e.type || '') || /\\.(mp4|m4v|mov)([?&]|$)/i.test(url)) add('video', url);
        else if (e.tagName === 'IFRAME' && /^https?:/.test(url)) { if (seen1(e)) add('embed', url); }
        else other = other || e.nodeName.toLowerCase();
      }
      return { list, other, nodes };
    };
    """

    private static let fill = """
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

    private static let readAnswer = common + rich + media + """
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

    private static let answerFrame = """
    const answerDoc = frames.find(d => d.answer_form && d.answer_form.sendCmd);
    """

    /// 文章を改行とリンクだけの形にする
    static let rich = """
    const rich = root => {
      const runs = [];
      const put = (text, href) => { if (text) runs.push({ text, href: href || null }); };
      const line = () => { if (runs.length && !runs[runs.length - 1].text.endsWith('\\n')) put('\\n'); };
      const formula = n => typeof mathOf === 'function' && n.nodeType === 1 ? mathOf(n) : null;
      const walk = (node, href) => {
        for (const n of node.childNodes) {
          const tex = formula(n);
          if (tex !== null) { put(tex, href); continue; }
          if (n.nodeType === 3) {
            let s = n.nodeValue.replace(/¤\\s*/g, '').replace(/[ \\u00a0\\t\\r\\n]+/g, ' ');
            if (!runs.length || runs[runs.length - 1].text.endsWith('\\n')) s = s.replace(/^ /, '');
            put(s, href);
          } else if (n.nodeType === 1 && !/^(SCRIPT|STYLE)$/.test(n.tagName)) {
            if (n.tagName === 'BR') { put('\\n'); continue; }
            const block = /^(P|DIV|LI|TR|UL|OL|H[1-6]|TABLE)$/.test(n.tagName);
            if (block) line();
            if (n.tagName === 'LI') put('・');
            walk(n, n.tagName === 'A' && /^(https?|mailto):/.test(n.href) ? n.href : href);
            if (block) line();
            if (n.tagName === 'P') put('\\n');
          }
        }
      };
      if (root) walk(root, null);
      while (runs.length && !runs[0].text.trim()) runs.shift();
      while (runs.length && !runs[runs.length - 1].text.trim()) runs.pop();
      return runs;
    };
    const frames = [];
    const collect = w => { try { frames.push(w.document); for (let i = 0; i < w.frames.length; i++) collect(w.frames[i]); } catch {} };
    collect(window);
    """

    /// 開いた資料の目次、本文のファイル、添付を読む。準備ができるまでは null
    static let material = common + rich + EmbedScripts.findPlayer + """
    if (findPlayer()) return JSON.stringify({ state: 'player', note: [], canStart: false, pages: [] });
    for (const d of frames) {
      const box = d.querySelector('#json-data');
      if (d.readyState !== 'complete' || !box) continue;
      const data = JSON.parse(box.textContent);
      if (!data.text_urls) continue;
      const base = d.location.href, token = new URL(data.text_url || base, base).searchParams.get('acs_');
      const pages = Object.entries(data.text_urls).map(([key, value]) => {
        const url = new URL(value, base), q = url.searchParams;
        if (token && !q.get('acs_')) q.set('acs_', token);
        const row = d.querySelector('#TOCLayout tr[data-page="' + key + '"]');
        const links = row ? [...row.querySelectorAll('a[href*="file_down.php"]')] : [];
        return {
          number: Number(key),
          title: row ? [...row.querySelectorAll('span')].map(tx).filter(Boolean).join(' ') : '',
          url: url.href,
          file: q.get('file') && q.get('contents_url') ? new URL(q.get('contents_url') + q.get('file'), base).href : '',
          attachments: links.map(a => {
            const u = new URL(a.getAttribute('href'), base);
            return { name: u.searchParams.get('file_name') || tx(a), url: u.href };
          })
        };
      });
      return JSON.stringify({ state: 'pages', note: [], canStart: false, pages });
    }
    for (const d of frames) {
      const info = d.querySelector('#ContentInfo');
      if (d.readyState !== 'complete' || !info) continue;
      const form = info.closest('form') || d;
      return JSON.stringify({
        state: 'info', note: rich(info.querySelector('td')), pages: [],
        canStart: !!form.querySelector('input[name=next]') && !form.querySelector('input[type=password], input[type=text]')
      });
    }
    return null;
    """

    /// 資料の説明ページで「開始」を選ぶ。資料以外では使わない
    static let startMaterial = common + rich + """
    for (const d of frames) {
      const button = d.querySelector('#ContentInfo') && d.querySelector('input[name=next]');
      if (button) { button.click(); return true; }
    }
    return false;
    """

    static let notice = common + rich + """
    const body = document.querySelector('.msg-detail-body');
    if (!body) return null;
    const field = name => {
      const row = [...document.querySelectorAll('.msg-detail-header > div')].find(e => tx(e).startsWith(name));
      return tx(row).replace(/^[^::]*[::]\\s*/, '');
    };
    const heading = document.querySelector('.msg-detail-header').previousElementSibling;
    return JSON.stringify({
      title: tx(heading), issuer: field('発行元'), date: (field('発行日').match(/^[\\d\\/]+( [\\d:]+)?/) || [''])[0],
      body: rich(body), hasMedia: !!body.querySelector('img, table, iframe, video, audio, object, embed, canvas, svg')
    });
    """

    static let noticeList = common + noticeRows

    static let noticeRows = """
    const list = document.querySelector('.info-list');
    if (!list) return null;
    const notices = [...list.querySelectorAll('li')].map(li => {
      const a = li.querySelector('a[href*="information.php/post/"]');
      if (!a) return null;
      const m = tx(li.querySelector('.exhibitionInfo')).match(/^(.*?)\\s*-\\s*\\d{4}\\/(\\d{2}\\/\\d{2})/);
      const mark = a.querySelector('.mark1');
      return {
        id: a.getAttribute('href').match(/post\\/(\\d+)/)[1],
        title: tx(a).replace(/^\\[重要\\]\\s*/, ''), source: m ? m[1] : '', date: m ? m[2] : '', important: !!mark
      };
    }).filter(Boolean);
    const pager = tx(document.querySelector('.page-current')).match(/\\/\\s*(\\d+)/);
    const now = Number((tx(document.querySelector('.page-current')).match(/\\d+/) || [])[0]) || 1;
    return JSON.stringify({ notices, hasMore: !!pager && Number(pager[1]) > now });
    """

    /// WebClass のページをアプリの見た目に近づける(機能には触れない)
    static let theme = """
    if (location.pathname.startsWith('/webclass/') && document.documentElement) {
      const s = document.createElement('style');
      s.textContent = `
        body { font-family: -apple-system, 'Hiragino Sans', sans-serif !important; -webkit-text-size-adjust: 100%; }
        .panel, .list-group { border-radius: 16px !important; overflow: hidden; box-shadow: none !important; }
        .btn { border-radius: 999px !important; }
        .form-control { border-radius: 12px !important; font-size: 16px !important; }
      `;
      document.documentElement.appendChild(s);
    }
    """

    /// 資料の本文を iPhone の幅と文字で読めるようにする
    static let readable = """
    if (document.head) {
      if (!document.querySelector('meta[name=viewport]')) {
        const m = document.createElement('meta');
        m.name = 'viewport'; m.content = 'width=device-width, initial-scale=1';
        document.head.appendChild(m);
      }
      const s = document.createElement('style');
      s.textContent = `
        body { font: -apple-system-body; -webkit-text-size-adjust: 100%; margin: 16px; overflow-wrap: anywhere; }
        img, video { max-width: 100%; height: auto; }
      `;
      document.head.appendChild(s);
    }
    """
}
