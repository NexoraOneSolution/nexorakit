/* Shared page effects: header on scroll, scroll reveal, card spotlight, footer year.
   Content is fully visible without JavaScript; motion is skipped when the visitor asks for reduced motion. */
(function () {
  var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  var root = document.documentElement;
  root.classList.add('js');

  // Footer year
  var years = document.querySelectorAll('[data-year]');
  for (var y = 0; y < years.length; y++) years[y].textContent = String(new Date().getFullYear());

  // Header gets a solid background and shadow once the page scrolls
  var header = document.querySelector('header');
  function onScroll() {
    if (header) header.classList.toggle('scrolled', window.scrollY > 8);
  }
  onScroll();
  window.addEventListener('scroll', onScroll, { passive: true });

  if (reduce || !('IntersectionObserver' in window)) return;

  // Scroll reveal: sections and cards fade up as they enter the screen
  var targets = document.querySelectorAll(
    'main section > h2, .section-heading, .feature, .platform, .trust-grid > div, .cli-downloads, .shots figure, .faq details, .steps li, .page h2, .toc, .callout, .footer-cta, .footer-grid > *'
  );
  var io = new IntersectionObserver(function (entries) {
    entries.forEach(function (e) {
      if (e.isIntersecting) {
        e.target.classList.add('in');
        io.unobserve(e.target);
      }
    });
  }, { rootMargin: '0px 0px -8% 0px', threshold: 0.08 });
  for (var i = 0; i < targets.length; i++) {
    var t = targets[i];
    // Stagger items that sit side by side in a grid
    var idx = Array.prototype.indexOf.call(t.parentNode.children, t);
    t.style.setProperty('--d', Math.min(idx, 6) * 60 + 'ms');
    t.classList.add('reveal');
    io.observe(t);
  }

  // Spotlight that follows the pointer on cards
  var cards = document.querySelectorAll('.feature, .download-card, .platform, .footer-cta, .contact-card');
  for (var c = 0; c < cards.length; c++) {
    cards[c].addEventListener('pointermove', function (ev) {
      var r = this.getBoundingClientRect();
      this.style.setProperty('--mx', ev.clientX - r.left + 'px');
      this.style.setProperty('--my', ev.clientY - r.top + 'px');
    });
  }
})();
