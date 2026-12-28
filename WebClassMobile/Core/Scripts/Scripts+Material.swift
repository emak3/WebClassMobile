import Foundation

extension Scripts {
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
}
