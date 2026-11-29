const API_URL = "/cgi-bin/api.sh";

// --- Tema Terang & Gelap ---
function applyTheme(theme) {
  document.documentElement.setAttribute("data-theme", theme);
  localStorage.setItem("modem_theme", theme);
  const btn = document.getElementById("themeBtn");
  if (btn) btn.textContent = theme === "dark" ? "☀️ Terang" : "🌙 Gelap";
}

function toggleTheme() {
  const current = localStorage.getItem("modem_theme") || "dark";
  applyTheme(current === "dark" ? "light" : "dark");
}

applyTheme(localStorage.getItem("modem_theme") || "dark");

// --- Utilitas UI ---
function showToast(msg) {
  const t = document.getElementById("toast");
  t.textContent = msg;
  t.style.display = "block";
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => { t.style.display = "none"; }, 3200);
}

function switchTab(btn, tabId) {
  document.querySelectorAll(".nav-item").forEach(el => el.classList.remove("active"));
  document.querySelectorAll(".tab-panel").forEach(el => el.classList.add("hidden"));
  btn.classList.add("active");
  document.getElementById(tabId).classList.remove("hidden");
}

async function apiRequest(params, customUser = null, customPass = null) {
  const u = customUser !== null ? customUser : (sessionStorage.getItem("m_user") || "");
  const p = customPass !== null ? customPass : (sessionStorage.getItem("m_pass") || "");
  const query = new URLSearchParams({ ...params, user: u, pass: p });
  const res = await fetch(`${API_URL}?${query.toString()}`);
  return await res.json();
}

// --- Autentikasi ---
async function doLogin() {
  const u = document.getElementById("loginUser").value.trim();
  const p = document.getElementById("loginPass").value.trim();
  try {
    const res = await apiRequest({ action: "login" }, u, p);
    if (res.status === "ok") {
      sessionStorage.setItem("m_user", u);
      sessionStorage.setItem("m_pass", p);
      openDashboard();
    } else {
      showToast(res.msg);
    }
  } catch (err) {
    showToast("Gagal terhubung ke CGI server.");
  }
}

function logout() {
  sessionStorage.clear();
  location.reload();
}

async function openDashboard() {
  document.getElementById("loginView").classList.add("hidden");
  document.getElementById("mainView").classList.remove("hidden");
  document.getElementById("logoutBtn").classList.remove("hidden");
  await loadDeviceInfo();
}

async function updateAuth() {
  const newUser = document.getElementById("newWebUser").value.trim();
  const newPass = document.getElementById("newWebPass").value.trim();
  if (!newUser || !newPass) {
    showToast("Username dan password baru wajib diisi.");
    return;
  }
  const res = await apiRequest({ action: "change_auth", new_user: newUser, new_pass: newPass });
  showToast(res.msg);
  if (res.status === "ok") {
    sessionStorage.setItem("m_user", newUser);
    sessionStorage.setItem("m_pass", newPass);
    document.getElementById("newWebUser").value = "";
    document.getElementById("newWebPass").value = "";
  }
}

// --- Tab 1: Informasi Perangkat & Klien ---
async function loadDeviceInfo() {
  try {
    const data = await apiRequest({ action: "device_info" });
    if (data.status !== "ok") return;

    document.getElementById("headerDevice").textContent = `${data.model} • Android ${data.android}`;
    document.getElementById("devModel").textContent = data.model;
    document.getElementById("devPlatform").textContent = `${data.platform} (Android ${data.android})`;
    document.getElementById("devBattery").textContent = `${data.battery}% (${data.temp}°C)`;
    document.getElementById("devIps").textContent = data.ips;

    // Sinkronkan form hotspot dari config.env
    document.getElementById("hsSsid").value = data.hs_ssid || "";
    document.getElementById("hsPass").value = data.hs_pass || "";
    const radio = document.querySelector(`input[name="hsBand"][value="${data.hs_band || "2"}"]`);
    if (radio) radio.checked = true;

    // Render daftar klien terhubung
    const listEl = document.getElementById("clientList");
    const clients = data.clients || [];
    document.getElementById("clientCount").textContent = clients.length;

    if (clients.length === 0) {
      listEl.innerHTML = `<p class="hint">Belum ada perangkat klien yang terhubung.</p>`;
    } else {
      listEl.innerHTML = clients.map(c => `
        <div class="client-row">
          <div>
            <div class="c-name">${c.hostname}</div>
            <div class="c-meta">IP: ${c.ip} • MAC: ${c.mac}</div>
          </div>
          <span class="badge">${c.iface}</span>
        </div>
      `).join("");
    }
  } catch (err) {
    showToast("Gagal memuat informasi perangkat.");
  }
}

// --- Tab 2: Hotspot ---
async function toggleHotspot(state) {
  const res = await apiRequest({ action: "hotspot_toggle", val: state });
  showToast(res.msg);
  setTimeout(loadDeviceInfo, 1500);
}

async function saveHotspotConfig() {
  const ssid = document.getElementById("hsSsid").value.trim();
  const hspass = document.getElementById("hsPass").value.trim();
  const band = document.querySelector('input[name="hsBand"]:checked')?.value || "2";

  const res = await apiRequest({
    action: "hotspot_config",
    ssid: ssid,
    hspass: hspass,
    band: band
  });
  showToast(res.msg);
  setTimeout(loadDeviceInfo, 2000);
}

// --- Tab 3: Jaringan & Qualcomm Band ---
async function applyNetworkMode() {
  const mode = document.getElementById("netMode").value;
  const res = await apiRequest({ action: "network_mode", val: mode });
  showToast(res.msg);
}

function toggleBandChip(btn) {
  btn.classList.toggle("selected");
}

async function applyQualcommBands() {
  const selected = Array.from(document.querySelectorAll(".qc-band-btn.selected"))
    .map(b => b.getAttribute("data-band"));

  if (selected.length === 0) {
    showToast("Pilih minimal satu band LTE terlebih dahulu.");
    return;
  }

  const res = await apiRequest({ action: "band_qualcomm", val: selected.join(",") });
  showToast(res.msg);
}

async function resetAllBands() {
  document.querySelectorAll(".qc-band-btn").forEach(b => b.classList.remove("selected"));
  const res = await apiRequest({ action: "band_qualcomm", val: "ALL" });
  showToast(res.msg);
}

// Auto-restore sesi jika belum menutup tab
if (sessionStorage.getItem("m_user")) {
  openDashboard();
}
