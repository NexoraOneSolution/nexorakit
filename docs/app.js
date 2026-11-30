(function () {
  var REPO = 'NexoraOneSolution/nexorakit';
  var LATEST = 'https://github.com/' + REPO + '/releases/latest';

  // ---- Download button: pick the right installer for this visitor ----
  var platform = ((navigator.userAgentData && navigator.userAgentData.platform) || navigator.userAgent || '').toLowerCase();
  var detected = /mac|darwin|iphone|ipad/.test(platform) ? 'mac' : /linux|x11|cros/.test(platform) && !/android/.test(platform) ? 'linux' : 'windows';
  var OS = {
    windows: { label: 'Download for Windows', meta: 'Windows 10 & 11 · about 2 MB', match: /_x64-setup\.exe$/ },
    mac: { label: 'Download for macOS', meta: 'Intel & Apple Silicon · about 5 MB', match: /_universal\.dmg$/ },
    linux: { label: 'Download for Linux', meta: 'AppImage · also .deb and .rpm', match: /_amd64\.AppImage$/ }
  };
  var btn = document.getElementById('dlPrimary');
  var lbl = document.getElementById('dlLabel');
  var meta = document.getElementById('dlMeta');
  var assets = [];

  function setOs(os) {
    var o = OS[os];
    lbl.textContent = o.label;
    meta.textContent = o.meta;
    btn.href = LATEST;
    for (var i = 0; i < assets.length; i++) {
      if (o.match.test(assets[i].name)) { btn.href = assets[i].browser_download_url; break; }
    }
  }
  setOs(detected);

  fetch('https://api.github.com/repos/' + REPO + '/releases/latest', { headers: { Accept: 'application/vnd.github+json' } })
    .then(function (r) { return r.ok ? r.json() : null; })
    .then(function (rel) {
      if (!rel || !rel.assets) return;
      assets = rel.assets;
      setOs(detected);
      if (rel.tag_name) meta.textContent += ' · ' + rel.tag_name;
    })
    .catch(function () { /* the button still links to the releases page */ });

  var others = document.querySelectorAll('[data-os]');
  for (var i = 0; i < others.length; i++) {
    others[i].addEventListener('click', function (e) {
      e.preventDefault();
      detected = this.getAttribute('data-os');
      setOs(detected);
      btn.focus();
    });
  }

  // ---- IT pros: one-line command ----
  var WIN_CMD = 'irm https://nexorakit.nexoraonesolution.com | iex';
  var UNIX_CMD = 'curl -fsSL https://nexorakit.nexoraonesolution.com | sh';
  var tabWin = document.getElementById('tabWin');
  var tabUnix = document.getElementById('tabUnix');
  var cmdText = document.getElementById('cmdText');
  var btnCopy = document.getElementById('btnCopy');
  function setCmd(unix) {
    tabUnix.classList.toggle('active', unix);
    tabWin.classList.toggle('active', !unix);
    cmdText.textContent = unix ? UNIX_CMD : WIN_CMD;
  }
  setCmd(detected !== 'windows');
  tabWin.addEventListener('click', function () { setCmd(false); });
  tabUnix.addEventListener('click', function () { setCmd(true); });
  btnCopy.addEventListener('click', function () {
    navigator.clipboard.writeText(cmdText.textContent).then(function () {
      btnCopy.textContent = 'Copied!';
      setTimeout(function () { btnCopy.textContent = 'Copy'; }, 1800);
    });
  });
})();
