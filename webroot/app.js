'use strict';

(function () {
  var MODDIR = '/data/adb/modules/thermanull';
  var CTL = MODDIR + '/bin/thermanull_ctl.sh';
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
    activePage: 'controls-page',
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
        window[cb] = function (errno, stdout, stderr) {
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
    var hot = Number(cfg.tj_max) >= 98 || Number(cfg.tpcb_target) >= 62 || cfg.core_isolate === 'relaxed';
    box.classList.toggle('notice-banner--warn', hot);
    txt.textContent = hot
      ? 'High thermal target active: sustained chassis heat and faster battery wear occur above 97 °C SoC / 62 °C PCB.'
      : '119 °C hardware shutdown, charging guard, and camera shutoff stay enabled.';
  }

  function paintConfig() {
    var cfg = state.cfg;

    $('hero-version').textContent = state.version;
    $('hero-preset').textContent = presetLabel(cfg.preset);
    $('hero-targets').textContent = cfg.tj_max + ' °C SoC · ' + cfg.tpcb_target + ' °C Skin';
    $('hero-flags').textContent =
      (Number(cfg.stop_frs) === 1 ? 'Daemons off' : 'Daemons on') +
      ' · ' +
      (cfg.atmc_mode === 'turbo' ? 'ATMC unlocked' : 'ATMC stock');

    var radios = document.querySelectorAll('.settings-row--radio');
    for (var i = 0; i < radios.length; i++) {
      var match = radios[i].getAttribute('data-preset') === cfg.preset;
      radios[i].classList.toggle('is-selected', match);
      radios[i].setAttribute('aria-checked', match ? 'true' : 'false');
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
    var l = st.limits || {};
    var s = st.services || {};
    var g = st.safeguards || {};

    $('hero-cpu').textContent = (t.cpu || '0.0') + '°';
    $('hero-gpu').textContent = (t.gpu || '0.0') + '°';
    $('hero-bat').textContent = (t.battery || '0.0') + '°';

    var active = Number(st.overlays_active || 0);
    var total = Number(st.overlays_total || 17);
    $('hero-overlay-state').textContent =
      active + '/' + total + ' overlays · ' + (g.hw_protection ? 'Guards OK' : 'Check guards');

    $('st-cpu-gpu').textContent = (t.cpu || '0') + ' °C / ' + (t.gpu || '0') + ' °C';
    $('st-pcb-skin').textContent = (t.pcb || '0') + ' °C / ' + (t.skin || '0') + ' °C';
    $('st-periph').textContent = (t.battery || '0') + '° / ' + (t.pa || '0') + '° / ' + (t.usb || '0') + '°';
    $('st-online').textContent = 'Online cores: ' + (l.online || '0-7');
    $('st-clocks').textContent =
      Math.round(Number(l.p0_max || 0) / 1000) + ' / ' + Math.round(Number(l.p4_max || 0) / 1000) + ' MHz max';

    $('st-overlays').textContent = active + ' / ' + total + ' active';
    $('st-svcs').textContent =
      'tc=' + (s.thermal_core || '?') + ' · frs=' + (s.frs || 'stopped');
    $('st-svc-sub').textContent = 'HAL ' + (s.thermal_hal || 'active') + ' · ttj ' + (l.ttj || '—');
    $('st-guards').textContent =
      'soc=' + (g.soc_max_mode || 'enabled') + ' · bat=' + (g.battery_mode || 'enabled');
    $('st-device-sub').textContent =
      (st.model || st.device || 'Device') + ' · Android ' + (st.android || '');
    $('st-mgr').textContent = st.manager || 'Root';
  }

  function updateNavIndicator() {
    var ind = $('nav-indicator');
    var active = document.querySelector('.nav-tab--active');
    if (!ind || !active) return;
    ind.style.left = active.offsetLeft + 'px';
    ind.style.width = active.offsetWidth + 'px';
  }

  function switchPage(pageId) {
    state.activePage = pageId;
    var pages = document.querySelectorAll('.page');
    for (var i = 0; i < pages.length; i++) {
      pages[i].hidden = pages[i].id !== pageId;
    }
    var tabs = document.querySelectorAll('.nav-tab');
    for (var j = 0; j < tabs.length; j++) {
      var isAct = tabs[j].getAttribute('data-page') === pageId;
      tabs[j].classList.toggle('nav-tab--active', isAct);
      if (isAct) tabs[j].setAttribute('aria-current', 'page');
      else tabs[j].removeAttribute('aria-current');
    }
    requestAnimationFrame(updateNavIndicator);
    if (pageId === 'status-page') fetchStatus(false);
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

  // Coalesce queued changes so rapid toggles finish cleanly without dropping state
  function flushChanges() {
    if (state.busy) return;

    if (state.dirtyPreset) {
      var preset = state.dirtyPreset;
      state.dirtyPreset = null;
      state.busy = true;
      execCtl('preset ' + preset)
        .then(function () {
          showToast('Profile: ' + presetLabel(preset));
          fetchStatus(false);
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
      var args = [];
      for (var k in patch) {
        if (Object.prototype.hasOwnProperty.call(patch, k)) args.push(k + '=' + patch[k]);
      }
      if (!args.length) return;
      state.busy = true;
      execCtl('set ' + args.join(' '))
        .then(function () {
          showToast('Saved: ' + state.cfg.tj_max + ' °C / ' + state.cfg.tpcb_target + ' °C');
          fetchStatus(false);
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

    window.addEventListener('resize', updateNavIndicator);

    $('theme-toggle').addEventListener('click', toggleTheme);
    $('refresh-btn').addEventListener('click', function () { fetchStatus(true); });

    var tabs = document.querySelectorAll('.nav-tab');
    for (var i = 0; i < tabs.length; i++) {
      tabs[i].addEventListener('click', function () {
        switchPage(this.getAttribute('data-page'));
      });
    }

    var radios = document.querySelectorAll('.settings-row--radio');
    for (var j = 0; j < radios.length; j++) {
      radios[j].addEventListener('click', function () {
        queuePreset(this.getAttribute('data-preset'));
      });
    }

    $('range-tj').addEventListener('input', function () {
      state.cfg.tj_max = Number(this.value);
      state.cfg.preset = 'custom';
      $('val-tj').textContent = state.cfg.tj_max + ' °C';
      $('hero-preset').textContent = 'Custom';
      $('hero-targets').textContent = state.cfg.tj_max + ' °C SoC · ' + state.cfg.tpcb_target + ' °C Skin';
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
      $('hero-targets').textContent = state.cfg.tj_max + ' °C SoC · ' + state.cfg.tpcb_target + ' °C Skin';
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
    requestAnimationFrame(updateNavIndicator);
    wireEvents();

    // Fast config check first, then live sensor telemetry asynchronously
    fetchConfigFast();
    setTimeout(function () { fetchStatus(false); }, 30);

    state.pollTimer = setInterval(function () {
      if (!document.hidden && !state.busy) fetchStatus(false);
    }, 6000);
  });
})();
