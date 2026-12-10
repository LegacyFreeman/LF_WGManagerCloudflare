const SCRIPT_PATH = '/data/adb/modules/lf_wmc/scripts/wg_cf_daemon.sh';
const PROP_PATH = '/data/adb/modules/lf_wmc/module.prop';
const CONF_PATH = '/data/adb/wg_cf/wgcf.conf';
const LOG_PATH = '/data/adb/wg_cf/daemon.log';
const GITHUB_URL = 'https://github.com/LegacyFreeman';
const GH_USERNAME = 'LegacyFreeman';
const GH_BIO_CACHE_KEY = `lf_wmc_gh_bio_${GH_USERNAME}`;
const GH_BIO_TTL_MS = 6 * 60 * 60 * 1000; // 6 часов

const THEME_KEY = 'lf_wmc_theme';
const LANG_KEY = 'lf_wmc_lang';
const LOGCARD_KEY = 'lf_wmc_logcard';
const REFRESH_INTERVAL_MS = 15000;
const TAB_ORDER = ['main', 'config', 'settings'];

let currentAutostart = 1;
let currentNetwatch = 1;
let currentLogCard = localStorage.getItem(LOGCARD_KEY) === '1' ? 1 : 0;
let isEditingConfig = false;
let lastLoadedConfig = '';
let lastActiveState = false;
let lastEndpoint = '—';
let lastLogText = '';
let activeTabName = 'main';
let themeMode = localStorage.getItem(THEME_KEY) || 'system';
let langMode = localStorage.getItem(LANG_KEY) || 'system';
let loadedLangs = {};
let statsTimer = null;
let enterBurstTimers = [];
let statsInFlight = false;
let mockLogText = '[2026-12-09 14:25:01] Starting native kernel WireGuard interface cfwarp0...\n[2026-12-09 14:25:03] Native WireGuard interface cfwarp0 is UP (Endpoint: 162.159.192.1:2408, IP: 172.68.xxx.xxx).\n';

function resolveEffectiveLang(mode) {
  if (mode && mode !== 'system' && ['ru', 'en', 'zh'].includes(mode)) {
    return mode;
  }
  const sysLang = (navigator.language || navigator.userLanguage || 'en').toLowerCase();
  if (sysLang.startsWith('ru')) return 'ru';
  if (sysLang.startsWith('zh')) return 'zh';
  return 'en';
}

async function loadLangFile(code) {
  if (!['ru', 'en', 'zh'].includes(code)) return;
  if (loadedLangs[code]) return;
  try {
    const resp = await fetch(`lang/${code}.json`, { cache: 'no-store' });
    if (resp.ok) {
      loadedLangs[code] = await resp.json();
    }
  } catch (err) {
    console.warn(`Failed to load lang/${code}.json:`, err);
  }
}

function t(key) {
  const activeLang = resolveEffectiveLang(langMode);
  if (loadedLangs[activeLang] && Object.prototype.hasOwnProperty.call(loadedLangs[activeLang], key)) {
    return loadedLangs[activeLang][key];
  }
  if (loadedLangs.en && Object.prototype.hasOwnProperty.call(loadedLangs.en, key)) {
    return loadedLangs.en[key];
  }
  return key;
}

function translateActionName(action) {
  if (action === 'start') return t('actionStart');
  if (action === 'stop') return t('actionStop');
  if (action === 'restart') return t('actionRestart');
  return action;
}

function translateDaemonReply(rawOut, fallbackCode) {
  const code = (rawOut || '').trim();
  const map = {
    STARTED: 'replyStarted',
    STOPPED: 'replyStopped',
    ALREADY_RUNNING: 'replyAlreadyRunning',
    ERR_NO_WG: 'replyErrNoWg',
    ERR_LINK_ADD: 'replyErrLinkAdd',
    ERR_WG_SETCONF: 'replyErrWgSetconf',
    ERR_LINK_UP: 'replyErrLinkUp'
  };
  if (code && map[code]) {
    return t(map[code]);
  }
  if (code) {
    return code;
  }
  if (typeof fallbackCode === 'number' && fallbackCode !== 0) {
    return `${t('replyErrGeneric')} (${fallbackCode})`;
  }
  return t('replyOk');
}

function setTextById(id, value) {
  const el = document.getElementById(id);
  if (el) el.textContent = value;
}

function renderLogOutput() {
  const logEl = document.getElementById('logOutput');
  if (!logEl) return;
  logEl.textContent = lastLogText && lastLogText.trim() ? lastLogText : t('logsEmpty');
}

function applyTranslations() {
  const activeLang = resolveEffectiveLang(langMode);
  document.documentElement.lang = activeLang;
  document.title = t('appTitle');

  document.querySelectorAll('[data-i18n]').forEach((el) => {
    const key = el.getAttribute('data-i18n');
    if (key) el.textContent = t(key);
  });

  document.querySelectorAll('[data-i18n-placeholder]').forEach((el) => {
    const key = el.getAttribute('data-i18n-placeholder');
    if (key) el.placeholder = t(key);
  });

  document.querySelectorAll('[data-i18n-aria-label]').forEach((el) => {
    const key = el.getAttribute('data-i18n-aria-label');
    if (key) el.setAttribute('aria-label', t(key));
  });

  setTextById('statusText', lastActiveState ? t('connected') : t('disconnected'));
  setTextById('endpointSub', `${t('endpointPrefix')}: ${lastEndpoint}`);
  setTextById('statState', lastActiveState ? t('stateActive') : t('stateStopped'));
  renderLogOutput();
  updateAutostartUi();
  updateNetwatchUi();
  updateLogCardUi();
  loadGithubBio();
}

function setThemeMode(mode) {
  themeMode = ['system', 'dark', 'light'].includes(mode) ? mode : 'system';
  localStorage.setItem(THEME_KEY, themeMode);
  document.documentElement.setAttribute('data-theme', themeMode);

  document.querySelectorAll('#themeGroup .seg-btn').forEach((btn) => {
    btn.classList.toggle('active', btn.getAttribute('data-theme') === themeMode);
  });
}

async function setLangMode(mode) {
  langMode = ['system', 'ru', 'en', 'zh'].includes(mode) ? mode : 'system';
  localStorage.setItem(LANG_KEY, langMode);

  document.querySelectorAll('#langGroup .seg-btn').forEach((btn) => {
    btn.classList.toggle('active', btn.getAttribute('data-lang') === langMode);
  });

  const targetLang = resolveEffectiveLang(langMode);
  await loadLangFile(targetLang);
  applyTranslations();
}

function getCurrentTabIndex() {
  const idx = TAB_ORDER.indexOf(activeTabName);
  return idx >= 0 ? idx : 0;
}

function switchTab(tab) {
  if (!TAB_ORDER.includes(tab)) return;
  activeTabName = tab;

  const tabBtnMain = document.getElementById('tabBtnMain');
  const tabBtnConfig = document.getElementById('tabBtnConfig');
  const tabBtnSettings = document.getElementById('tabBtnSettings');
  const panelMain = document.getElementById('panelMain');
  const panelConfig = document.getElementById('panelConfig');
  const panelSettings = document.getElementById('panelSettings');

  if (tabBtnMain) tabBtnMain.classList.toggle('active', tab === 'main');
  if (tabBtnConfig) tabBtnConfig.classList.toggle('active', tab === 'config');
  if (tabBtnSettings) tabBtnSettings.classList.toggle('active', tab === 'settings');

  if (panelMain) panelMain.classList.toggle('active', tab === 'main');
  if (panelConfig) panelConfig.classList.toggle('active', tab === 'config');
  if (panelSettings) panelSettings.classList.toggle('active', tab === 'settings');

  if (tab === 'main' && !document.hidden) {
    loadStats(false);
    if (currentLogCard === 1) {
      loadLogs();
    }
  }
}

function showToast(msg) {
  const el = document.getElementById('toast');
  if (!el) return;
  el.textContent = msg;
  el.classList.add('show');
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => el.classList.remove('show'), 2500);
}

function runShell(cmd) {
  return new Promise((resolve) => {
    if (window.ksu && typeof window.ksu.exec === 'function') {
      try {
        const res = window.ksu.exec(cmd);
        if (typeof res === 'string') {
          resolve({ errno: 0, stdout: res });
        } else if (res && typeof res.then === 'function') {
          res.then((r) => resolve(r)).catch((e) => resolve({ errno: 1, stdout: String(e) }));
        } else {
          resolve(res || { errno: 0, stdout: '' });
        }
      } catch (e) {
        resolve({ errno: 1, stdout: String(e) });
      }
    } else {
      if (cmd.includes('module.prop')) {
        resolve({ errno: 0, stdout: 'version=v1.2.4\nversionCode=124\n' });
        return;
      }
      if (cmd.includes(`: > "${LOG_PATH}"`)) {
        mockLogText = '';
        resolve({ errno: 0, stdout: '' });
        return;
      }
      if (cmd.includes(LOG_PATH)) {
        resolve({ errno: 0, stdout: mockLogText });
        return;
      }
      resolve({
        errno: 0,
        stdout: JSON.stringify({
          running: 1,
          iface: 'cfwarp0',
          endpoint: 'engage.cloudflareclient.com:2408',
          ping_ms: '17.2',
          public_ip: '172.68.xxx.xxx',
          rx_bytes: 18420912,
          tx_bytes: 4921034,
          uptime_sec: 1420,
          autostart: 1,
          netwatch: 1,
          config: '[Interface]\nPrivateKey = ********\nAddress = 172.16.0.2/32\nDNS = 1.1.1.1\nMTU = 1280\n\n[Peer]\nPublicKey = bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo=\nAllowedIPs = 0.0.0.0/0\nEndpoint = engage.cloudflareclient.com:2408\n'
        })
      });
    }
  });
}

function parseStatsJson(rawStdout) {
  if (!rawStdout) return null;
  const lines = String(rawStdout)
    .split(/\r?\n/)
    .map((l) => l.trim())
    .filter(Boolean);

  for (let i = lines.length - 1; i >= 0; i -= 1) {
    if (lines[i].startsWith('{') && lines[i].endsWith('}')) {
      return JSON.parse(lines[i]);
    }
  }
  return JSON.parse(String(rawStdout).trim());
}

async function loadModuleVersion() {
  const el = document.getElementById('moduleVersionText');
  if (!el) return;
  const res = await runShell(`cat "${PROP_PATH}" 2>/dev/null`);
  if (res.errno === 0 && res.stdout) {
    const verMatch = res.stdout.match(/^version=(.+)$/m);
    const codeMatch = res.stdout.match(/^versionCode=(.+)$/m);
    const ver = verMatch ? verMatch[1].trim() : '';
    const code = codeMatch ? codeMatch[1].trim() : '';
    if (ver && code) {
      el.textContent = `${ver} (${code})`;
      return;
    }
    if (ver) {
      el.textContent = ver;
      return;
    }
  }
  el.textContent = t('notAvailable');
}

function openGithubProfile() {
  if (window.ksu && typeof window.ksu.exec === 'function') {
    runShell(`am start -a android.intent.action.VIEW -d "${GITHUB_URL}" >/dev/null 2>&1 || true`);
  } else {
    window.open(GITHUB_URL, '_blank', 'noopener,noreferrer');
  }
  showToast(t('toastGithubOpened'));
}

async function loadGithubBio(forceRefresh = false) {
  const bioEl = document.getElementById('authorBio');
  if (!bioEl || !GH_USERNAME) return;

  const now = Date.now();

  if (!forceRefresh) {
    try {
      const raw = localStorage.getItem(GH_BIO_CACHE_KEY);
      if (raw) {
        const cached = JSON.parse(raw);
        if (cached && typeof cached.bio === 'string' && cached.bio.trim() && now - cached.ts < GH_BIO_TTL_MS) {
          bioEl.textContent = cached.bio.trim();
          return;
        }
      }
    } catch (_) {}
  }

  try {
    const resp = await fetch(`https://api.github.com/users/${encodeURIComponent(GH_USERNAME)}`, {
      headers: {
        'Accept': 'application/vnd.github+json'
      }
    });
    if (!resp.ok) return;

    const data = await resp.json();
    const ghBio = data && typeof data.bio === 'string' ? data.bio.trim() : '';
    if (!ghBio) return;

    bioEl.textContent = ghBio;
    try {
      localStorage.setItem(GH_BIO_CACHE_KEY, JSON.stringify({ bio: ghBio, ts: now }));
    } catch (_) {}
  } catch (_) {
    // При отсутствии сети остаётся перевод из data-i18n или закэшированный текст
  }
}

function formatBytes(bytes) {
  const b = Number(bytes) || 0;
  if (b < 1024) return b + ' B';
  if (b < 1048576) return (b / 1024).toFixed(1) + ' KB';
  if (b < 1073741824) return (b / 1048576).toFixed(2) + ' MB';
  return (b / 1073741824).toFixed(2) + ' GB';
}

function formatUptime(sec) {
  const s = Number(sec) || 0;
  const h = String(Math.floor(s / 3600)).padStart(2, '0');
  const m = String(Math.floor((s % 3600) / 60)).padStart(2, '0');
  const r = String(s % 60).padStart(2, '0');
  return `${h}:${m}:${r}`;
}

function encodeBase64Utf8(str) {
  if (typeof TextEncoder !== 'undefined') {
    const bytes = new TextEncoder().encode(str);
    let bin = '';
    for (let i = 0; i < bytes.length; i += 1) {
      bin += String.fromCharCode(bytes[i]);
    }
    return btoa(bin);
  }
  const utf8 = encodeURIComponent(str).replace(/%([0-9A-F]{2})/g, (_, p1) =>
    String.fromCharCode(parseInt(p1, 16))
  );
  return btoa(utf8);
}

async function daemonAction(action) {
  const res = await runShell(`sh "${SCRIPT_PATH}" ${action}`);
  const actionLabel = translateActionName(action);
  const replyLabel = translateDaemonReply(res.stdout, res.errno);
  showToast(replyLabel || actionLabel);
  await loadStats(false);
  if (currentLogCard === 1) {
    await loadLogs();
  }
}

async function generateConfig(andRestart) {
  const licInput = document.getElementById('licenseInput');
  const licRaw = licInput ? licInput.value.trim() : '';
  const safeLic = licRaw.replace(/[^A-Za-z0-9_-]/g, '');
  const btn1 = document.getElementById('btnGen');
  const btn2 = document.getElementById('btnGenRestart');
  if (btn1) btn1.disabled = true;
  if (btn2) btn2.disabled = true;
  showToast(t('toastGenerating'));

  const cmd = safeLic
    ? `sh "${SCRIPT_PATH}" generate "${safeLic}"`
    : `sh "${SCRIPT_PATH}" generate`;
  const res = await runShell(cmd);
  const out = (res.stdout || '').trim();

  if (btn1) btn1.disabled = false;
  if (btn2) btn2.disabled = false;

  if (res.errno === 0 && out.includes('GENERATED_OK')) {
    isEditingConfig = false;
    showToast(t('toastGenOk'));
    await loadStats(true);
    if (currentLogCard === 1) {
      await loadLogs();
    }
    if (andRestart) {
      await daemonAction('restart');
    }
  } else {
    showToast(translateDaemonReply(out, res.errno) || t('toastGenErr'));
  }
}

async function saveConfig(andRestart) {
  const area = document.getElementById('configArea');
  if (!area) return;
  const b64 = encodeBase64Utf8(area.value);
  const tmpPath = `${CONF_PATH}.tmp`;
  const cmd = `printf "%s" "${b64}" | base64 -d > "${tmpPath}" && [ -s "${tmpPath}" ] && mv "${tmpPath}" "${CONF_PATH}" && chmod 600 "${CONF_PATH}"`;
  const res = await runShell(cmd);
  if (res.errno === 0) {
    isEditingConfig = false;
    lastLoadedConfig = area.value;
    showToast(t('toastSaved'));
    if (andRestart) {
      await daemonAction('restart');
    }
  } else {
    showToast(t('toastSaveErr'));
  }
}

async function copyConfig() {
  const area = document.getElementById('configArea');
  const text = area ? area.value || '' : '';
  if (!text) {
    showToast(t('toastCopyEmpty'));
    return;
  }
  try {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      await navigator.clipboard.writeText(text);
      showToast(t('toastCopied'));
      return;
    }
  } catch (_) {}

  const ta = document.createElement('textarea');
  ta.value = text;
  ta.style.position = 'fixed';
  ta.style.opacity = '0';
  document.body.appendChild(ta);
  ta.select();
  try {
    document.execCommand('copy');
    showToast(t('toastCopied'));
  } catch (_) {
    showToast(t('toastCopyErr'));
  }
  document.body.removeChild(ta);
}

function setSwitchState(btnId, enabled) {
  const btn = document.getElementById(btnId);
  if (!btn) return;
  const isOn = Boolean(enabled);
  btn.classList.toggle('on', isOn);
  btn.setAttribute('aria-checked', isOn ? 'true' : 'false');
}

async function toggleAutostart() {
  const next = currentAutostart === 1 ? 0 : 1;
  const res = await runShell(`sh "${SCRIPT_PATH}" set-autostart ${next}`);
  if (res.errno === 0) {
    currentAutostart = next;
    updateAutostartUi();
    showToast(next === 1 ? t('toastAutostartOn') : t('toastAutostartOff'));
  }
}

function updateAutostartUi() {
  setSwitchState('autostartBtn', currentAutostart === 1);
}

async function toggleNetwatch() {
  const next = currentNetwatch === 1 ? 0 : 1;
  const res = await runShell(`sh "${SCRIPT_PATH}" set-netwatch ${next}`);
  if (res.errno === 0) {
    currentNetwatch = next;
    updateNetwatchUi();
    showToast(next === 1 ? t('toastNetwatchOn') : t('toastNetwatchOff'));
  }
}

function updateNetwatchUi() {
  setSwitchState('netwatchBtn', currentNetwatch === 1);
}

function updateLogCardUi() {
  const enabled = currentLogCard === 1;
  setSwitchState('logcardBtn', enabled);
  const logCard = document.getElementById('logCard');
  if (logCard) {
    logCard.style.display = enabled ? '' : 'none';
  }
}

async function toggleLogCard() {
  const next = currentLogCard === 1 ? 0 : 1;
  currentLogCard = next;
  localStorage.setItem(LOGCARD_KEY, String(next));
  updateLogCardUi();
  showToast(next === 1 ? t('toastLogCardOn') : t('toastLogCardOff'));
  if (next === 1) {
    await loadLogs();
  }
}

async function loadLogs() {
  if (currentLogCard !== 1) return;
  try {
    const res = await runShell(`tail -n 60 "${LOG_PATH}" 2>/dev/null`);
    if (res.errno === 0) {
      lastLogText = res.stdout || '';
      renderLogOutput();
    }
  } catch (err) {
    console.warn('Failed to load daemon log:', err);
  }
}

async function clearLogs() {
  try {
    const res = await runShell(`: > "${LOG_PATH}" 2>/dev/null`);
    if (res.errno === 0) {
      lastLogText = '';
      renderLogOutput();
      showToast(t('toastLogsCleared'));
    }
  } catch (err) {
    console.warn('Failed to clear daemon log:', err);
  }
}

async function loadStats(forceConfig) {
  if (statsInFlight) return;
  statsInFlight = true;
  try {
    const res = await runShell(`sh "${SCRIPT_PATH}" stats`);
    if (res.errno !== 0 || !res.stdout) {
      console.warn('Stats command failed:', res.errno, res.stdout);
      return;
    }

    const data = parseStatsJson(res.stdout);
    if (!data) return;

    const active = Number(data.running) === 1;
    lastActiveState = active;
    lastEndpoint = data.endpoint || '—';

    setTextById('ifaceBadge', data.iface || 'cfwarp0');
    const hero = document.getElementById('heroCard');
    if (hero) hero.classList.toggle('active', active);
    setTextById('statusText', active ? t('connected') : t('disconnected'));
    setTextById('endpointSub', `${t('endpointPrefix')}: ${lastEndpoint}`);
    setTextById('statState', active ? t('stateActive') : t('stateStopped'));
    setTextById(
      'statPing',
      data.ping_ms && data.ping_ms !== 'N/A' ? `${data.ping_ms} ${t('pingUnitMs')}` : t('notAvailable')
    );
    setTextById('statIp', data.public_ip && data.public_ip !== 'N/A' ? data.public_ip : t('notAvailable'));
    setTextById('statRx', formatBytes(data.rx_bytes));
    setTextById('statTx', formatBytes(data.tx_bytes));
    setTextById('statUptime', formatUptime(data.uptime_sec));

    currentAutostart = Number(data.autostart) === 1 ? 1 : 0;
    updateAutostartUi();

    currentNetwatch = Number(data.netwatch) === 0 ? 0 : 1;
    updateNetwatchUi();

    const area = document.getElementById('configArea');
    if (area && typeof data.config === 'string') {
      const parsedConf = data.config.replace(/\\n/g, '\n').replace(/\\t/g, '\t');
      lastLoadedConfig = parsedConf;
      if (forceConfig || !isEditingConfig) {
        area.value = parsedConf;
      }
    }

    if (currentLogCard === 1 && activeTabName === 'main') {
      await loadLogs();
    }
  } catch (err) {
    console.warn('Failed to parse stats JSON:', err);
  } finally {
    statsInFlight = false;
  }
}

function clearEnterBurst() {
  enterBurstTimers.forEach((id) => clearTimeout(id));
  enterBurstTimers = [];
}

function triggerOnEnterWebUi() {
  clearEnterBurst();
  if (document.hidden) return;
  loadStats(false);
  enterBurstTimers = [
    setTimeout(() => {
      if (!document.hidden) loadStats(false);
    }, 1500),
    setTimeout(() => {
      if (!document.hidden) loadStats(false);
    }, 3500)
  ];
}

function startStatsPolling() {
  stopStatsPolling();
  statsTimer = setInterval(() => {
    if (!document.hidden) {
      loadStats(false);
    }
  }, REFRESH_INTERVAL_MS);
}

function stopStatsPolling() {
  if (statsTimer) {
    clearInterval(statsTimer);
    statsTimer = null;
  }
}

document.addEventListener('visibilitychange', () => {
  if (document.hidden) {
    clearEnterBurst();
    stopStatsPolling();
  } else {
    triggerOnEnterWebUi();
    startStatsPolling();
  }
});

window.addEventListener('focus', () => {
  if (!document.hidden) {
    loadStats(false);
  }
});

window.addEventListener('pageshow', () => {
  if (!document.hidden) {
    triggerOnEnterWebUi();
  }
});

function bindEditorListeners() {
  const area = document.getElementById('configArea');
  if (!area) return;
  area.addEventListener('focus', () => {
    isEditingConfig = true;
  });
  area.addEventListener('blur', () => {
    if (area.value === lastLoadedConfig) {
      isEditingConfig = false;
    }
  });
}

function bindSwipeTabs() {
  const appEl = document.querySelector('.app');
  if (!appEl) return;

  let startX = 0;
  let startY = 0;
  let tracking = false;
  const SWIPE_THRESHOLD_X = 64;
  const MAX_SLOPE_RATIO = 0.75;

  appEl.addEventListener('touchstart', (e) => {
    if (!e.touches || e.touches.length !== 1) {
      tracking = false;
      return;
    }

    const target = e.target;
    if (
      target &&
      target.closest('textarea, input, .segmented-row, .lang-grid, .controls, .editor-actions, .log-box')
    ) {
      tracking = false;
      return;
    }

    startX = e.touches[0].clientX;
    startY = e.touches[0].clientY;
    tracking = true;
  }, { passive: true });

  appEl.addEventListener('touchend', (e) => {
    if (!tracking || !e.changedTouches || e.changedTouches.length === 0) {
      tracking = false;
      return;
    }
    tracking = false;

    const endX = e.changedTouches[0].clientX;
    const endY = e.changedTouches[0].clientY;
    const dx = endX - startX;
    const dy = endY - startY;
    const absX = Math.abs(dx);
    const absY = Math.abs(dy);

    if (absX < SWIPE_THRESHOLD_X) return;
    if (absY > absX * MAX_SLOPE_RATIO) return;

    const curIdx = getCurrentTabIndex();
    if (dx < 0 && curIdx < TAB_ORDER.length - 1) {
      switchTab(TAB_ORDER[curIdx + 1]);
    } else if (dx > 0 && curIdx > 0) {
      switchTab(TAB_ORDER[curIdx - 1]);
    }
  }, { passive: true });

  appEl.addEventListener('touchcancel', () => {
    tracking = false;
  }, { passive: true });
}

(async function init() {
  bindEditorListeners();
  bindSwipeTabs();
  updateLogCardUi();
  loadGithubBio();
  setThemeMode(themeMode);
  await setLangMode(langMode);
  loadModuleVersion();
  await loadStats(true);
  if (currentLogCard === 1) {
    await loadLogs();
  }
  startStatsPolling();
})();
