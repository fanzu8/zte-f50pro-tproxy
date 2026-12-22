/* Forward settings: load/save mode/stack/dev via API. */
(function () {
  'use strict';
  var form = document.getElementById('fwdform');
  var mode = document.getElementById('f_mode');
  var stack = document.getElementById('f_stack');
  var dev = document.getElementById('f_dev');
  var wStack = document.getElementById('w_stack');
  var wDev = document.getElementById('w_dev');
  var btn = form.querySelector('button[type=submit]');
  var busy = false;

  function syncMode() {
    var on = mode.value === 'tun';
    stack.disabled = !on;
    dev.disabled = !on;
    wStack.classList.toggle('off', !on);
    wDev.classList.toggle('off', !on);
  }

  function load() {
    AR.get('forward').then(function (d) {
      mode.value = d.mode || 'tun';
      stack.value = d.stack || 'gvisor';
      dev.value = d.dev || '';
      syncMode();
    }).catch(function (e) {
      AR.banner('err', '读取转发设置失败：' + (e && e.message ? e.message : '请求失败'));
      syncMode();
    });
  }

  mode.addEventListener('change', syncMode);
  form.addEventListener('submit', function () {
    if (busy) return;
    busy = true;
    btn.disabled = true;
    AR.post({
      action: 'save_forward',
      mode: mode.value,
      stack: stack.value,
      dev: dev.value.trim()
    }).then(function (d) {
      AR.banner('ok', d.message || '转发设置已保存并应用');
      load();
    }).catch(function (e) {
      AR.banner('err', '保存转发设置失败：' + (e && e.message ? e.message : '请求失败'));
    }).then(function () {
      busy = false;
      btn.disabled = false;
    });
  });

  syncMode();
  load();
})();
