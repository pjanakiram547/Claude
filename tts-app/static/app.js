// Bhasha Vani front end. Two engines:
//  - "server": POST /api/tts -> MP3 (gTTS), playable and downloadable
//  - "browser": Web Speech API, uses voices installed on the device (works offline)
const $ = (id) => document.getElementById(id);
const els = Object.fromEntries(["lang","engine","text","detected","count","accent","devanagari","slow",
  "voice","rate","pitch","speak","stop","download","sample","clear","player","video","status","langlist","format"].map(i => [i, $(i)]));

let LANGS = [], MAX = 5000, audioUrl = null, detectTimer = null;
const nameOf = (c) => (LANGS.find(l => l.code === c) || {}).name || c;

function status(msg, isError = false) {
  els.status.textContent = msg;
  els.status.classList.toggle("error", isError);
}

async function init() {
  const res = await fetch("/api/languages");
  const data = await res.json();
  LANGS = data.languages; MAX = data.maxChars;
  els.text.maxLength = MAX;
  for (const l of LANGS) {
    els.lang.add(new Option(`${l.name} – ${l.native}`, l.code));
    const li = document.createElement("li");
    li.innerHTML = `<b>${l.native}</b> ${l.name}`;
    li.title = "Insert a sample sentence";
    li.onclick = () => { els.lang.value = l.code; insertSample(); };
    els.langlist.append(li);
  }
  for (const a of data.accents) els.accent.add(new Option(a.name, a.tld));
  if (!data.formats.includes("mp4")) els.format.querySelector("[value=mp4]").remove();
  try { const saved = JSON.parse(localStorage.getItem("bv-prefs") || "{}");
    for (const k of ["lang","engine","accent","devanagari","format"]) if (saved[k]) els[k].value = saved[k];
  } catch {}
  els.lang.value ||= "auto";
  syncEngine(); loadVoices(); updateCount();
}

function savePrefs() {
  try { localStorage.setItem("bv-prefs", JSON.stringify(
    Object.fromEntries(["lang","engine","accent","devanagari","format"].map(k => [k, els[k].value])))); } catch {}
}

function insertSample() {
  const code = els.lang.value === "auto" ? "te" : els.lang.value;
  const l = LANGS.find(x => x.code === code);
  els.text.value = els.lang.value === "auto"
    ? "నమస్కారం! Welcome to Hyderabad. ఈ రోజు వాతావరణం చాలా బాగుంది."
    : l.sample;
  updateCount();
}

function updateCount() {
  els.count.textContent = `${els.text.value.length} / ${MAX}`;
  clearTimeout(detectTimer);
  detectTimer = setTimeout(showDetected, 300);
}

async function showDetected() {
  const text = els.text.value.trim();
  if (!text || els.lang.value !== "auto") { els.detected.textContent = ""; return; }
  const segs = await getSegments(text);
  const langs = [...new Set(segs.map(s => s.lang))].map(nameOf);
  els.detected.textContent = langs.length ? `Detected: ${langs.join(" + ")}` : "";
}

async function getSegments(text) {
  if (els.lang.value !== "auto") return [{ lang: els.lang.value, text }];
  const res = await fetch("/api/detect", { method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ text, devanagari: els.devanagari.value }) });
  return (await res.json()).segments;
}

function syncEngine() {
  const browser = els.engine.value === "browser";
  document.querySelectorAll(".browser-only").forEach(e => e.classList.toggle("hidden", !browser));
  els.slow.closest("label").classList.toggle("hidden", browser);
  document.querySelectorAll(".server-only").forEach(e => e.classList.toggle("hidden", browser));
  if (browser && !("speechSynthesis" in window)) status("This browser has no speech support. Use the Online voice engine.", true);
}

// ---------- Browser engine ----------
const BCP47 = { en: "en-IN", te: "te-IN", hi: "hi-IN", ta: "ta-IN", kn: "kn-IN", ml: "ml-IN",
  bn: "bn-IN", mr: "mr-IN", gu: "gu-IN", pa: "pa-IN", ur: "ur-IN", ne: "ne-NP" };

function voices() { return "speechSynthesis" in window ? speechSynthesis.getVoices() : []; }

function loadVoices() {
  const list = voices(), keep = els.voice.value;
  els.voice.innerHTML = "";
  els.voice.add(new Option("Auto – best voice per language", ""));
  const codes = Object.keys(BCP47);
  list.filter(v => codes.includes(v.lang.slice(0, 2).toLowerCase()))
      .sort((a, b) => a.lang.localeCompare(b.lang))
      .forEach(v => els.voice.add(new Option(`${v.name} (${v.lang})`, v.voiceURI)));
  els.voice.value = keep;
}
if ("speechSynthesis" in window) speechSynthesis.onvoiceschanged = loadVoices;

function bestVoice(lang) {
  const list = voices(), want = BCP47[lang];
  return list.find(v => v.lang.replace("_", "-") === want)
      || list.find(v => v.lang.toLowerCase().startsWith(lang));
}

async function speakBrowser(text) {
  const segs = await getSegments(text);
  const chosen = voices().find(v => v.voiceURI === els.voice.value);
  const missing = new Set();
  speechSynthesis.cancel();
  segs.forEach((s, i) => {
    const u = new SpeechSynthesisUtterance(s.text);
    u.lang = BCP47[s.lang] || s.lang;
    const v = (chosen && chosen.lang.slice(0, 2) === s.lang) ? chosen : bestVoice(s.lang);
    if (v) u.voice = v; else missing.add(nameOf(s.lang));
    u.rate = +els.rate.value; u.pitch = +els.pitch.value;
    if (i === segs.length - 1) u.onend = () => status("Done.");
    u.onerror = (e) => e.error !== "interrupted" && e.error !== "canceled" && status(`Speech error: ${e.error}`, true);
    speechSynthesis.speak(u);
  });
  status(missing.size
    ? `Speaking… No ${[...missing].join(", ")} voice is installed on this device; switch to the Online voice engine for those.`
    : "Speaking…", missing.size > 0);
}

// ---------- MP4 slide ----------
// Drawn in the browser so Telugu and other Indic scripts get proper shaping
// from the page's Noto web fonts. The server muxes it with the audio.
const FONT_STACK = getComputedStyle(document.body).fontFamily;

function wrapLines(ctx, text, maxWidth) {
  const lines = [];
  for (const para of text.split(/\n+/)) {
    let line = "";
    for (const word of para.split(/\s+/).filter(Boolean)) {
      const test = line ? line + " " + word : word;
      if (ctx.measureText(test).width > maxWidth && line) { lines.push(line); line = word; }
      else line = test;
    }
    if (line) lines.push(line);
  }
  return lines;
}

async function renderSlide(text, langs) {
  const W = 1280, H = 720, PAD = 80;
  await document.fonts.load(`40px ${FONT_STACK}`, text).catch(() => {});
  const c = document.createElement("canvas"); c.width = W; c.height = H;
  const ctx = c.getContext("2d");
  const g = ctx.createLinearGradient(0, 0, W, H);
  g.addColorStop(0, "#1d1f23"); g.addColorStop(1, "#3a2416");
  ctx.fillStyle = g; ctx.fillRect(0, 0, W, H);
  ctx.fillStyle = "#fb923c"; ctx.fillRect(PAD, PAD - 20, 80, 6);
  ctx.font = `600 26px ${FONT_STACK}`;
  ctx.fillText(langs.map(nameOf).join(" + "), PAD, PAD + 30);

  const rtl = langs.length === 1 && langs[0] === "ur";
  ctx.direction = rtl ? "rtl" : "ltr"; ctx.textAlign = rtl ? "right" : "left";
  const top = PAD + 80, bottom = H - PAD, maxW = W - PAD * 2;
  let size = 60, lines, lh;
  for (; size >= 22; size -= 2) {
    ctx.font = `${size}px ${FONT_STACK}`; lh = size * 1.6;
    lines = wrapLines(ctx, text, maxW);
    if (lines.length * lh <= bottom - top) break;
  }
  const maxLines = Math.floor((bottom - top) / lh);
  if (lines.length > maxLines) { lines = lines.slice(0, maxLines); lines[maxLines - 1] += " …"; }
  ctx.fillStyle = "#f6f4ef";
  lines.forEach((l, i) => ctx.fillText(l, rtl ? W - PAD : PAD, top + size + i * lh));
  ctx.font = `20px ${FONT_STACK}`; ctx.fillStyle = "#a3a8ae"; ctx.textAlign = "right"; ctx.direction = "ltr";
  ctx.fillText("Bhasha Vani · భాషా వాణి", W - PAD, H - 40);
  return c.toDataURL("image/jpeg", 0.9);
}

// ---------- Server engine ----------
async function speakServer(text) {
  els.speak.disabled = true;
  const fmt = els.format.value;
  status(fmt === "mp4" ? "Generating speech and video…" : "Generating speech…");
  try {
    let image;
    if (fmt === "mp4") {
      const langs = [...new Set((await getSegments(text)).map(s => s.lang))];
      image = await renderSlide(text, langs.length ? langs : [els.lang.value]);
    }
    const res = await fetch("/api/tts", { method: "POST", headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ text, lang: els.lang.value, slow: els.slow.checked, format: fmt, image,
        accent: els.accent.value, devanagari: els.devanagari.value }) });
    if (!res.ok) throw new Error((await res.json().catch(() => ({}))).error || res.statusText);
    const blob = await res.blob();
    if (audioUrl) URL.revokeObjectURL(audioUrl);
    audioUrl = URL.createObjectURL(blob);
    const name = (res.headers.get("Content-Disposition") || "").match(/filename="?([^";]+)/)?.[1] || `speech.${fmt}`;
    const [show, hide] = fmt === "mp4" ? [els.video, els.player] : [els.player, els.video];
    hide.pause(); hide.removeAttribute("src"); hide.hidden = true;
    show.src = audioUrl; show.hidden = false;
    els.download.href = audioUrl; els.download.download = name; els.download.hidden = false;
    els.download.textContent = `⬇ Download ${fmt.toUpperCase()}`;
    await show.play().catch(() => {});
    status(`Ready. Play it here or download the ${fmt.toUpperCase()}.`);
  } catch (e) {
    status(e.message, true);
  } finally {
    els.speak.disabled = false;
  }
}

// ---------- Wiring ----------
els.speak.onclick = () => {
  const text = els.text.value.trim();
  if (!text) return status("Please enter some text.", true);
  els.engine.value === "browser" ? speakBrowser(text) : speakServer(text);
};
els.stop.onclick = () => { if ("speechSynthesis" in window) speechSynthesis.cancel(); els.player.pause(); els.video.pause(); status("Stopped."); };
els.sample.onclick = insertSample;
els.clear.onclick = () => { els.text.value = ""; updateCount(); status(""); };
els.text.oninput = updateCount;
els.text.onkeydown = (e) => { if ((e.ctrlKey || e.metaKey) && e.key === "Enter") els.speak.click(); };
els.engine.onchange = () => { syncEngine(); savePrefs(); };
els.lang.onchange = () => { savePrefs(); showDetected(); };
els.devanagari.onchange = () => { savePrefs(); showDetected(); };
els.accent.onchange = savePrefs;
els.format.onchange = savePrefs;

init().catch(e => status(`Could not load languages: ${e.message}`, true));
