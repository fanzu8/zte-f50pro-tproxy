/* Login page: show error from /login/?error=1, dismissible. */
(function () {
  'use strict';
  if (location.search.indexOf('error=1') < 0) return;
  if (window.AR && AR.banner) AR.banner('err', '口令不正确');
})();
