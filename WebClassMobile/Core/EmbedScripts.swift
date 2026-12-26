/// 数式や埋め込み教材を扱う JavaScript
enum EmbedScripts {
    /// ページの数式(MathML、MathJax、KaTeX)を TeX の文字にそろえる。表示はアプリが行う
    static let math = #"""
    const mathSel = '.MathJax_Preview, .MathJax_Display, .MathJax_SVG_Display, .MJXc-display, .MathJax, .MathJax_CHTML, .MathJax_SVG, .MathJax_MathML, mjx-container, .katex-display, .katex, math, script[type^="math/"]';
    const texNames = /^(sin|cos|tan|cot|sec|csc|sinh|cosh|tanh|arcsin|arccos|arctan|log|ln|exp|lg|det|dim|ker|deg|arg|gcd|lim|max|min|sup|inf)$/;
    const texOver = { '¯': 'overline', '‾': 'overline', '―': 'overline', '_': 'overline', '^': 'hat', 'ˆ': 'hat', '~': 'tilde', '˜': 'tilde', '→': 'vec', '⃗': 'vec', '˙': 'dot', '.': 'dot', '¨': 'ddot', '⏞': 'overbrace' };
    const texOf = n => {
      if (n.nodeType !== 1) return '';
      const kids = [...n.children], all = () => kids.map(texOf).join(' '), arg = i => '{' + (kids[i] ? texOf(kids[i]) : '') + '}';
      const esc = s => s.replace(/[\u2061-\u2064]/g, '').replace(/\\/g, '\\backslash ').replace(/[{}%#&_$]/g, '\\$&').replace(/\^/g, '\\hat{}');
      const words = s => '\\text{' + s.replace(/[{}\\]/g, '') + '}';
      const fence = s => !s ? '.' : /^[{}]$/.test(s) ? '\\' + s : s === '‖' ? '\\Vert ' : s;
      const own = n.textContent.replace(/\s+/g, ' ').trim();
      const rowOf = list => {
        const a = list[0], b = list[list.length - 1], isMo = e => e && e.localName === 'mo';
        const left = isMo(a) ? a.textContent.trim() : '', right = isMo(b) && list.length > 1 ? b.textContent.trim() : '';
        if (/^[(\[{|‖⟨⌈⌊]$/.test(left) && /^[)\]}|‖⟩⌉⌋]$/.test(right)) return '\\left' + fence(left) + ' ' + list.slice(1, -1).map(texOf).join(' ') + ' \\right' + fence(right);
        if (/^[{\[|]$/.test(left) && list.slice(1).some(e => e.localName === 'mtable' || e.querySelector('mtable'))) return '\\left' + fence(left) + ' ' + list.slice(1).map(texOf).join(' ') + ' \\right.';
        return list.map(texOf).join(' ');
      };
      switch (n.localName) {
        case 'math': case 'mrow': case 'mstyle': case 'mpadded': case 'merror': case 'mtd': case 'maction': return rowOf(kids);
        case 'semantics': return kids[0] ? texOf(kids[0]) : '';
        case 'annotation': case 'annotation-xml': case 'mphantom': case 'none': case 'mprescripts': return '';
        case 'mi': {
          const s = own;
          if (!s) return '';
          if (texNames.test(s)) return '\\' + s + ' ';
          const v = n.getAttribute('mathvariant') || '';
          if ([...s].length > 1) return '\\operatorname{' + s.replace(/[{}\\]/g, '') + '}';
          return /bold/.test(v) ? '\\mathbf{' + esc(s) + '}' : v === 'normal' ? '\\mathrm{' + esc(s) + '}' : v === 'double-struck' ? '\\mathbb{' + esc(s) + '}' : v === 'script' ? '\\mathcal{' + esc(s) + '}' : esc(s) + ' ';
        }
        case 'mn': return esc(own);
        case 'mo': return own === '‖' ? '\\Vert ' : /^[a-z]{2,}$/i.test(own) ? '\\operatorname{' + own + '}' : own === "'" ? '′' : esc(own) + ' ';
        case 'mtext': case 'ms': return own ? words(n.textContent.replace(/[\s\u00a0]+/g, ' ')) : '\\ ';
        case 'mspace': return parseFloat(n.getAttribute('width')) >= 1 ? '\\quad ' : '\\, ';
        case 'mfrac': return (/^0/.test(n.getAttribute('linethickness') || '') ? '\\swcstack' : '\\frac') + arg(0) + arg(1);
        case 'msqrt': return '\\sqrt{' + all() + '}';
        case 'mroot': return '\\sqrt[' + (kids[1] ? texOf(kids[1]) : '') + ']' + arg(0);
        case 'msup': return arg(0) + '^' + arg(1);
        case 'msub': return arg(0) + '_' + arg(1);
        case 'msubsup': return arg(0) + '_' + arg(1) + '^' + arg(2);
        case 'mover': { const mark = texOver[(kids[1] || n).textContent.trim()]; return mark ? '\\' + mark + arg(0) : '\\mathop' + arg(0) + '\\limits^' + arg(1); }
        case 'munder': return /^[_¯‾―]$/.test((kids[1] || n).textContent.trim()) ? '\\underline' + arg(0) : '\\mathop' + arg(0) + '\\limits_' + arg(1);
        case 'munderover': return '\\mathop' + arg(0) + '\\limits_' + arg(1) + '^' + arg(2);
        case 'mfenced': {
          const seps = n.hasAttribute('separators') ? n.getAttribute('separators').trim() : ',';
          return '\\left' + fence(n.hasAttribute('open') ? n.getAttribute('open').trim() : '(') + ' ' + kids.map((k, i) => (i && seps ? seps[Math.min(i - 1, seps.length - 1)] : '') + texOf(k)).join(' ') + ' \\right' + fence(n.hasAttribute('close') ? n.getAttribute('close').trim() : ')');
        }
        case 'mtable': return '\\begin{matrix}' + kids.map(r => [...r.children].slice(r.localName === 'mlabeledtr' ? 1 : 0).map(texOf).join(' & ')).join(' \\\\ ') + '\\end{matrix}';
        default: return kids.length ? all() : own ? words(own) : '';
      }
    };
    /// 数式でなければ null、もう読んだものの写しなら空
    const mathOf = e => {
      if (!e.matches || !e.matches(mathSel)) return null;
      if (e.matches('.MathJax_Preview')) return '';
      const wrap = (t, block) => { t = (t || '').trim(); return !t ? '' : block ? '\\[' + t + '\\]' : '\\(' + t + '\\)'; };
      if (e.tagName === 'SCRIPT') {
        const p = e.previousElementSibling, type = e.getAttribute('type') || '';
        if (p && p.matches(mathSel) && !p.matches('.MathJax_Preview, script') && p.childNodes.length) return '';
        if (/mml/.test(type)) { const m = new DOMParser().parseFromString(e.textContent, 'text/html').querySelector('math'); return m ? wrap(texOf(m), m.getAttribute('display') === 'block') : ''; }
        return /asciimath/.test(type) ? e.textContent : wrap(e.textContent, /mode=display/.test(type));
      }
      const m = e.localName === 'math' ? e : e.querySelector('math');
      const block = e.matches('.MathJax_Display, .MathJax_SVG_Display, .MJXc-display, .katex-display, [display="true"], [display="block"]') || !!m && m.getAttribute('display') === 'block';
      if (m) return wrap(texOf(m), block);
      const note = e.querySelector('annotation[encoding="application/x-tex"]'), latex = e.querySelector('[data-latex]'), after = e.nextElementSibling;
      return wrap(note ? note.textContent : latex ? latex.getAttribute('data-latex') : after && after.matches('script[type^="math/tex"]') ? after.textContent : '', block) || e.textContent;
    };
    /// 数式を TeX に直した文字
    const flat = e => {
      if (!e) return '';
      if (e.nodeType === 1) { const whole = mathOf(e); if (whole !== null) return whole; }
      if (!e.querySelectorAll || !e.querySelector(mathSel)) return e.textContent || '';
      const texts = [...e.querySelectorAll(mathSel)].map(mathOf), copy = e.cloneNode(true);
      [...copy.querySelectorAll(mathSel)].forEach((n, i) => { if (!n.parentElement || !n.parentElement.closest(mathSel)) n.setAttribute('data-swcm', i); });
      copy.querySelectorAll('[data-swcm]').forEach(n => n.replaceWith(texts[Number(n.getAttribute('data-swcm'))]));
      return copy.textContent;
    };
    """#

    /// SCORM などの教材が動いているかを調べ、教材の部分に印を付ける。
    /// 学習の記録は、WebClass のページにある窓口(API)を教材が呼んで残すので、ページごと動かしておく
    static let findPlayer = #"""
    const findPlayer = () => {
      const docs = [];
      let holder = null;
      const visit = w => {
        try {
          const d = w.document;
          if (!holder && (w.API && typeof w.API.LMSInitialize === 'function' || w.API_1484_11 && typeof w.API_1484_11.Initialize === 'function')) holder = w;
          docs.push(d);
        } catch { return; }
        for (let i = 0; i < w.frames.length; i++) visit(w.frames[i]);
      };
      visit(window);
      if (!holder) return false;
      const above = new Set();
      for (let w = holder; ; w = w.parent) { above.add(w); if (w === w.parent) break; }
      let best = null, size = 10000;
      for (const d of docs) for (const f of d.querySelectorAll('iframe, frame')) {
        const box = f.getBoundingClientRect(), src = f.getAttribute('src') || '';
        let empty = !src || /^about:/.test(src);
        try { empty = empty && f.contentWindow.location.href === 'about:blank'; } catch { empty = false; }
        if (above.has(f.contentWindow) || empty || box.width * box.height <= size && !f.hasAttribute('data-swcfocus')) continue;
        // 教材の中の枠ではなく、いちばん外側の枠を選ぶ
        if (best && best.contentWindow && (() => { for (let w = f.contentWindow; w !== w.parent; w = w.parent) if (w.parent === best.contentWindow) return true; return false; })()) continue;
        best = f; size = f.hasAttribute('data-swcfocus') ? Infinity : box.width * box.height;
      }
      for (const d of docs) for (const f of d.querySelectorAll('[data-swcplay]')) if (f !== best) f.removeAttribute('data-swcplay');
      if (best) best.setAttribute('data-swcplay', '1');
      return true;
    };
    """#

    static let player = findPlayer + "return findPlayer();"

    /// arguments: id (空なら教材の枠), width (画面の幅), least (図を見せるときのページの最小の幅)。
    /// その部分だけがページいっぱいに見えるようにする。ページの作りは変えないので、動きはそのまま続く
    static let focus = findPlayer + #"""
    if (!id) findPlayer();
    const docs = [];
    const collect = w => { try { docs.push(w.document); for (let i = 0; i < w.frames.length; i++) collect(w.frames[i]); } catch {} };
    collect(window);
    let e = null;
    for (const d of docs) e = e || d.querySelector(id ? '[data-swc="' + CSS.escape(id) + '"]' : '[data-swcplay]');
    if (!e) return null;
    const natural = e.getBoundingClientRect(), isFrame = /^I?FRAME$/.test(e.tagName);
    const keep = (n, key, value) => { if (n.getAttribute(key) === value) return; if (!n.hasAttribute('data-swc-' + key)) n.setAttribute('data-swc-' + key, n.hasAttribute(key) ? '=' + n.getAttribute(key) : ''); n.setAttribute(key, value); };
    let fit = isFrame;
    for (let n = e; n; ) {
      const d = n.ownerDocument;
      if (!d.getElementById('swc-focus')) {
        const s = d.createElement('style');
        s.id = 'swc-focus';
        s.textContent = '[data-swcfocus]{position:fixed!important;left:0!important;top:0!important;right:auto!important;bottom:auto!important;margin:0!important;border:0!important;z-index:2147483647!important;max-width:none!important;max-height:none!important;background-color:#fff}'
          + '[data-swcfocus=own]{box-shadow:0 0 0 9999px #fff!important}[data-swcfocus=full]{width:100vw!important;height:100vh!important}[data-swcpath]{transform:none!important;filter:none!important;contain:none!important;perspective:none!important;will-change:auto!important;opacity:1!important;z-index:2147483647!important}'
          + 'html:has([data-swcfocus]),body:has([data-swcfocus]){overflow:hidden!important}';
        (d.head || d.documentElement).appendChild(s);
      }
      if (n.tagName === 'FRAME') {
        fit = false;
        for (let c = n, p = n.parentElement; p && p.tagName === 'FRAMESET'; c = p, p = p.parentElement) {
          const at = [...p.children].filter(x => /^FRAME(SET)?$/.test(x.tagName)).indexOf(c);
          for (const key of ['cols', 'rows']) {
            const parts = (p.getAttribute(key) || '').split(',');
            if (parts.length > 1) keep(p, key, parts.map((_, i) => i === at ? '*' : '0').join(','));
          }
          keep(p, 'border', '0'); keep(p, 'frameborder', '0');
        }
      } else {
        n.setAttribute('data-swcfocus', n === e && !isFrame ? 'own' : 'full');
        for (let p = n.parentElement; p && p !== d.body; p = p.parentElement) p.setAttribute('data-swcpath', '');
      }
      const w = d.defaultView;
      n = w && w !== w.parent ? w.frameElement : null;
    }
    // innerWidth は、拡大して見せている間は見えている幅になってしまう
    const top = document.documentElement.clientWidth || window.innerWidth;
    if (!isFrame) {
      // 図が画面より広いときだけ、ページの表示幅を広げて収める。押した位置がずれないよう、外からは拡大しない
      if (!e.dataset.swcw) e.dataset.swcw = String(Math.ceil(natural.width));
      let m = document.querySelector('meta[name=viewport]');
      if (!m) { m = document.createElement('meta'); m.name = 'viewport'; m.dataset.swcadded = '1'; (document.head || document.documentElement).appendChild(m); }
      keep(m, 'content', 'width=' + Math.round(Math.max(Number(e.dataset.swcw), width, least)));
      return true;
    }
    // 画面の幅に合わせられる教材は、その幅で組ませてから拡大する。はみ出す教材は、必要な幅で組ませる
    if (fit) {
      const apply = wide => {
        const scale = top / wide;
        e.style.setProperty('width', wide + 'px', 'important');
        e.style.setProperty('height', window.innerHeight / scale + 'px', 'important');
        e.style.setProperty('transform-origin', '0 0', 'important');
        e.style.setProperty('transform', 'scale(' + scale + ')', 'important');
      };
      let need = 0;
      try {
        const d = e.contentDocument;
        if (d && d.readyState === 'complete' && d.body) {
          apply(width);
          need = d.querySelector('frameset') ? 800 : Math.max(d.documentElement.scrollWidth, d.body.scrollWidth);
        }
      } catch { need = 800; }
      apply(Math.min(top, need > width * 1.03 ? need : width));
    }
    else {
      // 枠そのものは縮められないので、中のページを拡大して画面の幅で組ませる
      try {
        const d = e.contentDocument, r = d.documentElement;
        if (d.readyState === 'complete' && d.body && !d.querySelector('frameset') && r.dataset.swcz !== String(width)) {
          r.style.zoom = top / width;
          r.style.webkitTextSizeAdjust = '100%';
          const over = r.scrollWidth / r.clientWidth;
          if (over > 1.03) r.style.zoom = Math.max(1, top / width / over);
          r.dataset.swcz = String(width);
        }
      } catch {}
    }
    return true;
    """#

    /// arguments: width。教材だけの画面を、読める大きさで組ませる。はみ出す教材は必要な幅にする
    static let fitWindow = #"""
    if (!document.head || document.readyState !== 'complete') return false;
    let m = document.querySelector('meta[name=viewport]');
    if (m && !m.dataset.swc) return true;
    if (!m) { m = document.createElement('meta'); m.name = 'viewport'; m.dataset.swc = '1'; document.head.appendChild(m); }
    const need = document.querySelector('frameset') ? 800 : window.innerWidth <= width * 1.03 ? document.documentElement.scrollWidth : 0;
    if (m.dataset.at !== width + location.href || need > width * 1.03) {
      const wide = need > width * 1.03 ? need : width;
      m.content = 'width=' + Math.round(wide);
      m.dataset.at = width + location.href;
    }
    return true;
    """#

    /// 閉じる前に、ページを離れる合図を教材に送る。iOS はページを離れても unload を伝えないことがあり、
    /// そのままでは完了の記録が残らない。内側の教材から順に伝える
    static let leave = #"""
    const all = [];
    const visit = w => { try { w.document; } catch { return; } for (let i = 0; i < w.frames.length; i++) visit(w.frames[i]); all.push(w); };
    visit(window);
    for (const kind of ['beforeunload', 'pagehide', 'unload']) for (const w of all) {
      if (w.__wcmLeft && w.__wcmLeft.includes(kind)) continue;
      w.__wcmLeft = (w.__wcmLeft || []).concat(kind);
      try { w.dispatchEvent(new w.Event(kind, { cancelable: kind === 'beforeunload' })); } catch {}
    }
    return true;
    """#

    /// 元の並びに戻す
    static let unfocus = #"""
    const visit = w => {
      try {
        const d = w.document;
        const s = d.getElementById('swc-focus');
        if (s) s.remove();
        for (const e of d.querySelectorAll('[data-swcfocus]')) { e.removeAttribute('data-swcfocus'); if (/^I?FRAME$/.test(e.tagName)) for (const k of ['width', 'height', 'transform-origin', 'transform']) e.style.removeProperty(k); }
        if (d.documentElement.dataset.swcz) { d.documentElement.style.zoom = ''; d.documentElement.style.webkitTextSizeAdjust = ''; delete d.documentElement.dataset.swcz; }
        for (const e of d.querySelectorAll('[data-swcw]')) delete e.dataset.swcw;
        for (const e of d.querySelectorAll('meta[data-swcadded]')) { e.setAttribute('content', 'width=980'); e.remove(); }
        for (const e of d.querySelectorAll('[data-swcpath]')) e.removeAttribute('data-swcpath');
        for (const key of ['content', 'cols', 'rows', 'border', 'frameborder']) for (const e of d.querySelectorAll('[data-swc-' + key + ']')) {
          const old = e.getAttribute('data-swc-' + key);
          if (old) e.setAttribute(key, old.slice(1)); else e.removeAttribute(key);
          e.removeAttribute('data-swc-' + key);
        }
        for (let i = 0; i < w.frames.length; i++) visit(w.frames[i]);
      } catch {}
    };
    visit(window);
    return true;
    """#

    /// 埋め込みの種類を決める。LivePage の読み取りで使う
    static let embeds = #"""
    const fileName = u => { try { const p = new URL(u, location.href); return decodeURIComponent(p.searchParams.get('file_name') || p.searchParams.get('file') || p.pathname.split('/').pop()); } catch { return ''; } };
    const mediaKind = (u, type) => /^video\//.test(type || '') || /\.(mp4|m4v|mov|m3u8)$/i.test(fileName(u)) ? 'video' : /^audio\//.test(type || '') || /\.(mp3|m4a|wav|aac)$/i.test(fileName(u)) ? 'audio' : '';
    const isDocument = (u, type) => /pdf|msword|officedocument|ms-excel|ms-powerpoint/.test(type || '') || /\.(pdf|docx?|xlsx?|pptx?|zip|csv)$/i.test(fileName(u));
    const later = [];
    /// 図をそのまま絵にする。ページの書式は図の中に書き写す
    const drawSVG = async (svg, block) => {
      const box = svg.getBoundingClientRect(), copy = svg.cloneNode(true), from = [svg, ...svg.querySelectorAll('*')], to = [copy, ...copy.querySelectorAll('*')];
      if (from.length > 4000) throw new Error('large');
      from.forEach((n, i) => {
        const s = getComputedStyle(n);
        for (const k of ['fill', 'stroke', 'stroke-width', 'stroke-dasharray', 'opacity', 'fill-opacity', 'font-family', 'font-size', 'font-weight', 'text-anchor', 'color']) to[i].style.setProperty(k, s.getPropertyValue(k));
      });
      copy.setAttribute('xmlns', 'http://www.w3.org/2000/svg');
      copy.setAttribute('width', box.width); copy.setAttribute('height', box.height);
      const image = new Image();
      image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(new XMLSerializer().serializeToString(copy));
      await image.decode();
      const canvas = document.createElement('canvas'), scale = Math.min(3, 2400 / box.width);
      canvas.width = box.width * scale; canvas.height = box.height * scale;
      const c = canvas.getContext('2d');
      c.fillStyle = '#fff'; c.fillRect(0, 0, canvas.width, canvas.height);
      c.drawImage(image, 0, 0, canvas.width, canvas.height);
      svg.__wcmImage = canvas.toDataURL('image/png');
    };
    const embedBlock = (n, name, label) => {
      const box = n.getBoundingClientRect(), tag = n.tagName.toUpperCase(), base = n.ownerDocument.location.href;
      const abs = u => { try { return new URL(u, n.ownerDocument.baseURI).href; } catch { return ''; } };
      const title = label || (n.title || n.getAttribute('aria-label') || '').trim();
      const live = () => box.width > 48 && box.height > 20 ? { kind: 'live', id0: name(n), runs: [{ text: title, href: null }] } : null;
      if (tag === 'VIDEO' || tag === 'AUDIO') {
        const source = [...n.querySelectorAll('source[src]')].find(s => mediaKind(abs(s.getAttribute('src')), s.type)) || n.querySelector('source[src]');
        const url = n.getAttribute('src') ? abs(n.getAttribute('src')) : source ? abs(source.getAttribute('src')) : '';
        // 字幕つきや、スクリプトで流し込む動画は、ページの再生機能で動かす
        if (!/^https?:/.test(url) || n.querySelector('track')) return live();
        return { kind: 'media', media: tag.toLowerCase(), url, runs: [{ text: title, href: null }] };
      }
      if (tag === 'IFRAME' || tag === 'FRAME' || tag === 'OBJECT' || tag === 'EMBED') {
        const url = abs(n.getAttribute('src') || n.getAttribute('data') || ''), type = n.getAttribute('type') || '';
        if (/flash/.test(type) || /\.swf$/i.test(fileName(url))) return { kind: 'text', runs: [{ text: 'Flash の教材です。現在の iPhone やパソコンでは再生できません。', href: null }] };
        if (!/^https?:/.test(url)) return live();
        const media = mediaKind(url, type);
        if (media) return { kind: 'media', media, url, runs: [{ text: title, href: null }] };
        if (isDocument(url, type)) return { kind: 'file', url, runs: [{ text: title || fileName(url) || '資料', href: null }] };
        if (box.width < 40 || box.height < 40) return null;
        return { kind: 'embed', url, base, width: Math.round(box.width), height: Math.round(box.height), runs: [{ text: title, href: null }] };
      }
      if (tag === 'SVG') {
        if (box.width < 49 || box.height < 21) return null;
        if (n.__wcmFailed) return live();
        const block = { kind: 'image', url: n.__wcmImage || '', runs: [{ text: title || ((n.querySelector('title') || {}).textContent || '').trim(), href: null }] };
        if (!n.__wcmImage) later.push(drawSVG(n).then(() => { block.url = n.__wcmImage; }).catch(() => { n.__wcmFailed = true; Object.assign(block, live() || {}); }));
        return block;
      }
      return live();
    };
    """#
}
