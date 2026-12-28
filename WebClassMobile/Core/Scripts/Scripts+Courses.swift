import Foundation

extension Scripts {
    static let home = common + """
    const days = ['月曜日','火曜日','水曜日','木曜日','金曜日','土曜日','日曜日'];
    const course = a => named(cid(a), tx(a).replace(/^»\\s*/, '').replace(/\\s*新着メッセージ\\s*\\(\\d+\\)\\s*$/, ''));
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

    /// arguments: year。課題実施状況一覧と同じデータから、今年度のコースを読む。次の年度のものがあれば含める
    static let yearCourses = common + """
    const r = await fetch('/webclass/ip_mods.php/plugin/score_summary_table/courses', { credentials: 'same-origin', headers: { Accept: 'application/json' } });
    const all = r.ok ? await r.json() : null;
    if (!Array.isArray(all)) return null;
    return JSON.stringify(all.filter(c => Number(c.year) >= year && c.group_id)
      .map(c => named(String(c.group_id), plainWidth(String(c.group_name || '')).replace(/\\s+/g, ' ').trim())));
    """

    /// arguments: courseID
    static let course = common + """
    // 教材の一覧は後から描かれる。1件もないときは、本当にないのか、まだ描かれていないのかを確かめる
    const list = () => document.querySelectorAll('.cl-contentsList_listGroupItem');
    const isEmpty = () => /教材がありません/.test(document.body.innerText);
    for (const limit = Date.now() + 5000; Date.now() < limit && !list().length && !isEmpty();) await new Promise(done => setTimeout(done, 200));
    const scores = {};
    let lacksScores = true;
    for (let i = 0; i < 2 && lacksScores; i++) try {
      const r = await fetch('/webclass/course.php/' + courseID + '/scores', { credentials: 'same-origin' });
      if (r.ok) {
        const doc = new DOMParser().parseFromString(await r.text(), 'text/html');
        for (const tr of doc.querySelectorAll('#PersonalScoreSheet tr')) {
          // 同じ題名の教材があるので、題名ではなく教材の ID で結び付ける
          const a = tr.querySelector('.contents-title a'), td = tr.querySelector('td');
          const id = ((a && a.getAttribute('href') || '').match(/contents\\/([^\\/?#]+)/) || [])[1];
          if (id && td) scores[id] = tx(td);
        }
        lacksScores = !doc.querySelector('#PersonalScoreSheet');
      }
    } catch {}
    const date = '(\\\\d{4}/\\\\d{2}/\\\\d{2} \\\\d{2}:\\\\d{2})';
    const items = [];
    for (const row of list()) {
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
      const endsAt = Number(row.dataset.endDate);
      items.push({
        id: row.dataset.contentsId || null, endsAt: endsAt > 0 ? endsAt : null,
        folder: tx(folder && folder.querySelector('.panel-title')),
        title, category: tx(row.querySelector('.cl-contentsList_categoryLabel')),
        href: link ? norm(link.getAttribute('href')) : '',
        isNew: !!row.querySelector('.cl-contentsList_new'),
        start, end, needsResubmission: again, status, score: score === undefined ? null : score,
        execCount: row.dataset.execCount === undefined ? null : Number(row.dataset.execCount)
      });
    }
    return JSON.stringify({ items, lacksScores, lacksItems: !items.length && !isEmpty() });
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
}
