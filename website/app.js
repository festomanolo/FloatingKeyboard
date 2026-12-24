/* ===========================================================================
   FloatingKeyboard — site behaviour
   Sound is routed through a real Web Audio graph (buffer -> gain -> analyser)
   so the hero trace is measured output rather than a decorative animation.
   =========================================================================== */
(function () {
  'use strict';

  var root = document.documentElement;
  root.classList.add('js');

  var reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)');

  /* ---------------------------------------------------------------------
     Sample sets
     Last entry of each set is the dedicated wide-key take where one exists.
     --------------------------------------------------------------------- */
  var PROFILES = {
    thocky: {
      keys:  ['assets/sounds/thock_0.mp3','assets/sounds/thock_1.mp3','assets/sounds/thock_2.mp3','assets/sounds/thock_3.mp3','assets/sounds/thock_4.mp3'],
      space: 'assets/sounds/thock_space.mp3'
    },
    clicky: {
      keys:  ['assets/sounds/clicky_0.mp3','assets/sounds/clicky_1.mp3','assets/sounds/clicky_2.mp3','assets/sounds/clicky_3.mp3','assets/sounds/clicky_4.mp3'],
      space: 'assets/sounds/clicky.wav'
    },
    tactile: {
      keys:  ['assets/sounds/tactile_0.mp3','assets/sounds/tactile_1.mp3','assets/sounds/tactile_2.mp3','assets/sounds/tactile_3.mp3','assets/sounds/tactile_4.mp3'],
      space: 'assets/sounds/tactile_backspace.mp3',
      enter: 'assets/sounds/tactile_enter.mp3'
    },
    futuristic: {
      keys:  ['assets/sounds/futuristic.wav'],
      space: 'assets/sounds/futuristic.wav'
    }
  };

  /* =====================================================================
     Switch engine
     ===================================================================== */
  function SwitchEngine() {
    this.profile = 'thocky';
    this.enabled = localStorage.getItem('fk-sound') !== 'off';
    this.ctx = null;
    this.master = null;
    this.analyser = null;
    this.buffers = {};      // url -> AudioBuffer
    this.pending = {};      // url -> Promise
    this.lastVoiceAt = 0;
    this.voices = 0;
    this.MAX_VOICES = 18;   // matches the app's own polyphony
    this.lastIndex = -1;
  }

  SwitchEngine.prototype.boot = function () {
    if (this.ctx) {
      if (this.ctx.state === 'suspended') { this.ctx.resume(); }
      return this.ctx;
    }
    var Ctx = window.AudioContext || window.webkitAudioContext;
    if (!Ctx) { return null; }

    this.ctx = new Ctx();
    this.master = this.ctx.createGain();
    this.master.gain.value = 0.85;
    this.analyser = this.ctx.createAnalyser();
    this.analyser.fftSize = 2048;
    this.analyser.smoothingTimeConstant = 0.72;

    this.master.connect(this.analyser);
    this.analyser.connect(this.ctx.destination);

    this.warm(this.profile);
    return this.ctx;
  };

  // Fetch + decode every sample in a profile, once.
  SwitchEngine.prototype.warm = function (name) {
    var set = PROFILES[name];
    if (!set) { return; }
    var urls = set.keys.slice();
    if (set.space) { urls.push(set.space); }
    if (set.enter) { urls.push(set.enter); }
    urls.forEach(this.load, this);
  };

  SwitchEngine.prototype.load = function (url) {
    var self = this;
    if (this.buffers[url] || this.pending[url]) { return this.pending[url]; }
    if (!this.ctx) { return null; }

    this.pending[url] = fetch(url)
      .then(function (r) {
        if (!r.ok) { throw new Error(r.status + ' ' + url); }
        return r.arrayBuffer();
      })
      .then(function (buf) {
        return self.ctx.decodeAudioData(buf);
      })
      .then(function (decoded) {
        self.buffers[url] = decoded;
        return decoded;
      })
      .catch(function () {
        // Sample missing or undecodable — the synth path covers it.
        return null;
      });

    return this.pending[url];
  };

  SwitchEngine.prototype.setProfile = function (name) {
    if (!PROFILES[name]) { return; }
    this.profile = name;
    this.lastIndex = -1;
    if (this.ctx) { this.warm(name); }
  };

  SwitchEngine.prototype.setEnabled = function (on) {
    this.enabled = !!on;
    localStorage.setItem('fk-sound', on ? 'on' : 'off');
  };

  /* kind: 'key' | 'space' | 'enter' | 'ui' */
  SwitchEngine.prototype.play = function (kind) {
    if (!this.enabled) { return; }
    var ctx = this.boot();
    if (!ctx) { return; }
    if (this.voices >= this.MAX_VOICES) { return; }

    var set = PROFILES[this.profile];
    var url;

    if (kind === 'space' && set.space)      { url = set.space; }
    else if (kind === 'enter' && set.enter) { url = set.enter; }
    else {
      // Never repeat the same take twice running — that is what makes a real
      // board sound irregular rather than looped.
      var n = set.keys.length;
      var i = Math.floor(Math.random() * n);
      if (n > 1 && i === this.lastIndex) { i = (i + 1) % n; }
      this.lastIndex = i;
      url = set.keys[i];
    }

    var buf = this.buffers[url];
    if (!buf) {
      this.load(url);
      this.synth(kind);
      return;
    }

    var src = ctx.createBufferSource();
    src.buffer = buf;
    // Slight per-press detune keeps repeated keys from phasing into a loop.
    src.playbackRate.value = 1 + (Math.random() - 0.5) * 0.06;

    var g = ctx.createGain();
    g.gain.value = kind === 'ui' ? 0.34 : (0.72 + Math.random() * 0.18);

    src.connect(g);
    g.connect(this.master);

    this.voices++;
    var self = this;
    src.onended = function () { self.voices--; };
    src.start(0);

    this.lastVoiceAt = performance.now();
  };

  // Fallback while samples are still decoding, or if they failed to load.
  SwitchEngine.prototype.synth = function (kind) {
    var ctx = this.ctx;
    if (!ctx) { return; }
    var now = ctx.currentTime;
    var p = this.profile;

    var osc = ctx.createOscillator();
    var g = ctx.createGain();
    var lp = ctx.createBiquadFilter();
    lp.type = 'lowpass';

    var dur = 0.06;
    if (p === 'clicky') {
      osc.type = 'square';
      osc.frequency.setValueAtTime(2500, now);
      osc.frequency.exponentialRampToValueAtTime(1500, now + 0.014);
      lp.frequency.value = 6000;
      dur = 0.022;
      g.gain.setValueAtTime(0.28, now);
    } else if (p === 'futuristic') {
      osc.type = 'sine';
      osc.frequency.setValueAtTime(880, now);
      osc.frequency.exponentialRampToValueAtTime(1760, now + 0.05);
      lp.frequency.value = 8000;
      dur = 0.07;
      g.gain.setValueAtTime(0.22, now);
    } else if (p === 'tactile') {
      osc.type = 'sine';
      osc.frequency.setValueAtTime(215, now);
      osc.frequency.exponentialRampToValueAtTime(85, now + 0.04);
      lp.frequency.value = 600;
      dur = 0.05;
      g.gain.setValueAtTime(0.34, now);
    } else {
      osc.type = 'triangle';
      osc.frequency.setValueAtTime(kind === 'space' ? 120 : 158, now);
      osc.frequency.exponentialRampToValueAtTime(52, now + 0.05);
      lp.frequency.value = 380;
      dur = 0.075;
      g.gain.setValueAtTime(0.4, now);
    }

    g.gain.exponentialRampToValueAtTime(0.0008, now + dur);
    osc.connect(lp); lp.connect(g); g.connect(this.master);
    osc.start(now);
    osc.stop(now + dur + 0.01);

    this.lastVoiceAt = performance.now();
  };

  var engine = new SwitchEngine();

  /* =====================================================================
     Waveform — draws real analyser output, idles as a flat line
     ===================================================================== */
  (function waveform() {
    var cv = document.getElementById('wave');
    if (!cv) { return; }
    var ctx2d = cv.getContext('2d');
    var data = null;
    var w = 0, h = 0, running = false;

    function size() {
      var r = cv.getBoundingClientRect();
      var dpr = Math.min(window.devicePixelRatio || 1, 2);
      w = r.width; h = r.height;
      cv.width = Math.max(1, Math.round(w * dpr));
      cv.height = Math.max(1, Math.round(h * dpr));
      ctx2d.setTransform(dpr, 0, 0, dpr, 0, 0);
      if (!running) { flat(); }
    }

    function stroke() {
      var s = getComputedStyle(root).getPropertyValue('--amber').trim();
      return s || '#FF8F1F';
    }

    function flat() {
      if (!w || !h) { return; }
      ctx2d.clearRect(0, 0, w, h);
      ctx2d.strokeStyle = stroke();
      ctx2d.globalAlpha = 0.28;
      ctx2d.lineWidth = 1;
      ctx2d.beginPath();
      ctx2d.moveTo(0, h / 2);
      ctx2d.lineTo(w, h / 2);
      ctx2d.stroke();
      ctx2d.globalAlpha = 1;
    }

    function frame() {
      if (!engine.analyser) { running = false; flat(); return; }

      if (!data || data.length !== engine.analyser.frequencyBinCount) {
        data = new Uint8Array(engine.analyser.fftSize);
      }
      engine.analyser.getByteTimeDomainData(data);

      ctx2d.clearRect(0, 0, w, h);
      ctx2d.strokeStyle = stroke();
      ctx2d.lineWidth = 1.5;
      ctx2d.lineJoin = 'round';
      ctx2d.beginPath();

      var step = w / data.length;
      var peak = 0;
      for (var i = 0; i < data.length; i++) {
        var v = (data[i] - 128) / 128;
        if (Math.abs(v) > peak) { peak = Math.abs(v); }
        var y = h / 2 + v * (h * 0.42);
        if (i === 0) { ctx2d.moveTo(0, y); } else { ctx2d.lineTo(i * step, y); }
      }
      ctx2d.stroke();

      // Stop the loop once the signal has actually died away.
      if (peak < 0.004 && performance.now() - engine.lastVoiceAt > 700) {
        running = false;
        flat();
        return;
      }
      requestAnimationFrame(frame);
    }

    window.fkWaveKick = function () {
      if (running) { return; }
      running = true;
      requestAnimationFrame(frame);
    };

    size();
    window.addEventListener('resize', size, { passive: true });
  }());

  function press(kind) {
    engine.play(kind);
    if (window.fkWaveKick) { window.fkWaveKick(); }
  }

  /* =====================================================================
     Sound toggle
     ===================================================================== */
  (function toggle() {
    var btn = document.getElementById('sound-toggle');
    var label = document.getElementById('sound-toggle-label');
    if (!btn) { return; }

    function paint() {
      btn.setAttribute('aria-pressed', String(engine.enabled));
      if (label) { label.textContent = engine.enabled ? 'Sound on' : 'Sound off'; }
    }
    paint();

    btn.addEventListener('click', function () {
      engine.setEnabled(!engine.enabled);
      paint();
      if (engine.enabled) { press('ui'); }
    });
  }());

  /* =====================================================================
     Hero typing test
     Global keydown fires ONLY while this field has focus, so arrow keys,
     Tab and browser shortcuts are never hijacked while reading the page.
     ===================================================================== */
  (function typingTest() {
    var field = document.getElementById('test-field');
    var count = document.getElementById('test-count');
    if (!field) { return; }

    var n = 0;

    field.addEventListener('keydown', function (e) {
      if (e.metaKey || e.ctrlKey || e.altKey) { return; }

      var k = e.key;
      var kind;
      if (k === ' ' || k === 'Spacebar')  { kind = 'space'; }
      else if (k === 'Enter')             { kind = 'enter'; }
      else if (k === 'Backspace' || k === 'Delete' || k.length === 1) { kind = 'key'; }
      else { return; } // arrows, Tab, Escape, modifiers: silent

      press(kind);
      n++;
      if (count) { count.textContent = n + (n === 1 ? ' key' : ' keys'); }
    });

    // Clicking the surrounding well focuses the field.
    var well = field.closest('.test__field');
    if (well) {
      well.addEventListener('pointerdown', function (e) {
        if (e.target !== field) { e.preventDefault(); field.focus(); }
      });
    }
  }());

  /* =====================================================================
     Switch selection — hero radios and the bench share one state
     ===================================================================== */
  (function switches() {
    var radios = Array.prototype.slice.call(document.querySelectorAll('.sw'));
    var benchBtns = Array.prototype.slice.call(document.querySelectorAll('.bench__btn'));

    function select(name, audible) {
      engine.setProfile(name);

      radios.forEach(function (r) {
        var on = r.dataset.profile === name;
        r.classList.toggle('is-on', on);
        r.setAttribute('aria-checked', String(on));
        r.tabIndex = on ? 0 : -1;
      });

      benchBtns.forEach(function (b) {
        b.parentElement.classList.toggle('is-on', b.dataset.profile === name);
      });

      if (audible) { press('key'); }
    }

    radios.forEach(function (r, i) {
      r.addEventListener('click', function () { select(r.dataset.profile, true); });
      // Arrow-key navigation within the radio group
      r.addEventListener('keydown', function (e) {
        var d = e.key === 'ArrowRight' || e.key === 'ArrowDown' ? 1
              : e.key === 'ArrowLeft'  || e.key === 'ArrowUp'   ? -1 : 0;
        if (!d) { return; }
        e.preventDefault();
        var next = radios[(i + d + radios.length) % radios.length];
        next.focus();
        select(next.dataset.profile, true);
      });
    });

    benchBtns.forEach(function (b) {
      b.addEventListener('click', function () { select(b.dataset.profile, true); });
    });

    select(engine.profile, false);
  }());

  /* =====================================================================
     Playable pad
     ===================================================================== */
  (function pad() {
    var keys = Array.prototype.slice.call(document.querySelectorAll('.kc'));
    keys.forEach(function (k) {
      function hit() {
        k.classList.add('is-down');
        press(k.dataset.key === 'SPACE' ? 'space' : 'key');
        setTimeout(function () { k.classList.remove('is-down'); }, 110);
      }
      k.addEventListener('pointerdown', hit);
      // Space/Enter already fire click on a <button>; avoid doubling with pointerdown.
      k.addEventListener('keydown', function (e) {
        if (e.key === ' ' || e.key === 'Enter') { e.preventDefault(); hit(); }
      });
    });
  }());

  /* =====================================================================
     02 Layout stage
     ===================================================================== */
  (function layouts() {
    var SHOTS = 'assets/screenshots/v3-';
    var LAYOUTS = {
      tablet: {
        img: SHOTS + 'tablet-dark.webp',
        alt: 'Tablet layout: five full rows with Tab, Caps, Enter and both Shift keys reaching the screen edges.',
        rows: '5', pad: 'None', use: 'Typing on a touchscreen',
        desc: 'The full keyboard you know from Windows tablets, edge to edge. Numbers, symbols and arrows stay on screen, and Fn turns the number row into F1–F12.'
      },
      touch: {
        img: SHOTS + 'touch.webp',
        alt: 'Touch layout: four rows of very large keys with word suggestions above them.',
        rows: '4', pad: 'None', use: 'Thumbs and small screens',
        desc: 'Fewer, larger keys with word suggestions on top. Slide along the space bar to move the cursor, hold a letter for its accents, or split the keyboard for two thumbs.'
      },
      desktop: {
        img: SHOTS + 'desktop-dark.webp',
        alt: 'Desktop layout: six rows including the F1–F12 function row, a full numeric keypad and arrow keys.',
        rows: '6', pad: 'Full', use: 'Large displays',
        desc: 'Everything at once: function row, number row, letters, numeric keypad, arrows and the system modifiers.'
      },
      compact: {
        img: SHOTS + 'compact.webp',
        alt: 'Compact layout: the numeric keypad removed and the remaining keys widened across the panel.',
        rows: '6', pad: 'None', use: 'Laptops',
        desc: 'The keypad comes off and the remaining keys take the width back, so each one gets a larger target.'
      },
      numpad: {
        img: SHOTS + 'numpad.webp',
        alt: 'Numpad layout: a calculation pad with arithmetic keys, a double-zero key and a decimal point.',
        rows: '6', pad: 'Only', use: 'Spreadsheets and figures',
        desc: 'Just the calculation pad, with a double-zero key for long sessions of entering figures.'
      }
    };

    var segs = Array.prototype.slice.call(document.querySelectorAll('.seg'));
    var view = document.getElementById('panel-layout');
    var img  = document.getElementById('layout-img');
    var rows = document.getElementById('m-rows');
    var mpad = document.getElementById('m-pad');
    var mfor = document.getElementById('m-for');
    var desc = document.getElementById('layout-desc');
    if (!segs.length || !img) { return; }

    function show(name, btn) {
      var L = LAYOUTS[name];
      if (!L) { return; }

      segs.forEach(function (s) {
        var on = s === btn;
        s.classList.toggle('is-on', on);
        s.setAttribute('aria-selected', String(on));
        s.tabIndex = on ? 0 : -1;
      });
      if (view) { view.setAttribute('aria-labelledby', btn.id); }

      var swap = function () {
        img.src = L.img;
        img.alt = L.alt;
        if (rows) { rows.textContent = L.rows; }
        if (mpad) { mpad.textContent = L.pad; }
        if (mfor) { mfor.textContent = L.use; }
        if (desc) { desc.textContent = L.desc; }
        if (view) { view.classList.remove('is-swapping'); }
      };

      if (view && !reduceMotion.matches) {
        view.classList.add('is-swapping');
        setTimeout(swap, 130);
      } else {
        swap();
      }
      press('ui');
    }

    segs.forEach(function (s, i) {
      s.addEventListener('click', function () { show(s.dataset.layout, s); });
      s.addEventListener('keydown', function (e) {
        var d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
        if (!d) { return; }
        e.preventDefault();
        var next = segs[(i + d + segs.length) % segs.length];
        next.focus();
        show(next.dataset.layout, next);
      });
    });
  }());

  /* =====================================================================
     Rail scrollspy + stuck masthead
     ===================================================================== */
  (function spy() {
    var links = Array.prototype.slice.call(document.querySelectorAll('.rail a'));
    var mast = document.getElementById('masthead');

    if (links.length && 'IntersectionObserver' in window) {
      var byId = {};
      links.forEach(function (a) { byId[a.dataset.rail] = a; });

      var io = new IntersectionObserver(function (entries) {
        entries.forEach(function (en) {
          if (!en.isIntersecting) { return; }
          links.forEach(function (a) { a.classList.remove('is-here'); });
          var hit = byId[en.target.id];
          if (hit) { hit.classList.add('is-here'); }
        });
      }, { rootMargin: '-45% 0px -50% 0px' });

      Object.keys(byId).forEach(function (id) {
        var sec = document.getElementById(id);
        if (sec) { io.observe(sec); }
      });
    }

    if (mast) {
      var onScroll = function () {
        mast.classList.toggle('is-stuck', window.scrollY > 8);
      };
      window.addEventListener('scroll', onScroll, { passive: true });
      onScroll();
    }
  }());

  /* =====================================================================
     Hero load reveal — the page's only non-user-triggered motion
     ===================================================================== */
  (function reveal() {
    var hero = document.querySelector('.hero');
    if (!hero) { return; }

    var items = hero.querySelectorAll('[data-r]');
    Array.prototype.forEach.call(items, function (el) {
      el.style.setProperty('--i', el.dataset.r);
    });

    if (reduceMotion.matches) { hero.classList.add('is-in'); return; }
    requestAnimationFrame(function () {
      requestAnimationFrame(function () { hero.classList.add('is-in'); });
    });
  }());

  /* =====================================================================
     Prime the audio graph on the first real gesture (autoplay policy)
     ===================================================================== */
  ['pointerdown', 'keydown'].forEach(function (evt) {
    window.addEventListener(evt, function boot() {
      engine.boot();
    }, { once: true, passive: true });
  });

}());
