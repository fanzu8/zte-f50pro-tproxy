/* Console page: load state, AJAX toggles, no full-page reload. */
(function () {
  'use strict';
  var proxy = document.getElementById('sw_proxy');
  var usb = document.getElementById('sw_usb');
  var hotspot = document.getElementById('sw_hotspot');

  function syncSub() {
    var on = !!proxy.checked;
    [usb, hotspot].forEach(function (el) {
      var row = el.closest('.subrow');
      el.disabled = !on;
      if (row) row.classList.toggle('disabled', !on);
    });
  }

  function load() {
    AR.get('state').then(function (d) {
      proxy.checked = !!d.proxy_enable;
      usb.checked = !!d.proxy_usb;
      hotspot.checked = !!d.proxy_hotspot;
      syncSub();
    }).catch(function (e) {
      AR.banner('err', '读取状态失败：' + (e && e.message ? e.message : '请求失败'));
      syncSub();
    });
    AR.get('config').then(function (c) {
      var m = document.getElementById('link_mihomo');
      var z = document.getElementById('link_zte');
      if (m && c.panel_url) m.href = c.panel_url;
      if (z && c.original_url) z.href = c.original_url;
    }).catch(function (e) {
      AR.banner('err', '读取界面配置失败：' + (e && e.message ? e.message : '请求失败'));
    });
  }

  function bindToggle(el, action) {
    el.addEventListener('change', function () {
      var prev = !el.checked;
      el.disabled = true;
      AR.post({ action: action, value: el.checked ? '1' : '0' }).then(function () {
        AR.banner('', '');
        el.disabled = false;
        syncSub();
      }).catch(function (e) {
        el.checked = prev;
        el.disabled = false;
        AR.banner('err', '操作失败：' + (e && e.message ? e.message : '请求失败'));
        syncSub();
      });
    });
  }

  proxy.addEventListener('change', syncSub);
  bindToggle(proxy, 'set_proxy');
  bindToggle(usb, 'set_usb');
  bindToggle(hotspot, 'set_hotspot');
  load();
})();
