'use strict';

(function () {
  var CTL = '/data/adb/modules/thermanull/bin/thermanull_ctl.sh';
  var CFG_CACHE_KEY = 'tn_cfg_v1';

  var PRESET_DEFAULTS = {
    cooler:   { tj_max: 88,  tpcb_target: 57, core_isolate: 'safe',    stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'balanced' },
    balanced: { tj_max: 95,  tpcb_target: 60, core_isolate: 'safe',    stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'balanced' },
    max:      { tj_max: 100, tpcb_target: 64, core_isolate: 'relaxed', stop_frs: 1, atmc_mode: 'turbo', charger_guard: 'always', perf_tune: 'snappy'   },
    stock:    { tj_max: 85,  tpcb_target: 53, core_isolate: 'stock',   stop_frs: 0, atmc_mode: 'stock', charger_guard: 'stock',  perf_tune: 'stock'    }
  };

  var DEFAULT_CFG = Object.assign({ preset: 'balanced', log_mode: 'compact' }, PRESET_DEFAULTS.balanced);

  var state = {
    version: '',
    cfg: Object.assign({}, DEFAULT_CFG),
    cfgEpoch: 0,
    dirtyPreset: null,
    pendingSet: null,
    busy: false,
    statusBusy: false,
    statusAgain: false,
    toastTimer: null
  };

  if (window.__TN_CFG__ && window.__TN_CFG__.config) {
    state.version = window.__TN_CFG__.version || state.version;
    state.cfg = Object.assign({}, DEFAULT_CFG, window.__TN_CFG__.config);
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
        }, 30000);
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
      ? 'Runs hot. Heat above 97 °C / 61 °C speeds up battery wear; avoid it while charging.'
      : 'Factory 63 °C shell shutdown and SoC protection stay in place.';
  }

  function paintConfig() {
    var cfg = state.cfg;

    $('hero-version').textContent = state.version;
    $('hero-preset').textContent = presetLabel(cfg.preset);
    $('hero-targets').textContent = cfg.tj_max + ' °C CPU · ' + cfg.tpcb_target + ' °C Board';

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

  function degrees(v) {
    return v ? v + '°' : '—';
  }

  // Pass null when the phone could not be read, so old readings never look current
  function paintStatus(st) {
    var t = (st && st.temps) || {};
    $('hero-cpu').textContent = degrees(t.cpu);
    $('hero-gpu').textContent = degrees(t.gpu);
    $('hero-bat').textContent = degrees(t.battery);
    if (!st) {
      $('hero-overlay-state').textContent = 'No connection to module';
      return;
    }
    var active = Number(st.overlays_active);
    var total = Number(st.overlays_total);
    var overlay = total === 0 ? 'Factory policies'
      : active === total ? 'Active'
      : active + '/' + total + ' active';
    $('hero-overlay-state').textContent =
      overlay + ' · ' + (st.safeguards && st.safeguards.ok ? 'Guards on' : 'Check guards');
  }

  function syncThemeIcons(theme) {
    $('theme-icon-dark').toggleAttribute('hidden', theme !== 'dark');
    $('theme-icon-light').toggleAttribute('hidden', theme === 'dark');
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

  function hasPending() {
    return state.busy || state.dirtyPreset || state.pendingSet;
  }

  // Runs one change at a time. A queued preset always goes before settings changed after it.
  function flushChanges() {
    if (state.busy || !(state.dirtyPreset || state.pendingSet)) return;

    var args;
    var done;
    if (state.dirtyPreset) {
      var preset = state.dirtyPreset;
      state.dirtyPreset = null;
      args = 'preset ' + preset;
      done = function () { return 'Mode: ' + presetLabel(preset); };
    } else {
      var patch = state.pendingSet;
      var keys = Object.keys(patch);
      state.pendingSet = null;
      args = 'set ' + keys.map(function (k) { return k + '=' + patch[k]; }).join(' ');
      done = function () {
        return keys.length === 1 && keys[0] === 'LOG_MODE'
          ? 'Logs: ' + (patch.LOG_MODE === 'diagnostic' ? 'Verbose' : 'Compact')
          : 'Saved: ' + state.cfg.tj_max + ' °C / ' + state.cfg.tpcb_target + ' °C';
      };
    }

    state.busy = true;
    execCtl(args)
      .then(function () { showToast(done()); })
      .catch(function (err) { showToast(err.message, 4500); })
      .finally(function () {
        state.busy = false;
        if (!$('logs-sheet').hidden) loadLogs();
        if (hasPending()) flushChanges();
        else fetchStatus(false); // also corrects the controls if the change failed
      });
  }

  function queuePreset(preset) {
    var def = PRESET_DEFAULTS[preset];
    if (!def) return;
    state.cfgEpoch++;
    state.cfg = Object.assign({}, state.cfg, def, { preset: preset });
    paintConfig();
    // A preset replaces queued thermal settings but not a queued logging change
    var log = state.pendingSet && state.pendingSet.LOG_MODE;
    state.pendingSet = log ? { LOG_MODE: log } : null;
    state.dirtyPreset = preset;
    flushChanges();
  }

  function queueSet(key, val, cfgKey) {
    state.cfgEpoch++;
    state.cfg[cfgKey] = val;
    if (cfgKey !== 'log_mode') state.cfg.preset = 'custom';
    paintConfig();
    if (!state.pendingSet) state.pendingSet = {};
    state.pendingSet[key] = val;
    flushChanges();
  }

  function acceptConfig(data, reqEpoch) {
    if (data.version) state.version = data.version;
    if (!data.config || state.cfgEpoch !== reqEpoch || hasPending()) return;
    state.cfg = Object.assign({}, DEFAULT_CFG, data.config);
    saveLocalCfg();
    paintConfig();
  }

  function fetchConfig() {
    var reqEpoch = state.cfgEpoch;
    return execCtl('get_config')
      .then(function (out) { acceptConfig(JSON.parse(out), reqEpoch); })
      .catch(function () {}); // fetchStatus reports connection problems
  }

  function fetchStatus(spin) {
    var btn = $('refresh-btn');
    var reqEpoch = state.cfgEpoch;
    if (state.statusBusy) {
      state.statusAgain = true;
      return;
    }
    state.statusBusy = true;
    if (spin) btn.classList.add('is-spinning');
    execCtl('status')
      .then(function (out) {
        var data = JSON.parse(out);
        acceptConfig(data, reqEpoch);
        paintStatus(data);
      })
      .catch(function (err) {
        paintStatus(null);
        if (spin) showToast(err.message, 3200);
      })
      .finally(function () {
        state.statusBusy = false;
        btn.classList.remove('is-spinning');
        if (state.statusAgain) {
          state.statusAgain = false;
          fetchStatus(false);
        }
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
      state.cfgEpoch++; // keeps a poll from moving the slider mid-drag
      state.cfg.tj_max = Number(this.value);
      state.cfg.preset = 'custom';
      $('val-tj').textContent = state.cfg.tj_max + ' °C';
      $('hero-preset').textContent = 'Custom';
      $('hero-targets').textContent = state.cfg.tj_max + ' °C CPU · ' + state.cfg.tpcb_target + ' °C Board';
      renderHeatNotice(state.cfg);
    });
    $('range-tj').addEventListener('change', function () {
      queueSet('TJ_MAX', Number(this.value), 'tj_max');
    });

    $('range-tpcb').addEventListener('input', function () {
      state.cfgEpoch++;
      state.cfg.tpcb_target = Number(this.value);
      state.cfg.preset = 'custom';
      $('val-tpcb').textContent = state.cfg.tpcb_target + ' °C';
      $('hero-preset').textContent = 'Custom';
      $('hero-targets').textContent = state.cfg.tj_max + ' °C CPU · ' + state.cfg.tpcb_target + ' °C Board';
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
    wireEvents();

    fetchConfig();
    fetchStatus(false);

    setInterval(function () {
      if (!document.hidden && !hasPending() && !state.statusBusy) fetchStatus(false);
    }, 6000);
  });
})();
