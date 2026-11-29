(function () {
  const WIN_CMD = 'irm https://nexorakit.nexoraonesolution.com | iex';
  const UNIX_CMD = 'curl -fsSL https://nexorakit.nexoraonesolution.com | sh';

  const tabWin = document.getElementById('tabWin');
  const tabUnix = document.getElementById('tabUnix');
  const cmdText = document.getElementById('cmdText');
  const btnCopy = document.getElementById('btnCopy');

  function setOs(os) {
    if (os === 'unix') {
      tabUnix.classList.add('active');
      tabWin.classList.remove('active');
      cmdText.textContent = UNIX_CMD;
    } else {
      tabWin.classList.add('active');
      tabUnix.classList.remove('active');
      cmdText.textContent = WIN_CMD;
    }
  }

  let detected = 'win';
  const platform = (navigator.userAgentData && navigator.userAgentData.platform) || navigator.userAgent || '';
  if (/linux|mac|darwin|x11/i.test(platform) && !/windows/i.test(platform)) {
    detected = 'unix';
  }
  setOs(detected);

  tabWin.addEventListener('click', function () { setOs('win'); });
  tabUnix.addEventListener('click', function () { setOs('unix'); });

  btnCopy.addEventListener('click', function () {
    navigator.clipboard.writeText(cmdText.textContent).then(function () {
      btnCopy.textContent = 'Copied!';
      setTimeout(function () { btnCopy.textContent = 'Copy'; }, 1800);
    });
  });
})();
