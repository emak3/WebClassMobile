import Foundation

/// WebClass のページで使う JavaScript。提出の部分(attach〜finishReport)のほかは、読み取りだけを行う。
/// ここには、ほかから組み合わせて使う部品を置く
enum Scripts {
    static let common = EmbedScripts.math + """
    // 丸数字は数字に直すと「①6問」が「16問」になってしまうので、そのまま残す
    const plainWidth = s => s.replace(/[^①-⓿❶-➓㉑-㊿℀-⅏]+/g, x => x.normalize('NFKC'));
    const tx = e => plainWidth(flat(e)).replace(/\\s+/g, ' ').trim();
    // 「科目名 (2026-後期-火1・2)」を、名前と時期に分ける
    const named = (id, text) => {
      const m = text.match(/^(.*?)\\s*\\((\\d{4}-[^()]*)\\)$/);
      return m ? { id, name: m[1], detail: m[2] } : { id, name: text, detail: '' };
    };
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
    static let document = """
    const documentOf = async r => {
      const text = await r.text();
      if (text.length < 4000 && /location\\.(href|replace)[^\\n]*login\\.php/.test(text)) throw new Error('signed out');
      return new DOMParser().parseFromString(text, 'text/html');
    };

    """

    /// arguments: target。コースページにある教材のリンクを選ぶ
    static let openItem = common + """
    for (const a of document.querySelectorAll('.cl-contentsList_listGroupItem a[href]')) {
      if (norm(a.getAttribute('href')) === target) { a.click(); return true; }
    }
    return false;
    """

    /// 問題に添えられた音声と画像。それ以外の埋め込みがあれば other を立てる
    static let media = """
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

    static let answerFrame = """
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
