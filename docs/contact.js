(function () {
  const API_URL = 'https://nexorakit-forms.nexoraonesolution.com/api/contact';
  const params = new URLSearchParams(window.location.search);

  if (params.get('version')) document.getElementById('app_version').value = params.get('version');
  if (params.get('os')) document.getElementById('os').value = params.get('os');

  const reqType = document.getElementById('request_type');
  const pcGroup = document.getElementById('pcCountGroup');
  function togglePcCount() {
    const biz = ['business-quote', 'branded-version', 'remote-management', 'custom-preset'].includes(reqType.value);
    pcGroup.classList.toggle('hidden', !biz);
  }
  reqType.addEventListener('change', togglePcCount);
  togglePcCount();

  const form = document.getElementById('contactForm');
  const statusBox = document.getElementById('statusBox');
  const btnSubmit = document.getElementById('btnSubmit');

  form.addEventListener('submit', async function (e) {
    e.preventDefault();
    btnSubmit.disabled = true;
    btnSubmit.textContent = 'Sending...';
    statusBox.className = 'status-box hidden';

    try {
      const fd = new FormData(form);
      const resp = await fetch(API_URL, { method: 'POST', body: fd });
      const data = await resp.json();
      if (resp.ok && data.ok) {
        statusBox.textContent = 'Request received! Your reference ID is ' + data.id + '. Check your email for confirmation.';
        statusBox.className = 'status-box status-ok';
        form.reset();
      } else {
        throw new Error(data.error || 'Submission failed');
      }
    } catch (err) {
      statusBox.textContent = 'Error: ' + err.message;
      statusBox.className = 'status-box status-err';
    } finally {
      btnSubmit.disabled = false;
      btnSubmit.textContent = 'Send Request';
      if (window.turnstile) { window.turnstile.reset(); }
    }
  });
})();
