import Foundation

extension Scripts {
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
    if (error && error.textContent.trim() && (sent || steps.user)) return reply('rejected', error.textContent.split(user).join('入力した ID').replace(/\\s+/g, ' ').trim().slice(0, 200));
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
}
