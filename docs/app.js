(function () {
  var REPO = 'NexoraOneSolution/nexorakit';
  var LATEST = 'https://github.com/' + REPO + '/releases/latest';
  var RELEASE_API = 'https://api.github.com/repos/' + REPO + '/releases/latest';

  // ---- Download button: pick the right installer for this visitor ----
  var platform = ((navigator.userAgentData && navigator.userAgentData.platform) || navigator.userAgent || '').toLowerCase();
  var ua = (navigator.userAgent || '').toLowerCase();
  var detected = /android/.test(ua) || /android/.test(platform) ? 'android'
    : /mac|darwin|iphone|ipad/.test(platform) ? 'mac'
    : /linux|x11|cros/.test(platform) ? 'linux' : 'windows';
  var androidApkUrl = '';
  var OS = {
    windows: { label: 'Download for Windows', meta: 'Windows 10 & 11', match: /_x64-setup\.exe$/i },
    mac: { label: 'Download for macOS', meta: 'Intel & Apple silicon', match: /_universal\.dmg$/i },
    linux: { label: 'Download for Linux', meta: 'AppImage · DEB · RPM', match: /_amd64\.AppImage$/i },
    android: { label: 'Download for Android', meta: 'Android 8.0+ · signed APK', match: /^NexoraOneKit-android-.+\.apk$/i }
  };
  var btn = document.getElementById('dlPrimary');
  var lbl = document.getElementById('dlLabel');
  var meta = document.getElementById('dlMeta');
  var releaseVersion = document.getElementById('releaseVersion');
  var releaseStatus = document.getElementById('releaseStatus');
  var releaseNotes = document.getElementById('releaseNotes');
  var assets = [];
  var releaseTag = '';

  function findAsset(pattern) {
    for (var i = 0; i < assets.length; i++) {
      if (pattern.test(assets[i].name)) return assets[i];
    }
    return null;
  }

  function setOs(os) {
    var o = OS[os];
    lbl.textContent = o.label;
    meta.textContent = o.meta + (releaseTag ? ' · ' + releaseTag : ' · latest release');
    var asset = findAsset(o.match);
    if (os === 'android') btn.href = asset ? asset.browser_download_url : (androidApkUrl || 'android.html');
    else btn.href = asset ? asset.browser_download_url : LATEST;
  }
  setOs(detected);

  var downloadAssets = [
    ['downloadWinExe', /^NexoraKit_.+_x64-setup\.exe$/i],
    ['downloadWinMsi', /^NexoraKit_.+_x64_en-US\.msi$/i],
    ['downloadMac', /^NexoraKit_.+_universal\.dmg$/i],
    ['downloadAppImage', /^NexoraKit_.+_amd64\.AppImage$/i],
    ['downloadDeb', /^NexoraKit_.+_amd64\.deb$/i],
    ['downloadRpm', /^NexoraKit-.+\.rpm$/i],
    ['downloadCliWindows', /^get\.ps1$/i],
    ['downloadCliUnix', /^get\.sh$/i]
  ];

  function updateDownloadLinks() {
    var missing = 0;
    for (var i = 0; i < downloadAssets.length; i++) {
      var link = document.getElementById(downloadAssets[i][0]);
      var asset = findAsset(downloadAssets[i][1]);
      link.href = asset ? asset.browser_download_url : LATEST;
      if (!asset) missing++;
    }
    return missing;
  }

  fetch(RELEASE_API, { headers: { Accept: 'application/vnd.github+json' } })
    .then(function (r) {
      if (!r.ok) throw new Error('GitHub release API returned ' + r.status);
      return r.json();
    })
    .then(function (rel) {
      if (!rel || !Array.isArray(rel.assets)) throw new Error('Latest release has no asset list');
      assets = rel.assets;
      releaseTag = rel.tag_name || '';
      releaseVersion.textContent = releaseTag || 'Latest release';
      releaseNotes.href = rel.html_url || LATEST;
      var missingAssets = updateDownloadLinks();
      releaseStatus.textContent = missingAssets
        ? 'Some download formats are not included in this release. Use All releases to check available assets.'
        : 'Download links are connected to the latest GitHub release.';
      setOs(detected);
    })
    .catch(function () {
      releaseVersion.textContent = 'GitHub Releases';
      releaseStatus.textContent = 'The live asset list could not be loaded. Download cards still open the latest releases page.';
    });

  fetch('https://api.github.com/repos/NexoraOneSolution/nexorakit/releases?per_page=10', { headers: { Accept: 'application/vnd.github+json' } })
    .then(function (r) { return r.ok ? r.json() : []; })
    .then(function (list) {
      if (!Array.isArray(list)) return;
      // Newest published release that carries the phone app (shared vX.Y.Z or legacy android-vX.Y.Z).
      var apk = null;
      list.some(function (rel) {
        if (rel.draft || !/^(android-)?v\d/i.test(rel.tag_name || '') || !Array.isArray(rel.assets)) return false;
        apk = rel.assets.find(function (a) { return /\.apk$/i.test(a.name || ''); }) || null;
        return !!apk;
      });
      var link = document.getElementById('downloadAndroid');
      if (apk && apk.browser_download_url) {
        androidApkUrl = apk.browser_download_url;
        if (link) link.href = androidApkUrl;
        if (detected === 'android') setOs('android');
      }
    })
    .catch(function () {});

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
  setCmd(detected === 'mac' || detected === 'linux');
  tabWin.addEventListener('click', function () { setCmd(false); });
  tabUnix.addEventListener('click', function () { setCmd(true); });
  btnCopy.addEventListener('click', function () {
    navigator.clipboard.writeText(cmdText.textContent).then(function () {
      btnCopy.textContent = 'Copied!';
      setTimeout(function () { btnCopy.textContent = 'Copy'; }, 1800);
    });
  });
})();
