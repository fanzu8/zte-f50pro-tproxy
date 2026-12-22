/* Shared API helper and dismissible banners for static pages. */
(function () {
  'use strict';

  function request(url, opts) {
    return fetch(url, opts).then(function (r) {
      return r.text().then(function (t) {
        var d = null;
        try { d = JSON.parse(t); } catch (e) { /* ignore */ }
        if (r.status === 401) {
          window.location.replace('/login/');
          throw new Error('未登录');
        }
        if (!r.ok || !d || d.ok === false) {
          throw new Error((d && d.error) || ('HTTP ' + r.status));
        }
        return d;
      });
    });
  }

  function banner(kind, msg) {
    var box = document.getElementById('banner') || document.getElementById('errbox');
    if (!box) return;
    box.textContent = '';
    if (!kind || !msg) return;
    var div = document.createElement('div');
    div.className = kind === 'ok' ? 'ok' : (kind === 'err' ? 'err' : 'note');
    div.appendChild(document.createTextNode(msg));
    var b = document.createElement('button');
    b.type = 'button';
    b.className = 'x';
    b.textContent = '×';
    b.onclick = function () { box.textContent = ''; };
    div.appendChild(b);
    box.appendChild(div);
  }

  window.AR = {
    get: function (action) {
      return request('/cgi-bin/api?action=' + encodeURIComponent(action), {
        cache: 'no-store',
        credentials: 'same-origin'
      });
    },
    post: function (params) {
      return request('/cgi-bin/api', {
        method: 'POST',
        credentials: 'same-origin',
        headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams(params).toString()
      });
    },
    banner: banner
  };
})();
