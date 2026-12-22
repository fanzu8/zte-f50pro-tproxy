/* Subscription management: load full URLs, save/clear via API. */
(function () {
  'use strict';
  var form = document.getElementById('subsform');
  var btn = form.querySelector('button[type=submit]');
  var busy = false;

  function setCurrent(d) {
    ['1', '2', '3'].forEach(function (n) {
      var el = document.getElementById('cur' + n);
      if (el) el.textContent = d['sub' + n] ? d['sub' + n] : '未设置';
    });
  }

  function load() {
    AR.get('subs').then(setCurrent).catch(function (e) {
      AR.banner('err', '读取订阅失败：' + (e && e.message ? e.message : '请求失败'));
    });
  }

  form.addEventListener('submit', function () {
    if (busy) return;
    var u1 = document.getElementById('sub1').value.trim();
    var u2 = document.getElementById('sub2').value.trim();
    var u3 = document.getElementById('sub3').value.trim();
    if (!u1 && !u2 && !u3) {
      AR.banner('err', '没有填写新的订阅链接');
      return;
    }
    busy = true;
    btn.disabled = true;
    AR.post({ action: 'save_subs', sub1: u1, sub2: u2, sub3: u3 }).then(function (d) {
      AR.banner('ok', d.message || '订阅已更新并应用');
      form.reset();
      load();
    }).catch(function (e) {
      AR.banner('err', '更新订阅失败：' + (e && e.message ? e.message : '请求失败'));
    }).then(function () {
      busy = false;
      btn.disabled = false;
    });
  });

  Array.prototype.forEach.call(document.querySelectorAll('button[data-clear]'), function (b) {
    b.addEventListener('click', function () {
      var slot = b.getAttribute('data-clear');
      if (busy) return;
      if (!confirm('清空订阅' + slot + '？')) return;
      busy = true;
      AR.post({ action: 'clear_sub', slot: slot }).then(function (d) {
        AR.banner('ok', d.message || ('订阅' + slot + ' 已清空并应用'));
        load();
      }).catch(function (e) {
        AR.banner('err', '清空订阅失败：' + (e && e.message ? e.message : '请求失败'));
      }).then(function () { busy = false; });
    });
  });

  load();
})();
