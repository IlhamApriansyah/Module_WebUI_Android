const API_URL = "/cgi-bin/api.sh";
const SESSION_TIMEOUT_MS = 5 * 60 * 1000; // 5 menit

// ==================== TEMA ====================
function applyTheme(theme) {
  document.documentElement.setAttribute("data-theme", theme);
  localStorage.setItem("modem_theme", theme);
  const btn = document.getElementById("themeBtn");
  if (btn) btn.textContent = theme === "dark" ? "Terang" : "Gelap";
}
function toggleTheme() {
  const current = localStorage.getItem("modem_theme") || "dark";
  applyTheme(current === "dark" ? "light" : "dark");
}
applyTheme(localStorage.getItem("modem_theme") || "dark");

// ==================== SESI (5 MENIT IDLE) ====================
function touchSession() {
  if (localStorage.getItem("m_user")) {
    localStorage.setItem("m_last_activity", String(Date.now()));
  }
}
function isSessionValid() {
  if (!localStorage.getItem("m_user")) return false;
  const last = parseInt(localStorage.getItem("m_last_activity") || "0", 10);
  if (!last) return false;
  return (Date.now() - last) < SESSION_TIMEOUT_MS;
}

let _sessionTimer = null;
function startSessionWatch() {
  if (_sessionTimer) return;
  _sessionTimer = setInterval(() => {
    if (!localStorage.getItem("m_user")) return;
    if (!isSessionValid()) {
      doLogout("Sesi berakhir karena tidak ada aktivitas 5 menit.");
    }
  }, 20000);
}
function stopSessionWatch() {
  if (_sessionTimer) { clearInterval(_sessionTimer); _sessionTimer = null; }
}

["click", "keydown", "touchstart"].forEach(ev => {
  document.addEventListener(ev, () => {
    if (localStorage.getItem("m_user")) touchSession();
  }, { passive: true });
});

// ==================== UTILITAS ====================
function showToast(msg) {
  const t = document.getElementById("toast");
  if (!t) return;
  t.textContent = msg;
  t.style.display = "block";
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => { t.style.display = "none"; }, 3200);
}

function escapeHtml(s) {
  return String(s ?? "").replace(/[&<>"']/g, ch => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  })[ch]);
}

function switchTab(btn, tabId) {
  document.querySelectorAll(".nav-item").forEach(el => el.classList.remove("active"));
  document.querySelectorAll(".tab-panel").forEach(el => el.classList.add("hidden"));
  btn.classList.add("active");
  document.getElementById(tabId).classList.remove("hidden");
  touchSession();
}

async function apiRequest(params, customUser = null, customPass = null) {
  const u = customUser !== null ? customUser : (localStorage.getItem("m_user") || "");
  const p = customPass !== null ? customPass : (localStorage.getItem("m_pass") || "");
  const query = new URLSearchParams({ ...params, user: u, pass: p });
  const res = await fetch(`${API_URL}?${query.toString()}`, { cache: "no-store" });
  return await res.json();
}

// ==================== AUTH ====================
async function doLogin() {
  const p = document.getElementById("loginPass").value.trim();
  if (!p) { showToast("Password wajib diisi"); return; }
  try {
    const res = await apiRequest({ action: "login" }, "", p);
    if (res.status === "ok") {
      localStorage.setItem("m_user", res.user || "default");
      localStorage.setItem("m_pass", p);
      localStorage.setItem("m_last_activity", String(Date.now()));
      document.getElementById("loginPass").value = "";
      openDashboard();
    } else {
      showToast(res.msg || "Password salah");
    }
  } catch (err) {
    showToast("Gagal terhubung ke CGI server.");
  }
}

function doLogout(msg) {
  stopSessionWatch();
  stopStatsPoll();
  localStorage.removeItem("m_user");
  localStorage.removeItem("m_pass");
  localStorage.removeItem("m_last_activity");
  if (msg) showToast(msg);
  setTimeout(() => location.reload(), 1200);
}

function logout() {
  doLogout("Anda telah keluar.");
}

function updateGreeting() {
  const u = localStorage.getItem("m_user");
  const el = document.getElementById("welcomeUser");
  const wrap = document.getElementById("welcomeText");
  if (u && el && wrap) {
    el.textContent = u;
    wrap.classList.remove("hidden");
  } else if (wrap) {
    wrap.classList.add("hidden");
  }
}

async function openDashboard() {
  document.getElementById("loginView").classList.add("hidden");
  document.getElementById("mainView").classList.remove("hidden");
  document.getElementById("logoutBtn").classList.remove("hidden");
  updateGreeting();
  await loadDeviceInfo();
  startStatsPoll();
  startSessionWatch();
}

async function updateAuth() {
  const newUser = document.getElementById("newWebUser").value.trim();
  const newPass = document.getElementById("newWebPass").value.trim();
  if (!newPass) { showToast("Password baru wajib diisi."); return; }
  const params = { action: "change_auth", new_pass: newPass };
  if (newUser) params.new_user = newUser;
  const res = await apiRequest(params);
  showToast(res.msg);
  if (res.status === "ok") {
    if (res.user) localStorage.setItem("m_user", res.user);
    localStorage.setItem("m_pass", newPass);
    document.getElementById("newWebUser").value = "";
    document.getElementById("newWebPass").value = "";
    updateGreeting();
  }
}

// ==================== RENDER ====================
function renderDeviceInfo(data) {
  const set = (id, val) => { const el = document.getElementById(id); if (el) el.textContent = val; };
  set("headerDevice", `${data.model} • Android ${data.android}`);
  set("devModel", data.model || "-");
  set("devPlatform", `${data.platform} (Android ${data.android})`);
  set("devIps", data.ips || "-");

  const ssid = document.getElementById("hsSsid");
  const pass = document.getElementById("hsPass");
  if (ssid) ssid.value = data.hs_ssid || "";
  if (pass) pass.value = data.hs_pass || "";
  const radio = document.querySelector(`input[name="hsBand"][value="${data.hs_band || "2"}"]`);
  if (radio) radio.checked = true;
}

function setBar(el, pct, cls) {
  if (!el) return;
  pct = Math.max(0, Math.min(100, Number(pct) || 0));
  el.style.width = pct + "%";
  el.className = "progress-fill " + (cls || "ok");
}

function renderStats(data) {
  const $ = id => document.getElementById(id);

  // Baterai
  const bat = parseInt(data.battery, 10);
  const batV = $("batVal");
  if (batV) batV.textContent = (!isNaN(bat) && bat >= 0) ? bat + "%" : "-";
  setBar($("batBar"), !isNaN(bat) && bat >= 0 ? bat : 0,
    bat < 20 ? "danger" : bat < 40 ? "warn" : "ok");

  // Suhu
  const temp = parseFloat(data.temp);
  const tv = $("tempVal");
  if (tv) tv.textContent = (!isNaN(temp) && data.temp !== "-") ? temp.toFixed(1) + "°C" : "-";
  const tempPct = isNaN(temp) ? 0 : (temp / 80) * 100;
  setBar($("tempBar"), tempPct, temp > 50 ? "danger" : temp > 40 ? "warn" : "ok");

  // CPU
  const cm = $("cpuModel");
  if (cm) cm.textContent = data.cpu_model || "-";
  const cpuPct = parseInt(data.cpu_usage, 10) || 0;
  const cv = $("cpuVal");
  if (cv) cv.textContent = cpuPct + "%";
  setBar($("cpuBar"), cpuPct, cpuPct > 80 ? "danger" : cpuPct > 50 ? "warn" : "ok");

  // RAM
  const ramPct = parseInt(data.ram_percent, 10) || 0;
  const rv = $("ramVal");
  if (rv) rv.textContent = `${data.ram_used || "-"} / ${data.ram_total || "-"} (${ramPct}%)`;
  setBar($("ramBar"), ramPct, ramPct > 85 ? "danger" : ramPct > 65 ? "warn" : "ok");

  // Storage
  const storPct = parseInt(data.storage_percent, 10) || 0;
  const sv = $("storVal");
  if (sv) sv.textContent = `${data.storage_used || "-"} / ${data.storage_total || "-"} (${storPct}%)`;
  setBar($("storBar"), storPct, storPct > 90 ? "danger" : storPct > 75 ? "warn" : "ok");
}

let _lastClientsJSON = "";
function renderClients(clients) {
  const json = JSON.stringify(clients);
  if (json === _lastClientsJSON) return;
  _lastClientsJSON = json;

  const listEl = document.getElementById("clientList");
  const cntEl = document.getElementById("clientCount");
  if (cntEl) cntEl.textContent = clients.length;
  if (!listEl) return;

  if (clients.length === 0) {
    listEl.innerHTML = `<p class="hint">Belum ada perangkat klien yang terhubung.</p>`;
    return;
  }
  listEl.innerHTML = clients.map(c => {
    const cls = c.hostname_is_mac ? "c-name c-name-mac" : "c-name";
    return `
      <div class="client-row">
        <div>
          <div class="${cls}">${escapeHtml(c.hostname)}</div>
          <div class="c-meta">IP: ${escapeHtml(c.ip)} • MAC: ${escapeHtml(c.mac)}</div>
        </div>
        <span class="badge">${escapeHtml(c.iface)}</span>
      </div>
    `;
  }).join("");
}

async function loadDeviceInfo() {
  try {
    const data = await apiRequest({ action: "device_info" });
    if (data.status !== "ok") {
      showToast(data.msg || "Gagal memuat info perangkat");
      if (data.msg && /sesi/i.test(data.msg)) doLogout(data.msg);
      return;
    }
    renderDeviceInfo(data);
    renderStats(data);
    renderClients(data.clients || []);
  } catch (err) {
    showToast("Gagal memuat informasi perangkat.");
  }
}

// ==================== POLLING (5s) ====================
let _statsTimer = null;
let _statsBusy = false;
async function refreshLive() {
  if (_statsBusy) return;
  if (document.getElementById("mainView").classList.contains("hidden")) return;
  _statsBusy = true;
  try {
    const data = await apiRequest({ action: "device_info" });
    if (data.status === "ok") {
      renderStats(data);
      renderClients(data.clients || []);
      const h = document.getElementById("headerDevice");
      if (h) h.textContent = `${data.model} • Android ${data.android}`;
    } else if (data.msg && /sesi/i.test(data.msg)) {
      doLogout(data.msg);
    }
  } catch (e) {}
  _statsBusy = false;
}
function startStatsPoll() {
  if (_statsTimer) return;
  _statsTimer = setInterval(refreshLive, 5000);
}
function stopStatsPoll() {
  if (_statsTimer) { clearInterval(_statsTimer); _statsTimer = null; }
}
document.addEventListener("visibilitychange", () => {
  if (!localStorage.getItem("m_user")) return;
  if (document.hidden) stopStatsPoll();
  else startStatsPoll();
});

// ==================== HOTSPOT ====================
async function toggleHotspot(state) {
  touchSession();
  const res = await apiRequest({ action: "hotspot_toggle", val: state });
  showToast(res.msg);
  setTimeout(loadDeviceInfo, 1500);
}
async function saveHotspotConfig() {
  touchSession();
  const ssid = document.getElementById("hsSsid").value.trim();
  const hspass = document.getElementById("hsPass").value.trim();
  const band = document.querySelector('input[name="hsBand"]:checked')?.value || "2";
  const res = await apiRequest({ action: "hotspot_config", ssid, hspass, band });
  showToast(res.msg);
  setTimeout(loadDeviceInfo, 2000);
}

// ==================== JARINGAN ====================
async function applyNetworkMode() {
  touchSession();
  const mode = document.getElementById("netMode").value;
  const res = await apiRequest({ action: "network_mode", val: mode });
  showToast(res.msg);
}
function toggleBandChip(btn) { btn.classList.toggle("selected"); touchSession(); }
async function applyQualcommBands() {
  touchSession();
  const selected = Array.from(document.querySelectorAll(".qc-band-btn.selected"))
    .map(b => b.getAttribute("data-band"));
  if (selected.length === 0) { showToast("Pilih minimal satu band LTE."); return; }
  const res = await apiRequest({ action: "band_qualcomm", val: selected.join(",") });
  showToast(res.msg);
}
async function resetAllBands() {
  touchSession();
  document.querySelectorAll(".qc-band-btn").forEach(b => b.classList.remove("selected"));
  const res = await apiRequest({ action: "band_qualcomm", val: "ALL" });
  showToast(res.msg);
}

// ==================== STARTUP ====================
if (isSessionValid()) {
  openDashboard();
} else {
  // Bersihkan sesi basi
  if (localStorage.getItem("m_user")) {
    localStorage.removeItem("m_user");
    localStorage.removeItem("m_pass");
    localStorage.removeItem("m_last_activity");
  }
  document.getElementById("loginView").classList.remove("hidden");
  document.getElementById("mainView").classList.add("hidden");
}