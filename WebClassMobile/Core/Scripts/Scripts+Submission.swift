import Foundation

extension Scripts {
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
}
