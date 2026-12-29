const BIN = "/data/adb/modules/playintegrityfix/webui";

function ksuExec(cmd) {
  if (typeof ksu === "undefined" || !ksu.exec) {
    console.warn("ksu bridge unavailable:", cmd);
    return "";
  }
  const r = ksu.exec(cmd);
  return r && typeof r === "object" ? (r.stdout || "") : (r || "");
}

// Background root command. exec in KernelSU blocks the page even with a callback, spawn does not.
let execSeq = 0;
function ksuExecAsync(cmd, timeout = 60000) {
  return new Promise(resolve => {
    if (typeof ksu === "undefined") return resolve("");
    const cb = `ni_exec_${Date.now()}_${execSeq++}`;
    const out = [];
    let timer = null;
    const done = text => { clearTimeout(timer); window[cb] = noop; resolve(text); };
    const noop = { stdout: { emit() {} }, stderr: { emit() {} }, emit() {} };
    timer = setTimeout(() => done(""), timeout);
    try {
      if (ksu.spawn) {
        window[cb] = {
          stdout: { emit: (_, line) => out.push(line) },
          stderr: { emit() {} },
          // small delay: the last lines may arrive after exit
          emit: ev => { if (ev === "exit" || ev === "error") setTimeout(() => done(out.join("\n")), 100); }
        };
        ksu.spawn(cmd, "[]", "{}", cb);
      } else {
        window[cb] = (errno, stdout) => done(stdout || "");
        ksu.exec(cmd, "{}", cb);
      }
    } catch (e) { done(ksuExec(cmd)); }
  });
}

// Wait for the browser to paint the current state.
const nextPaint = () => new Promise(r => requestAnimationFrame(() => setTimeout(r)));

function b64(str) {
  return btoa(unescape(encodeURIComponent(str)));
}

function parseJSON(s, fallback) {
  try { return JSON.parse(s); } catch (e) { return fallback; }
}

function fmtTime(sec) {
  if (sec === null || sec === undefined || sec === "") return t("never");
  if (/^\d+$/.test(String(sec))) {
    const n = Number(sec);
    if (!n) return t("never");
    return new Date((n < 100000000000 ? n * 1000 : n)).toLocaleString();
  }
  const d = new Date(sec);
  return Number.isNaN(d.getTime()) ? String(sec) : d.toLocaleString();
}

// Read the X.509 notAfter value from a DER-encoded certificate.
// Android Keybox XML stores each certificate as PEM inside CertificateChain.
function asn1Tlv(bytes, offset) {
  if (offset >= bytes.length) throw new Error("ASN.1: unexpected end");
  const tag = bytes[offset++];
  if (offset >= bytes.length) throw new Error("ASN.1: missing length");
  let length = bytes[offset++];
  if (length & 0x80) {
    const count = length & 0x7f;
    if (!count || count > 4 || offset + count > bytes.length) throw new Error("ASN.1: invalid length");
    length = 0;
    for (let i = 0; i < count; i++) length = length * 256 + bytes[offset++];
  }
  const end = offset + length;
  if (end > bytes.length) throw new Error("ASN.1: truncated value");
  return { tag, start: offset, end };
}

function asn1Children(bytes, sequence) {
  const children = [];
  let offset = sequence.start;
  while (offset < sequence.end) {
    const item = asn1Tlv(bytes, offset);
    if (item.end > sequence.end) throw new Error("ASN.1: child exceeds sequence");
    children.push(item);
    offset = item.end;
  }
  return children;
}

function parseAsn1Time(bytes, item) {
  const raw = String.fromCharCode.apply(null, bytes.subarray(item.start, item.end));
  let m, year, rest;
  if (item.tag === 0x17) {
    m = raw.match(/^(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?Z$/);
    if (!m) throw new Error("Invalid UTCTime");
    year = Number(m[1]);
    year += year >= 50 ? 1900 : 2000;
    rest = m.slice(2);
  } else if (item.tag === 0x18) {
    m = raw.match(/^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?(?:\.\d+)?Z$/);
    if (!m) throw new Error("Invalid GeneralizedTime");
    year = Number(m[1]);
    rest = m.slice(2);
  } else {
    throw new Error("Unsupported X.509 time tag");
  }
  const month = Number(rest[0]), day = Number(rest[1]), hour = Number(rest[2]);
  const minute = Number(rest[3]), second = Number(rest[4] || 0);
  const date = new Date(Date.UTC(year, month - 1, day, hour, minute, second));
  if (date.getUTCFullYear() !== year || date.getUTCMonth() !== month - 1 || date.getUTCDate() !== day) {
    throw new Error("Invalid X.509 date");
  }
  return date;
}

function parseCertificateNotAfter(pem) {
  const match = String(pem).match(/-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----/);
  if (!match) throw new Error("PEM certificate not found");
  const binary = atob(match[1].replace(/\s+/g, ""));
  const der = Uint8Array.from(binary, ch => ch.charCodeAt(0));
  const certificate = asn1Tlv(der, 0);
  if (certificate.tag !== 0x30) throw new Error("Invalid certificate sequence");
  const certFields = asn1Children(der, certificate);
  const tbs = certFields[0];
  if (!tbs || tbs.tag !== 0x30) throw new Error("Invalid TBSCertificate");
  const fields = asn1Children(der, tbs);
  let i = fields[0] && fields[0].tag === 0xa0 ? 1 : 0;
  // TBSCertificate: serial, signature, issuer, validity, subject, public key...
  const validity = fields[i + 3];
  if (!validity || validity.tag !== 0x30) throw new Error("X.509 validity field not found");
  const dates = asn1Children(der, validity);
  if (dates.length < 2) throw new Error("X.509 notAfter field not found");
  return parseAsn1Time(der, dates[1]);
}

function getKeyboxExpiry(xmlText) {
  if (!xmlText) return "";
  const doc = new DOMParser().parseFromString(xmlText, "application/xml");
  if (doc.getElementsByTagName("parsererror").length) return "";
  const chains = Array.from(doc.getElementsByTagName("*"))
    .filter(el => el.localName === "CertificateChain");
  const expiries = [];
  for (const chain of chains) {
    const cert = Array.from(chain.getElementsByTagName("*"))
      .find(el => el.localName === "Certificate");
    if (!cert) continue;
    try { expiries.push(parseCertificateNotAfter(cert.textContent || "")); }
    catch (e) { console.warn("Could not read Keybox certificate expiry:", e); }
  }
  if (!expiries.length) return "";
  // Show the earliest leaf-certificate expiration across all key chains.
  const earliest = new Date(Math.min.apply(null, expiries.map(d => d.getTime())));
  return earliest.toISOString().slice(0, 10);
}


const I18N = {
  en: {
    autoDesc:"Once a day downloads a new keybox from the frenzylag/nointegritykeybox repository (replaces the current one) and changes the fingerprint via PIF at the chosen interval.",autoEvery:"Change fingerprint every, days:",autoLast:"Keybox: {0} · Fingerprint: {1}",
    killPs:"Force stop Play Store",psStopped:"Play Store stopped",psFailed:"Could not stop Play Store",
    checkNow:"Check now",chk_ok:"Valid, not revoked",chk_soon:"Expires in less than a day",chk_expired:"Expired",chk_revoked:"Revoked by Google",chk_aosp:"AOSP keybox, not checked",chk_none:"No keybox",chk_error:"Check failed",chk_unknown:"Revocation not verified (no network)",
    teeRunning:"running",teeStopped:"stopped",zygiskPresent:"present",zygiskAbsent:"absent",sourceWord:"source",updated:"updated",bytes:"bytes",
    loading:"Loading…",tabStatus:"Status",tabKeybox:"Keybox",tabApps:"Apps",tabSettings:"Settings",tabLogs:"Logs",
    updateFp:"Update fingerprint",matchPatch:"Match my security patch strictly (-m)",source:"Source:",size:"Size:",expires:"Expires:",unknown:"Unknown",takrTitle:"Tricky Addon Keybox Repository (TAKR)",takrHelp:"Choose a keybox below to download and install it as <code>/data/adb/tricky_store/keybox.xml</code>.",
    customSource:"Custom source",urlPlaceholder:"https://.../keybox.xml",downloadInstall:"Download and install",reset:"Reset",
    restoreAosp:"Restore AOSP software keybox",chooseFile:"Choose file",noFile:"No file selected",sourceLabel:"Source:",
    searchPlaceholder:"Search: app name or package",myApps:"My apps",allApps:"All",selectedApps:"Selected",
    refreshList:"Refresh list",appsHint:"Tap to enable or disable. Long-press a row to change mode: auto, <code>?</code> (leaf), or <code>!</code> (generate).",
    targetText:"Edit target.txt as text",save:"Save",refresh:"Refresh",modeAuto:"Auto",modeAutoDesc:"TEESimulator decides how to spoof the chain",
    modeLeafDesc:"Always replace the leaf certificate",modeGenDesc:"Always generate the entire certificate",modeOff:"Disable",
    modeOffDesc:"Remove package from target.txt",cancel:"Cancel",noApps:"No apps found",loadingApps:"Loading apps…",
    appListError:"Could not load app list. Check Logs.",nothingFound:"No results",selectedCount:"Selected {0} of {1}",
    never:"Never",working:"Updating fingerprint…",done:"Done",error:"Error: {0}",keyboxUpdated:"Keybox updated",
    aospRestored:"AOSP keybox restored",fileTooLarge:"File is larger than 1 MB",fileReadError:"Could not read file",
    writingFile:"Writing import data…",importFailed:"Import failed: {0}",imported:"Keybox imported from file",
    takrIssue:"TAKR delivery error for {0}: {1}",noResponse:"No response",targetSaved:"target.txt saved",targetSaveError:"Error: {0}",emptyLogs:"(empty)",
    modeNames:{auto:"auto",leaf:"leaf hack",gen:"generate",off:"disabled"},
    settingLabels:{spoofBuild:"spoofBuild — spoof build fields",spoofProps:"spoofProps — spoof system props for GMS",spoofProvider:"spoofProvider — custom keystore provider",spoofSignature:"spoofSignature — ROM signature (testkey)",spoofVendingBuild:"spoofVendingBuild — separate Play Store fingerprint",spoofVendingSdk:"spoofVendingSdk — spoof SDK 32 for Play Store",DEBUG:"DEBUG — verbose module logs"}
  },
  ru: {
    autoDesc:"Раз в сутки качает новый keybox из репозитория frenzylag/nointegritykeybox (заменяет текущий) и меняет fingerprint через PIF с выбранным интервалом.",autoEvery:"Менять fingerprint раз в, дней:",autoLast:"Keybox: {0} · Fingerprint: {1}",
    killPs:"Остановить Play Store",psStopped:"Play Store остановлен",psFailed:"Не удалось остановить Play Store",
    checkNow:"Проверить",chk_ok:"Действует, не отозван",chk_soon:"Истекает меньше чем через сутки",chk_expired:"Истёк",chk_revoked:"Отозван Google",chk_aosp:"AOSP keybox, не проверяется",chk_none:"Keybox отсутствует",chk_error:"Ошибка проверки",chk_unknown:"Отзыв не проверен (нет сети)",
    teeRunning:"работает",teeStopped:"не запущен",zygiskPresent:"есть",zygiskAbsent:"нет",sourceWord:"источник",updated:"обновлён",bytes:"байт",
    loading:"Загрузка…",tabStatus:"Статус",tabKeybox:"Keybox",tabApps:"Приложения",tabSettings:"Настройки",tabLogs:"Логи",
    updateFp:"Обновить fingerprint",matchPatch:"Строго подбирать под мою security patch (-m)",source:"Источник:",size:"Размер:",expires:"Истекает:",unknown:"Неизвестно",takrTitle:"Tricky Addon Keybox Repository (TAKR)",takrHelp:"Выбери keybox ниже: он скачается и установится как <code>/data/adb/tricky_store/keybox.xml</code>.",
    customSource:"Свой источник",urlPlaceholder:"https://.../keybox.xml",downloadInstall:"Скачать и установить",reset:"Сброс",
    restoreAosp:"Вернуть AOSP software keybox",chooseFile:"Выбрать файл",noFile:"Файл не выбран",sourceLabel:"Источник:",
    searchPlaceholder:"Поиск: название или пакет",myApps:"Мои",allApps:"Все",selectedApps:"Выбранные",
    refreshList:"Обновить список",appsHint:"Нажатие включает или выключает приложение. Долгое нажатие меняет режим: auto, <code>?</code> (leaf) или <code>!</code> (generate).",
    targetText:"Редактировать target.txt",save:"Сохранить",refresh:"Обновить",modeAuto:"Обычный",modeAutoDesc:"TEESimulator сам выбирает способ подмены цепочки",
    modeLeafDesc:"Всегда подменять leaf-сертификат",modeGenDesc:"Всегда генерировать сертификат целиком",modeOff:"Убрать",
    modeOffDesc:"Удалить пакет из target.txt",cancel:"Отмена",noApps:"Приложения не найдены",loadingApps:"Загружаю приложения…",
    appListError:"Не удалось получить список. Смотри вкладку «Логи».",nothingFound:"Ничего не найдено",selectedCount:"Выбрано {0} из {1}",
    never:"Никогда",working:"Обновляю fingerprint…",done:"Готово",error:"Ошибка: {0}",keyboxUpdated:"Keybox обновлён",
    aospRestored:"Возвращён AOSP keybox",fileTooLarge:"Файл больше 1 МБ",fileReadError:"Не удалось прочитать файл",
    writingFile:"Записываю файл импорта…",importFailed:"Ошибка импорта: {0}",imported:"Keybox импортирован из файла",
    takrIssue:"TAKR: ошибка выдачи {0} — {1}",noResponse:"Нет ответа",targetSaved:"target.txt сохранён",targetSaveError:"Ошибка: {0}",emptyLogs:"(пусто)",
    modeNames:{auto:"обычный",leaf:"leaf hack",gen:"generate",off:"убран"},
    settingLabels:{spoofBuild:"spoofBuild — подменить build-поля",spoofProps:"spoofProps — подменить системные prop для GMS",spoofProvider:"spoofProvider — свой keystore provider",spoofSignature:"spoofSignature — подпись ROM (testkey)",spoofVendingBuild:"spoofVendingBuild — отдельный fingerprint Play Store",spoofVendingSdk:"spoofVendingSdk — подменить SDK 32 для Play Store",DEBUG:"DEBUG — подробные логи модуля"}
  }
};
let currentLang = "en";
function t(key, ...args) {
  let v = I18N[currentLang][key] || I18N.en[key] || key;
  if (typeof v !== "string") return v;
  return v.replace(/\{(\d+)\}/g, (_, n) => args[Number(n)] ?? "");
}
function applyLang() {
  document.documentElement.lang = currentLang;
  document.querySelectorAll("[data-i18n]").forEach(el => {
    const value = I18N[currentLang][el.dataset.i18n];
    if (typeof value === "string") el.innerHTML = value;
  });
  document.querySelectorAll("[data-i18n-title]").forEach(el => {
    el.title = t(el.dataset.i18nTitle);
  });
  document.querySelectorAll("[data-i18n-placeholder]").forEach(el => {
    el.placeholder = t(el.dataset.i18nPlaceholder);
  });
  const toggle = document.getElementById("lang-toggle");
  if (toggle) toggle.textContent = currentLang === "en" ? "RU" : "EN";
  renderApps();
}
function loadLanguage() {
  const cfg = parseJSON(ksuExec(`sh ${BIN}/lang.sh get`), {});
  currentLang = cfg.lang === "ru" ? "ru" : "en";
  applyLang();
}
function setLanguage(lang) {
  const r = parseJSON(ksuExec(`sh ${BIN}/lang.sh set ${lang}`), {ok:false});
  if (!r.ok) return;
  currentLang = lang;
  applyLang();
  loadStatus();
}

// ---- tabs ----
document.querySelectorAll("#tabs button").forEach(btn => {
  btn.onclick = () => {
    document.querySelectorAll("#tabs button").forEach(b => b.classList.remove("active"));
    document.querySelectorAll(".tab").forEach(t => t.classList.remove("active"));
    btn.classList.add("active");
    document.getElementById("tab-" + btn.dataset.tab).classList.add("active");
    if (btn.dataset.tab === "apps") { appsLoad(); loadTargets(); }
    if (btn.dataset.tab === "settings") loadSettings();
    if (btn.dataset.tab === "logs") loadLogs();
  };
});

// ---- status ----
function loadStatus() {
  const s = parseJSON(ksuExec(`sh ${BIN}/status.sh`), {});
  document.getElementById("statusline").textContent =
     "v" + (s.module_version || "?") + " · TEESimulator " + (s.tee_running ? t("teeRunning") : t("teeStopped")) +
    " · Zygisk " + (s.zygisk_present ? t("zygiskPresent") : t("zygiskAbsent"));
  document.getElementById("status-card").innerHTML = `
    <b>Fingerprint:</b> ${s.fingerprint || "—"}<br>
    ${t("updated")} ${fmtTime(s.fingerprint_mtime)}<br>
    <b>Security patch:</b> ${s.security_patch || "—"}<br>
    <b>Keybox:</b> ${t("sourceWord")} ${s.keybox_source || "—"}, ${s.keybox_size || 0} ${t("bytes")},
    ${t("updated")} ${fmtTime(s.keybox_mtime)}`;
  document.getElementById("kb-source").textContent = s.keybox_source || "—";
  document.getElementById("kb-source-line").textContent = s.keybox_source || "—";
  document.getElementById("kb-size").textContent = s.keybox_size || 0;
  document.getElementById("kb-mtime").textContent = fmtTime(s.keybox_mtime);
  const expiresEl = document.getElementById("kb-expires");
  if (expiresEl) {
    try {
      const xml = ksuExec("cat /data/adb/tricky_store/keybox.xml");
      expiresEl.textContent = getKeyboxExpiry(xml) || t("unknown");
    } catch (e) {
      console.warn("Could not determine Keybox expiry:", e);
      expiresEl.textContent = t("unknown");
    }
  }
}

document.getElementById("btn-update-fp").onclick = () => {
    ksu.toast ? ksu.toast(t("working")) : null;
  const r = parseJSON(ksuExec(`sh ${BIN}/update_fp.sh`), { ok: false });
  ksu.toast && ksu.toast(r.ok ? t("done") : t("error", r.error || t("seeLogs")));
};

document.getElementById("btn-kill-ps").onclick = async (e) => {
  const btn = e.currentTarget;
  btn.disabled = true;
  const r = parseJSON(await ksuExecAsync(`sh ${BIN}/killps.sh`), { ok: false });
  ksu.toast && ksu.toast(t(r.ok ? "psStopped" : "psFailed"));
  btn.disabled = false;
};

// ---- keybox / TAKR (keybox.kowx712.cc) ----
const REPO_URL = "https://keybox.kowx712.cc";
const REPO_PAGE = REPO_URL + "/en";
let takrOrigin = null;
let hsTimer = null;

// single-quote escape so any URL survives the shell
function shQuote(s) {
  return "'" + String(s).replace(/'/g, "'\\''") + "'";
}

function kbExec(mode, url, label) {
  const args = [mode];
  if (url !== undefined) args.push(shQuote(url));
  if (label !== undefined) args.push(shQuote(label));
  const out = ksuExec(`sh ${BIN}/update_keybox.sh ${args.join(" ")}`);
  const r = parseJSON(out, { ok: false, error: out ? t("unexpectedResponse") : t("bridgeUnavailable") });
  ksu.toast && ksu.toast(r.ok ? t("keyboxUpdated") : t("error", r.error || t("seeLogs")));
  loadStatus();
  return r;
}

function kbFrame() { return document.getElementById("takr-frame"); }

// handshake: repeat every 500ms until the repo answers handshake_ack
function startHandshake() {
  stopHandshake();
  const f = kbFrame();
  if (!f || !f.contentWindow) return;
  hsTimer = setInterval(() => {
    try { f.contentWindow.postMessage({ type: "handshake" }, REPO_URL); } catch (e) { /* iframe not ready yet */ }
  }, 500);
}

function stopHandshake() {
  if (hsTimer) { clearInterval(hsTimer); hsTimer = null; }
}

window.addEventListener("message", (event) => {
  if (event.origin !== REPO_URL) return;
  const msg = event.data || {};

  if (msg.type === "handshake_ack") {
    takrOrigin = event.origin;
    stopHandshake();
    return;
  }

  if (msg.type === "download" && msg.url) {
    let url = String(msg.url);
    try { url = new URL(url, REPO_URL).href; } catch (e) { /* keep as is */ }
    const label = ("TAKR " + (msg.identity || msg.name || "")).trim();
    // Expiry is derived from the downloaded certificate chain after installation;
    // repository message metadata is not authoritative for X.509 validity.
    kbExec("url", url, label);
    return;
  }

  if (msg.type === "error") {
    ksu.toast && ksu.toast(t("takrIssue", msg.identity || "", msg.error || "?"));
  }
});

const takrFrameEl = kbFrame();
if (takrFrameEl) {
  takrFrameEl.addEventListener("load", startHandshake);
  if (takrFrameEl.contentWindow) startHandshake();
}

document.querySelector('#tabs button[data-tab="keybox"]').addEventListener("click", () => {
  const f = kbFrame();
  if (f && !f.src) f.src = REPO_PAGE;
  startHandshake();
});

document.getElementById("btn-custom-url").onclick = () => {
  const url = document.getElementById("custom-url").value.trim();
  if (!url) return;
  kbExec("url", url, "custom");
};

document.getElementById("btn-aosp").onclick = () => {
  const r = parseJSON(ksuExec(`sh ${BIN}/update_keybox.sh aosp`), { ok: false });
  ksu.toast && ksu.toast(r.ok ? t("aospRestored") : t("error", ""));
  loadStatus();
};

async function kbCheck(force) {
  document.getElementById("kb-check").textContent = t("loading");
  const r = parseJSON(await ksuExecAsync(`sh ${BIN}/check_keybox.sh ${force ? "force" : ""}`, 120000), { state: "error" });
  const state = r.state === "ok" && r.revocation !== "ok" ? "unknown" : r.state;
  document.getElementById("kb-check").textContent = t("chk_" + state);
}
document.getElementById("btn-kb-check").onclick = () => kbCheck(true);
document.querySelector('#tabs button[data-tab="keybox"]').addEventListener("click", () => kbCheck(false));

// ---- apps / target.txt ----
const MODE_TEXT = { auto: "", leaf: "?", gen: "!", off: "" };
const MODE_LABEL = { auto: "auto", leaf: "leaf", gen: "generate", off: "off" };
let appsData = null;
let appsFilter = "user";
let appsQuery = "";
let sheetApp = null;

function appsNotify(msg) { if (typeof ksu !== "undefined" && ksu.toast) ksu.toast(msg); }

// Native manager API (KernelSU / KsuWebUI): fast and without a root shell.
async function appsFromBridge() {
  if (typeof ksu === "undefined" || !ksu.listPackages || !ksu.getPackagesInfo) return null;
  try {
    const pkgs = [...new Set(JSON.parse(ksu.listPackages("all")))];
    if (!pkgs.length) return null;
    const modes = {};
    (await ksuExecAsync("cat /data/adb/tricky_store/target.txt")).split("\n").forEach(line => {
      line = line.trim();
      if (!line || line[0] === "#") return;
      const m = line.endsWith("!") ? "gen" : line.endsWith("?") ? "leaf" : "auto";
      modes[m === "auto" ? line : line.slice(0, -1).trim()] = m;
    });
    const apps = new Map();
    const list = document.getElementById("apps-list");
    for (let i = 0; i < pkgs.length; i += 15) {
      list.textContent = `${t("loadingApps")} ${i}/${pkgs.length}`;
      await nextPaint(); // paint and process taps between batches
      JSON.parse(ksu.getPackagesInfo(JSON.stringify(pkgs.slice(i, i + 15)))).forEach(p => {
        if (!p || !p.packageName) return;
        apps.set(p.packageName, { pkg: p.packageName, label: p.appLabel || p.packageName,
          sys: p.isSystem ? 1 : 0, mode: modes[p.packageName] || "off" });
      });
    }
    return apps.size ? [...apps.values()] : null;
  } catch (e) {
    console.warn("native package API failed:", e);
    return null;
  }
}

let appsLoading = false;
async function appsLoad(force) {
  const list = document.getElementById("apps-list");
  if (appsData && !force) { renderApps(); return; }
  if (appsLoading || !list) return;
  appsLoading = true;
  list.textContent = t("loadingApps");
  await nextPaint();
  try {
    const arr = await appsFromBridge() ||
      parseJSON(await ksuExecAsync(`sh ${BIN}/apps.sh list`), null);
    if (!Array.isArray(arr)) { list.textContent = t("appListError"); return; }
    appsData = arr.sort((a, b) => String(a.label || a.pkg).localeCompare(String(b.label || b.pkg), "ru"));
    renderApps();
  } finally {
    appsLoading = false;
  }
}

function appsSelectedCount() {
  return appsData ? appsData.filter(a => a.mode !== "off").length : 0;
}

function appColor(pkg) {
  let h = 0;
  for (let i = 0; i < pkg.length; i++) h = (h * 31 + pkg.charCodeAt(i)) % 360;
  return `hsl(${h} 55% 42%)`;
}

let renderGen = 0;
function renderApps() {
  const list = document.getElementById("apps-list");
  if (!list || !appsData) return;
  const gen = ++renderGen;
  const q = appsQuery.trim().toLowerCase();
  const shown = appsData.filter(a => {
    if (appsFilter === "user" && a.sys) return false;
    if (appsFilter === "selected" && a.mode === "off") return false;
    if (!q) return true;
    return String(a.label || "").toLowerCase().includes(q) || a.pkg.toLowerCase().includes(q);
  });
  const cnt = document.getElementById("apps-count");
  if (cnt) cnt.textContent = t("selectedCount", appsSelectedCount(), appsData.length);
  if (!shown.length) {
    list.textContent = t("nothingFound");
    return;
  }
  list.innerHTML = "";
  let frag = document.createDocumentFragment();
  const addRow = a => {
    const row = document.createElement("div");
    row.className = "app-row" + (a.mode === "off" ? "" : " on");
    row.dataset.pkg = a.pkg;

    const av = document.createElement("div");
    av.className = "avatar";
    av.style.background = appColor(a.pkg);
    av.textContent = (String(a.label || a.pkg).trim().charAt(0) || "?").toUpperCase();

    const icon = document.createElement("img");
    icon.loading = "lazy";
    icon.alt = "";
    icon.onload = () => { av.style.background = "none"; av.replaceChildren(icon); };
    icon.src = "ksu://icon/" + a.pkg;
    // a lazy image outside the DOM does not load, so hide it inside the avatar until loaded
    icon.style.opacity = "0";
    icon.addEventListener("load", () => { icon.style.opacity = "1"; });
    av.appendChild(icon);

    const meta = document.createElement("div");
    meta.className = "app-meta";
    const lb = document.createElement("div");
    lb.className = "app-label";
    lb.textContent = a.label || a.pkg;
    const pk = document.createElement("div");
    pk.className = "app-pkg";
    pk.textContent = a.pkg;
    meta.appendChild(lb);
    meta.appendChild(pk);

    const badge = document.createElement("div");
    badge.className = "badge " + a.mode;
    badge.textContent = MODE_TEXT[a.mode] || "";

    const chk = document.createElement("input");
    chk.type = "checkbox";
    chk.checked = a.mode !== "off";
    chk.tabIndex = -1;

    row.appendChild(av); row.appendChild(meta); row.appendChild(badge); row.appendChild(chk);
    bindRow(row, a, chk);
    frag.appendChild(row);
  };
  let pos = 0;
  const batch = () => {
    if (gen !== renderGen) return; // a new render has started
    shown.slice(pos, pos += 30).forEach(addRow);
    list.appendChild(frag);
    frag = document.createDocumentFragment();
    if (pos < shown.length) setTimeout(batch, 16);
  };
  batch();
}

function bindRow(row, app, chk) {
  let timer = null, longPressed = false, sx = 0, sy = 0;
  const clear = () => { if (timer) { clearTimeout(timer); timer = null; } };
  row.addEventListener("pointerdown", (e) => {
    longPressed = false;
    sx = e.clientX; sy = e.clientY;
    clear();
    timer = setTimeout(() => { longPressed = true; openModeSheet(app); }, 450);
  });
  row.addEventListener("pointermove", (e) => {
    if (Math.abs(e.clientX - sx) > 12 || Math.abs(e.clientY - sy) > 12) clear();
  });
  ["pointerup", "pointercancel", "pointerleave"].forEach(ev => row.addEventListener(ev, clear));
  row.addEventListener("contextmenu", (e) => { e.preventDefault(); openModeSheet(app); });
  row.addEventListener("click", (e) => {
    if (longPressed) { longPressed = false; e.preventDefault(); return; }
    if (e.target === chk) return;
    chk.checked = !chk.checked;
    appsSetMode(app, chk.checked ? "auto" : "off");
  });
  chk.addEventListener("change", () => appsSetMode(app, chk.checked ? "auto" : "off"));
}

function appsSetMode(app, mode) {
  const r = parseJSON(ksuExec(`sh ${BIN}/apps.sh set ${mode} ${shQuote(app.pkg)}`), { ok: false, error: t("noResponse") });
  if (!r.ok) { appsNotify(t("error", r.error || t("seeLogs"))); renderApps(); return; }
  app.mode = mode;
  renderApps();
  appsNotify(`${app.label || app.pkg}: ${I18N[currentLang].modeNames[mode]}`);
}

function openModeSheet(app) {
  sheetApp = app;
  const t = document.getElementById("sheet-title");
  if (t) t.textContent = `${app.label || app.pkg} · ${app.pkg}`;
  const sh = document.getElementById("mode-sheet");
  if (!sh) return;
  sh.querySelectorAll("button[data-mode]").forEach(b => {
    b.classList.toggle("current", b.dataset.mode === app.mode);
  });
  sh.classList.remove("hidden");
}

function closeModeSheet() {
  const sh = document.getElementById("mode-sheet");
  if (sh) sh.classList.add("hidden");
  sheetApp = null;
}

function initApps() {
  const search = document.getElementById("apps-search");
  if (search) search.oninput = () => { appsQuery = search.value; renderApps(); };
  document.querySelectorAll("#apps-filters .chip").forEach(c => {
    c.onclick = () => {
      document.querySelectorAll("#apps-filters .chip").forEach(x => x.classList.remove("active"));
      c.classList.add("active");
      appsFilter = c.dataset.filter;
      renderApps();
    };
  });
  const sh = document.getElementById("mode-sheet");
  if (sh) {
    sh.addEventListener("click", (e) => { if (e.target === sh) closeModeSheet(); });
    sh.querySelectorAll("button[data-mode]").forEach(b => {
      b.onclick = () => {
        const app = sheetApp;
        const mode = b.dataset.mode;
        closeModeSheet();
        if (!app || mode === app.mode) return;
        appsSetMode(app, mode);
      };
    });
    const cancel = sh.querySelector("button.cancel");
    if (cancel) cancel.onclick = closeModeSheet;
  }
  const rf = document.getElementById("btn-apps-refresh");
  if (rf) rf.onclick = () => appsLoad(true);
}

async function loadTargets() {
  const ta = document.getElementById("targets-text");
  const save = document.getElementById("btn-targets-save");
  save.disabled = true; // prevent overwriting target.txt with an empty field
  await nextPaint();
  const arr = parseJSON(await ksuExecAsync(`sh ${BIN}/targets.sh get`), null);
  if (!Array.isArray(arr)) return;
  ta.value = arr.join("\n");
  save.disabled = false;
}

const btnTargetsSave = document.getElementById("btn-targets-save");
if (btnTargetsSave) btnTargetsSave.onclick = () => {
  const text = document.getElementById("targets-text").value;
  const r = parseJSON(ksuExec(`sh ${BIN}/targets.sh set ${b64(text)}`), { ok: false });
  appsNotify(r.ok ? t("targetSaved") : t("targetSaveError", r.error || ""));
  if (r.ok) appsLoad(true);
};

// ---- settings / pif.prop ----
const SETTING_LABELS = {
  spoofBuild: "spoofBuild", spoofProps: "spoofProps", spoofProvider: "spoofProvider",
  spoofSignature: "spoofSignature", spoofVendingBuild: "spoofVendingBuild",
  spoofVendingSdk: "spoofVendingSdk", DEBUG: "DEBUG"
};
async function loadAuto() {
  const on = document.getElementById("auto-on"), days = document.getElementById("auto-days");
  const a = parseJSON(await ksuExecAsync(`sh ${BIN}/auto.sh get`), null);
  if (!a) return;
  on.checked = a.on === 1;
  days.value = a.days;
  document.getElementById("auto-days-val").textContent = a.days;
  document.getElementById("auto-last").textContent = t("autoLast", fmtTime(a.kb), fmtTime(a.fp));
  on.disabled = days.disabled = false;
}
async function autoRun() {
  await ksuExecAsync(`sh ${BIN}/auto.sh run`, 300000);
  await loadAuto();
  loadStatus();
}
document.getElementById("auto-on").onchange = async (e) => {
  await ksuExecAsync(`sh ${BIN}/auto.sh set on ${e.target.checked ? 1 : 0}`);
  if (e.target.checked) autoRun();
};
document.getElementById("auto-days").oninput = (e) => {
  document.getElementById("auto-days-val").textContent = e.target.value;
};
document.getElementById("auto-days").onchange = (e) => ksuExecAsync(`sh ${BIN}/auto.sh set days ${Number(e.target.value)}`);

function loadSettings() {
  loadAuto();
  const s = parseJSON(ksuExec(`sh ${BIN}/prop.sh get`), {});
  const el = document.getElementById("settings-list");
  el.innerHTML = "";
  Object.keys(SETTING_LABELS).forEach(key => {
    const row = document.createElement("div");
    row.className = "setting-row";
    const on = s[key] === "1" || s[key] === "true";
    row.innerHTML = `<span>${I18N[currentLang].settingLabels[key]}</span>
      <input type="checkbox" data-key="${key}" ${on ? "checked" : ""}>`;
    row.querySelector("input").onchange = (e) => {
      const v = e.target.checked ? "1" : "0";
      ksuExec(`sh ${BIN}/prop.sh set ${key} ${v}`);
    };
    el.appendChild(row);
  });
}

// ---- logs ----
function loadLogs() {
  document.getElementById("logs-text").textContent = ksuExec(`sh ${BIN}/logs.sh 300`) || t("emptyLogs");
}
document.getElementById("btn-logs-refresh").onclick = loadLogs;



// ---- import keybox from local XML ----
const fileInput = document.getElementById("keybox-file");

function validateKeyboxXml(xmlText) {
  const doc = new DOMParser().parseFromString(xmlText, "application/xml");
  if (doc.getElementsByTagName("parsererror").length ||
      (doc.documentElement && doc.documentElement.localName === "parsererror")) {
    throw new Error("Invalid XML: parsing failed");
  }

  const elements = Array.from(doc.getElementsByTagName("*"));
  const hasElement = (name) => elements.some(el => el.localName === name);
  if (!doc.documentElement || doc.documentElement.localName !== "AndroidAttestation") {
    throw new Error("Invalid keybox: AndroidAttestation root element is missing");
  }
  if (!hasElement("Keybox") || !elements.some(el =>
      el.localName === "Key" && el.hasAttribute("algorithm"))) {
    throw new Error("Invalid keybox: Keybox/Key algorithm element is missing");
  }
  if (!/-----BEGIN (?:[A-Z ]+ )?CERTIFICATE-----/.test(xmlText)) {
    throw new Error("Invalid keybox: PEM certificate is missing");
  }
}

fileInput.onchange = () => {
  const file = fileInput.files && fileInput.files[0];
  if (!file) return;

  document.getElementById("keybox-file-name").textContent = file.name;

  // accept= is only a picker hint; validate extension and actual XML content too.
  if (!/\.xml$/i.test(file.name)) {
    ksu.toast && ksu.toast(t("importFailed", "Choose an .xml file"));
    fileInput.value = "";
    return;
  }
  if (file.size === 0 || file.size > 1048576) {
    ksu.toast && ksu.toast(file.size > 1048576 ? t("fileTooLarge") : t("importFailed", "Empty file"));
    fileInput.value = "";
    return;
  }

  const reader = new FileReader();
  reader.onerror = () => {
    ksu.toast && ksu.toast(t("fileReadError"));
    fileInput.value = "";
  };
  reader.onload = () => {
    try {
      const bytes = new Uint8Array(reader.result);
      const xmlText = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
      validateKeyboxXml(xmlText);

      let binary = "";
      for (let i = 0; i < bytes.length; i += 0x8000) {
        binary += String.fromCharCode.apply(null, bytes.subarray(i, Math.min(i + 0x8000, bytes.length)));
      }
      const encoded = btoa(binary);
      ksu.toast && ksu.toast(t("writingFile"));

      const runRaw = (cmd) => {
        const r = ksu.exec(cmd);
        if (r && typeof r === "object") {
          if (r.errno) throw new Error(r.stderr || t("noResponse"));
          return r.stdout || "";
        }
        return r || "";
      };

      runRaw("rm -f /data/local/tmp/keybox.import");
      for (let i = 0; i < encoded.length; i += 98304) {
        runRaw(`printf '%s' '${encoded.slice(i, i + 98304)}' >> /data/local/tmp/keybox.import`);
      }
      const result = parseJSON(
        runRaw(`sh ${BIN}/update_keybox.sh import /data/local/tmp/keybox.import`),
        { ok: false, error: t("noResponse") }
      );

      if (!result.ok) {
        ksu.toast && ksu.toast(t("importFailed", result.error || ""));
        return;
      }

      // Import succeeded. Refreshing status is a separate operation and must
      // never turn a successful import into a reported import failure.
      ksu.toast && ksu.toast(result.message || t("imported"));
      try {
        loadStatus();
      } catch (statusError) {
        console.error("Keybox imported, but status refresh failed:", statusError);
      }
    } catch (e) {
      console.error("Keybox import failed:", e);
      ksu.toast && ksu.toast(t("importFailed", e && e.message ? e.message : String(e)));
    } finally {
      fileInput.value = "";
    }
  };
  reader.readAsArrayBuffer(file);
};

document.getElementById("lang-toggle").onclick = () => setLanguage(currentLang === "en" ? "ru" : "en");
loadLanguage();
initApps();
loadStatus();
