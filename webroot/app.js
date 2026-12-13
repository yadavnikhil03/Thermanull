'use strict';

(function () {
  var CTL = '/data/adb/modules/thermanull/bin/thermanull_ctl.sh';
  var CFG_CACHE_KEY = 'tn_cfg_v1';
  var STATUS_CACHE_KEY = 'tn_status_v1';

  var PRESET_DEFAULTS = {
    cooler:   { tj_max: 88,  tpcb_target: 57, core_isolate: 'safe',    stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'balanced' },
    balanced: { tj_max: 95,  tpcb_target: 60, core_isolate: 'safe',    stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'balanced' },
    max:      { tj_max: 100, tpcb_target: 64, core_isolate: 'relaxed', stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'snappy'   },
    stock:    { tj_max: 85,  tpcb_target: 53, core_isolate: 'stock',   stop_frs: 0, atmc_mode: 'stock', charger_guard: 'stock',  perf_tune: 'stock'    }
  };

  var DEFAULT_CFG = Object.assign({ preset: 'balanced', log_mode: 'compact' }, PRESET_DEFAULTS.balanced);

  var state = {
    version: 'v1.0.0',
    cfg: Object.assign({}, DEFAULT_CFG),
    status: null,
    cfgEpoch: 0,
    dirtyPreset: null,
    pendingSet: null,
    busy: false,
    toastTimer: null,
    pollTimer: null
  };

  if (window.__TN_CFG__ && window.__TN_CFG__.config) {
    state.version = window.__TN_CFG__.version || state.version;
    state.cfg = Object.assign({}, DEFAULT_CFG, window.__TN_CFG__.config);
  }
  if (window.__TN_STATUS__) {
    state.status = window.__TN_STATUS__;
    if (state.status.version) state.version = state.status.version;
  }

  function $(id) {
    return document.getElementById(id);
  }

  function presetLabel(name) {
    if (!name) return 'Balanced';
    return name.charAt(0).toUpperCase() + name.slice(1);
  }

  function execCmd(cmd) {
    return new Promise(function (resolve, reject) {
      if (window.ksu && typeof window.ksu.exec === 'function') {
        var cb = '_tn_cb_' + Date.now() + '_' + Math.floor(Math.random() * 100000);
        var done = false;
        var timer = setTimeout(function () {
          if (done) return;
          done = true;
          try { delete window[cb]; } catch (e) { window[cb] = undefined; }
          reject(new Error('Command timed out'));
        }, 12000);
        window[cb] = function (errno, stdout, stderr) {
          if (done) return;
          done = true;
          clearTimeout(timer);
          try { delete window[cb]; } catch (e) { window[cb] = undefined; }
          if (Number(errno) === 0) resolve(String(stdout || '').trim());
          else reject(new Error(String(stderr || stdout || 'Shell error ' + errno).trim()));
        };
        window.ksu.exec(cmd, '{}', cb);
        return;
      }
      reject(new Error('Root WebUI bridge unavailable'));
    });
  }

  function execCtl(args) {
    return execCmd('sh "' + CTL + '" ' + args);
  }

  function saveLocalCfg() {
    try {
      localStorage.setItem(CFG_CACHE_KEY, JSON.stringify({ version: state.version, config: state.cfg }));
    } catch (e) {}
  }

  function saveLocalStatus() {
    try {
      if (state.status) localStorage.setItem(STATUS_CACHE_KEY, JSON.stringify(state.status));
    } catch (e) {}
  }

  function showToast(msg, ms) {
    var el = $('snackbar');
    if (!el) return;
    el.textContent = msg;
    el.classList.add('is-open');
    if (state.toastTimer) clearTimeout(state.toastTimer);
    state.toastTimer = setTimeout(function () {
      el.classList.remove('is-open');
    }, ms || 2200);
  }

  function setSegmented(id, val) {
    var el = $(id);
    if (!el) return;
    var btns = el.querySelectorAll('.seg-btn');
    for (var i = 0; i < btns.length; i++) {
      btns[i].classList.toggle('is-active', btns[i].getAttribute('data-val') === val);
    }
  }

  function renderHeatNotice(cfg) {
    var box = $('heat-notice');
    var txt = $('heat-notice-text');
    if (!box || !txt) return;
    var hot = Number(cfg.tj_max) >= 98 || Number(cfg.tpcb_target) >= 62;
    box.classList.toggle('notice--warn', hot);
    txt.textContent = hot
      ? 'Warning: Runs hot and increases battery wear above 97 °C / 61 °C.'
      : '119 °C emergency cutoff and battery limits stay active.';
  }

  function paintConfig() {
    var cfg = state.cfg;

    $('hero-version').textContent = state.version;
    $('hero-preset').textContent = presetLabel(cfg.preset);
    $('hero-targets').textContent = cfg.tj_max + ' °C CPU · ' + cfg.tpcb_target + ' °C Phone';

    var cards = document.querySelectorAll('.mode-card');
    for (var i = 0; i < cards.length; i++) {
      var match = cards[i].getAttribute('data-preset') === cfg.preset;
      cards[i].classList.toggle('is-selected', match);
      cards[i].setAttribute('aria-checked', match ? 'true' : 'false');
    }

    $('range-tj').value = cfg.tj_max;
    $('val-tj').textContent = cfg.tj_max + ' °C';
    $('range-tpcb').value = cfg.tpcb_target;
    $('val-tpcb').textContent = cfg.tpcb_target + ' °C';

    $('opt-frs').setAttribute('aria-checked', Number(cfg.stop_frs) === 1 ? 'true' : 'false');
    $('opt-atmc').setAttribute('aria-checked', cfg.atmc_mode === 'turbo' ? 'true' : 'false');
    $('opt-charger').setAttribute('aria-checked', cfg.charger_guard === 'always' ? 'true' : 'false');
    $('opt-diag').setAttribute('aria-checked', cfg.log_mode === 'diagnostic' ? 'true' : 'false');

    setSegmented('seg-isolate', cfg.core_isolate);
    setSegmented('seg-perf', cfg.perf_tune);
    renderHeatNotice(cfg);
  }

  function paintStatus(st) {
    if (!st) return;
    var t = st.temps || {};
    var g = st.safeguards || {};
    var active = Number(st.overlays_active || 0);
    var total = Number(st.overlays_total || 17);

    $('hero-cpu').textContent = (t.cpu || '0.0') + '°';
    $('hero-gpu').textContent = (t.gpu || '0.0') + '°';
    $('hero-bat').textContent = (t.battery || '0.0') + '°';
    $('hero-overlay-state').textContent =
      (active === total ? 'Active' : active + '/' + total + ' active') +
      ' · ' +
      (g.hw_protection ? 'Guards on' : 'Check guards');
  }

  function syncThemeIcons(theme) {
    $('theme-icon-dark').hidden = theme !== 'dark';
    $('theme-icon-light').hidden = theme === 'dark';
  }

  function toggleTheme() {
    var next = document.documentElement.getAttribute('data-theme') === 'dark' ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', next);
    document.documentElement.style.colorScheme = next;
    syncThemeIcons(next);
    try { localStorage.setItem('tn_theme', next); } catch (e) {}
  }

  function openSheet(id) {
    var el = $(id);
    if (!el) return;
    el.hidden = false;
    document.body.classList.add('modal-open');
    if (id === 'logs-sheet') loadLogs();
  }

  function closeSheet(id) {
    var el = $(id);
    if (!el) return;
    el.hidden = true;
    if ($('logs-sheet').hidden && $('more-sheet').hidden) {
      document.body.classList.remove('modal-open');
    }
  }

  function loadLogs() {
    var box = $('logs-output');
    if (!box) return;
    var btn = $('btn-logs-refresh');
    if (btn) btn.classList.add('is-spinning');
    execCtl('get_logs')
      .then(function (out) {
        box.textContent = out || 'No logs recorded yet.';
        box.scrollTop = box.scrollHeight;
      })
      .catch(function (err) {
        box.textContent = 'Failed to read logs: ' + err.message;
      })
      .finally(function () {
        if (btn) btn.classList.remove('is-spinning');
      });
  }

  function clearLogs() {
    execCtl('clear_logs')
      .then(function () {
        showToast('Logs cleared');
        loadLogs();
      })
      .catch(function (err) {
        showToast(err.message, 3000);
      });
  }

  function copyLogs() {
    var text = $('logs-output').textContent || '';
    if (!text) return;
    if (navigator.clipboard && typeof navigator.clipboard.writeText === 'function') {
      navigator.clipboard.writeText(text)
        .then(function () { showToast('Logs copied'); })
        .catch(function () { fallbackCopy(text); });
    } else {
      fallbackCopy(text);
    }
  }

  function fallbackCopy(text) {
    var ta = document.createElement('textarea');
    ta.value = text;
    ta.style.position = 'fixed';
    ta.style.opacity = '0';
    document.body.appendChild(ta);
    ta.select();
    try {
      document.execCommand('copy');
      showToast('Logs copied');
    } catch (e) {
      showToast('Copy unsupported');
    }
    document.body.removeChild(ta);
  }

  function flushChanges() {
    if (state.busy) return;

    if (state.dirtyPreset) {
      var preset = state.dirtyPreset;
      state.dirtyPreset = null;
      state.busy = true;
      execCtl('preset ' + preset)
        .then(function () {
          showToast('Mode: ' + presetLabel(preset));
          fetchStatus(false);
          if (!$('logs-sheet').hidden) loadLogs();
        })
        .catch(function (err) {
          showToast(err.message, 3200);
        })
        .finally(function () {
          state.busy = false;
          flushChanges();
        });
      return;
    }

    if (state.pendingSet) {
      var patch = state.pendingSet;
      state.pendingSet = null;
      var keys = Object.keys(patch);
      if (!keys.length) return;
      var onlyLog = keys.length === 1 && keys[0] === 'LOG_MODE';
      var args = keys.map(function (k) { return k + '=' + patch[k]; });
      state.busy = true;
      execCtl('set ' + args.join(' '))
        .then(function () {
          if (onlyLog) {
            showToast('Logs: ' + (state.cfg.log_mode === 'diagnostic' ? 'Verbose' : 'Compact'));
            if (!$('logs-sheet').hidden) loadLogs();
          } else {
            showToast('Saved: ' + state.cfg.tj_max + ' °C / ' + state.cfg.tpcb_target + ' °C');
            fetchStatus(false);
            if (!$('logs-sheet').hidden) loadLogs();
          }
        })
        .catch(function (err) {
          showToast(err.message, 3200);
        })
        .finally(function () {
          state.busy = false;
          flushChanges();
        });
    }
  }

  function queuePreset(preset) {
    var def = PRESET_DEFAULTS[preset];
    if (!def) return;
    state.cfgEpoch++;
    state.cfg = Object.assign({}, state.cfg, def, { preset: preset });
    saveLocalCfg();
    paintConfig();
    state.pendingSet = null;
    state.dirtyPreset = preset;
    flushChanges();
  }

  function queueSet(key, val, cfgKey) {
    state.cfgEpoch++;
    state.cfg[cfgKey] = val;
    if (cfgKey !== 'log_mode') state.cfg.preset = 'custom';
    saveLocalCfg();
    paintConfig();

    state.dirtyPreset = null;
    if (!state.pendingSet) state.pendingSet = {};
    state.pendingSet[key] = val;
    flushChanges();
  }

  function fetchConfigFast() {
    var appliedFast = false;
    var reqEpoch = state.cfgEpoch;

    fetch('./config.json?_=' + Date.now(), { cache: 'no-store' })
      .then(function (r) { return r.ok ? r.json() : null; })
      .then(function (data) {
        if (!data || !data.config || state.cfgEpoch !== reqEpoch || state.busy || state.dirtyPreset || state.pendingSet) return;
        appliedFast = true;
        state.version = data.version || state.version;
        state.cfg = Object.assign({}, DEFAULT_CFG, data.config);
        saveLocalCfg();
        paintConfig();
      })
      .catch(function () {});

    execCtl('get_config')
      .then(function (out) {
        var data = JSON.parse(out);
        if (!data || !data.config || state.cfgEpoch !== reqEpoch || state.busy || state.dirtyPreset || state.pendingSet) return;
        state.version = data.version || state.version;
        var nextCfg = Object.assign({}, DEFAULT_CFG, data.config);
        if (!appliedFast || JSON.stringify(nextCfg) !== JSON.stringify(state.cfg)) {
          state.cfg = nextCfg;
          saveLocalCfg();
          paintConfig();
        }
      })
      .catch(function () {});
  }

  function fetchStatus(spin) {
    var btn = $('refresh-btn');
    var reqEpoch = state.cfgEpoch;
    if (spin && btn) btn.classList.add('is-spinning');
    execCtl('status')
      .then(function (out) {
        var data = JSON.parse(out);
        state.status = data;
        if (data.version) state.version = data.version;
        if (state.cfgEpoch === reqEpoch && !state.busy && !state.dirtyPreset && !state.pendingSet && data.config) {
          state.cfg = Object.assign({}, DEFAULT_CFG, data.config);
          saveLocalCfg();
          paintConfig();
        }
        saveLocalStatus();
        paintStatus(data);
      })
      .catch(function () {})
      .finally(function () {
        if (btn) btn.classList.remove('is-spinning');
      });
  }

  function wireEvents() {
    window.addEventListener('scroll', function () {
      $('top-bar').classList.toggle('app-top-bar--scrolled', window.scrollY > 4);
    }, { passive: true });

    $('theme-toggle').addEventListener('click', toggleTheme);
    $('refresh-btn').addEventListener('click', function () { fetchStatus(true); });

    $('btn-logs-top').addEventListener('click', function () { openSheet('logs-sheet'); });
    $('btn-open-logs').addEventListener('click', function () { openSheet('logs-sheet'); });
    $('btn-open-more').addEventListener('click', function () { openSheet('more-sheet'); });

    var closeBtns = document.querySelectorAll('[data-close-sheet]');
    for (var c = 0; c < closeBtns.length; c++) {
      closeBtns[c].addEventListener('click', function () {
        closeSheet(this.getAttribute('data-close-sheet'));
      });
    }

    var backdrops = document.querySelectorAll('.sheet-backdrop');
    for (var b = 0; b < backdrops.length; b++) {
      backdrops[b].addEventListener('click', function (e) {
        if (e.target === this) closeSheet(this.id);
      });
    }

    $('btn-logs-refresh').addEventListener('click', loadLogs);
    $('btn-logs-clear').addEventListener('click', clearLogs);
    $('btn-logs-copy').addEventListener('click', copyLogs);

    var cards = document.querySelectorAll('.mode-card');
    for (var i = 0; i < cards.length; i++) {
      cards[i].addEventListener('click', function () {
        queuePreset(this.getAttribute('data-preset'));
      });
    }

    $('range-tj').addEventListener('input', function () {
      state.cfg.tj_max = Number(this.value);
      state.cfg.preset = 'custom';
      $('val-tj').textContent = state.cfg.tj_max + ' °C';
      $('hero-preset').textContent = 'Custom';
      $('hero-targets').textContent = state.cfg.tj_max + ' °C CPU · ' + state.cfg.tpcb_target + ' °C Phone';
      renderHeatNotice(state.cfg);
    });
    $('range-tj').addEventListener('change', function () {
      queueSet('TJ_MAX', Number(this.value), 'tj_max');
    });

    $('range-tpcb').addEventListener('input', function () {
      state.cfg.tpcb_target = Number(this.value);
      state.cfg.preset = 'custom';
      $('val-tpcb').textContent = state.cfg.tpcb_target + ' °C';
      $('hero-preset').textContent = 'Custom';
      $('hero-targets').textContent = state.cfg.tj_max + ' °C CPU · ' + state.cfg.tpcb_target + ' °C Phone';
      renderHeatNotice(state.cfg);
    });
    $('range-tpcb').addEventListener('change', function () {
      queueSet('TPCB_TARGET', Number(this.value), 'tpcb_target');
    });

    var switchRows = document.querySelectorAll('[data-switch-row]');
    for (var k = 0; k < switchRows.length; k++) {
      switchRows[k].addEventListener('click', function () {
        var swId = this.getAttribute('data-switch-row');
        if (swId === 'opt-frs') {
          queueSet('STOP_FRS', Number(state.cfg.stop_frs) === 1 ? 0 : 1, 'stop_frs');
        } else if (swId === 'opt-atmc') {
          queueSet('ATMC_MODE', state.cfg.atmc_mode === 'turbo' ? 'stock' : 'turbo', 'atmc_mode');
        } else if (swId === 'opt-charger') {
          queueSet('CHARGER_GUARD', state.cfg.charger_guard === 'always' ? 'stock' : 'always', 'charger_guard');
        } else if (swId === 'opt-diag') {
          queueSet('LOG_MODE', state.cfg.log_mode === 'diagnostic' ? 'compact' : 'diagnostic', 'log_mode');
        }
      });
    }

    $('seg-isolate').addEventListener('click', function (e) {
      var btn = e.target.closest('.seg-btn');
      if (!btn) return;
      queueSet('CORE_ISOLATE', btn.getAttribute('data-val'), 'core_isolate');
    });

    $('seg-perf').addEventListener('click', function (e) {
      var btn = e.target.closest('.seg-btn');
      if (!btn) return;
      queueSet('PERF_TUNE', btn.getAttribute('data-val'), 'perf_tune');
    });

    $('btn-reset').addEventListener('click', function () {
      queuePreset('balanced');
      closeSheet('more-sheet');
    });

    $('btn-github').addEventListener('click', function () {
      var url = 'https://github.com/yadavnikhil03/Thermanull';
      execCmd('am start -a android.intent.action.VIEW -d "' + url + '" >/dev/null 2>&1 || true')
        .catch(function () { window.open(url, '_blank'); });
    });
  }

  document.addEventListener('DOMContentLoaded', function () {
    syncThemeIcons(document.documentElement.getAttribute('data-theme') || 'dark');
    paintConfig();
    if (state.status) paintStatus(state.status);
    wireEvents();

    fetchConfigFast();
    setTimeout(function () { fetchStatus(false); }, 30);

    state.pollTimer = setInterval(function () {
      if (!document.hidden && !state.busy) fetchStatus(false);
    }, 6000);
  });
})();
