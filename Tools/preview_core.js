/* FieldCam browser design preview. This is a self-contained mock driven by real
   FieldCamCore artifacts. It does not contain or replace the native iOS code. */

var ICONS = {
  camera: '<path d="M3 9.2A2.2 2.2 0 0 1 5.2 7h2.1l1.5-2.2h6.4L16.7 7h2.1A2.2 2.2 0 0 1 21 9.2v8.6a2.2 2.2 0 0 1-2.2 2.2H5.2A2.2 2.2 0 0 1 3 17.8V9.2Z"/><circle cx="12" cy="13.3" r="3.4"/>',
  image: '<rect x="3" y="3" width="18" height="18" rx="2.5"/><circle cx="8.6" cy="8.6" r="1.5"/><path d="m21 15-5-5L5 21"/>',
  video: '<rect x="3" y="6" width="12" height="12" rx="2.5"/><path d="m15 10 6-3v10l-6-3"/>',
  sliders: '<path d="M4 7h9M18 7h2M4 17h2M10 17h10M4 12h4M13 12h7"/><circle cx="15.5" cy="7" r="2"/><circle cx="8" cy="17" r="2"/><circle cx="10.5" cy="12" r="2"/>',
  mapPin: '<path d="M12 21s7-5.6 7-11.2A7 7 0 1 0 5 9.8C5 15.4 12 21 12 21Z"/><circle cx="12" cy="9.8" r="2.6"/>',
  compass: '<circle cx="12" cy="12" r="9"/><path d="m15.5 8.5-2.1 5.2-4.9 1.8 2.1-5.2 4.9-1.8Z"/>',
  activity: '<path d="M3 12h4l2.5-7 5 14 2.5-7h4"/>',
  folder: '<path d="M3 6.5A1.5 1.5 0 0 1 4.5 5H9l2 2h8.5A1.5 1.5 0 0 1 21 8.5v9a1.5 1.5 0 0 1-1.5 1.5h-15A1.5 1.5 0 0 1 3 17.5v-11Z"/>',
  flash: '<path d="M13 2 4.5 13.5H11L10 22l8.5-11.5H12L13 2Z"/>',
  flashOff: '<path d="M13 2 4.5 13.5H11L10 22l8.5-11.5H12L13 2Z"/><path d="M4 4l16 16"/>',
  timer: '<circle cx="12" cy="14" r="7.5"/><path d="M12 10v4l2.5 2M9 2h6"/>',
  sun: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>',
  refresh: '<path d="M20 11a8 8 0 0 0-14.3-4.7L4 8M4 4v4h4M4 13a8 8 0 0 0 14.3 4.7L20 16M20 20v-4h-4"/>',
  chevronLeft: '<path d="m15 5-7 7 7 7"/>',
  chevronRight: '<path d="m9 5 7 7-7 7"/>',
  download: '<path d="M12 3v12m0 0 4.5-4.5M12 15l-4.5-4.5M4 20h16"/>',
  upload: '<path d="M12 16V4m0 0L7.5 8.5M12 4l4.5 4.5M4 20h16"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6.5 7l1 12.5h9l1-12.5M10 11v5M14 11v5"/>',
  pencil: '<path d="M4 20h4L19.5 8.5l-4-4L4 16v4ZM13.5 6.5l4 4"/>',
  search: '<circle cx="11" cy="11" r="7"/><path d="m20 20-3.8-3.8"/>',
  box: '<path d="m12 3 9 4.5v9L12 21l-9-4.5v-9L12 3Z"/><path d="m3.3 7.7 8.7 4.5 8.7-4.5M12 12.2V21"/>',
  check: '<path d="m4.5 12.5 5 5 10-11"/>',
  x: '<path d="M5 5l14 14M19 5 5 19"/>',
  plus: '<path d="M12 5v14M5 12h14"/>',
  minus: '<path d="M5 12h14"/>',
  dice: '<rect x="3" y="3" width="18" height="18" rx="4"/><circle cx="8" cy="8" r="1.2" fill="currentColor" stroke="none"/><circle cx="16" cy="16" r="1.2" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.2" fill="currentColor" stroke="none"/>',
  sparkles: '<path d="m12 3 1.6 5.4L19 10l-5.4 1.6L12 17l-1.6-5.4L5 10l5.4-1.6L12 3ZM19 16l.7 2.3L22 19l-2.3.7L19 22l-.7-2.3L16 19l2.3-.7L19 16Z"/>',
  crosshair: '<path d="m3 11 18-8-8 18-2-8-8-2Z"/>',
  speedometer: '<path d="M4 17a8 8 0 1 1 16 0"/><path d="m12 13 4-4"/><circle cx="12" cy="13" r="1.3" fill="currentColor" stroke="none"/>',
  ruler: '<path d="m3 17 14-14 4 4L7 21l-4-4Z"/><path d="m7 13 2 2M10 10l2 2M13 7l2 2"/>',
  clock: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  info: '<circle cx="12" cy="12" r="9"/><path d="M12 11v5M12 8h.01"/>',
  grid: '<rect x="3" y="3" width="18" height="18" rx="2"/><path d="M9 3v18M15 3v18M3 9h18M3 15h18"/>',
  mic: '<rect x="9" y="3" width="6" height="11" rx="3"/><path d="M5 11a7 7 0 0 0 14 0M12 18v3M8.5 21h7"/>',
  disk: '<rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 5v5h10V5M7 19v-5h10v5"/>',
  lock: '<rect x="5" y="11" width="14" height="10" rx="2"/><path d="M8 11V8a4 4 0 0 1 8 0v3"/>',
  doc: '<path d="M6 3h8l4 4v14H6V3Z"/><path d="M14 3v4h4M9 12h6M9 16h6"/>',
  waveform: '<path d="M3 12h3l2-7 4 14 2.5-7H21"/>',
  mountain: '<path d="m3 19 6-11 4 6 2-3 6 8H3Z"/>',
  play: '<path d="M8 5v14l11-7L8 5Z" fill="currentColor" stroke="none"/>',
  ellipsis: '<circle cx="5" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="12" cy="12" r="1.4" fill="currentColor" stroke="none"/><circle cx="19" cy="12" r="1.4" fill="currentColor" stroke="none"/>',
  share: '<path d="M12 15V3m0 0L7.5 7.5M12 3l4.5 4.5M5 12v7a1.5 1.5 0 0 0 1.5 1.5h11A1.5 1.5 0 0 0 19 19v-7"/>',
  calendar: '<rect x="3" y="5" width="18" height="16" rx="2.5"/><path d="M8 3v4M16 3v4M3 10h18"/>',
  seal: '<path d="M12 2.5 14.7 5l3.6-.3.9 3.5 3 2-1.2 3.4 1.2 3.4-3 2-.9 3.5-3.6-.3L12 21.5 9.3 19l-3.6.3-.9-3.5-3-2L3 10.2 1.8 6.8l3-2L5.7 1.3 9.3 1.6 12 2.5Z"/><path d="m8.5 11.8 2.5 2.5 4.5-5"/>',
  expand: '<path d="M14 4h6v6M20 4l-7 7M10 20H4v-6M4 20l7-7"/>',
  navigation: '<path d="m3 11 18-8-8 18-2-8-8-2Z"/>',
  pause: '<rect x="6" y="4" width="4" height="16" rx="1.2"/><rect x="14" y="4" width="4" height="16" rx="1.2"/>',
  car: '<path d="M4 16v-4l2-5h12l2 5v4M4 16h16M7 16v2M17 16v2"/><circle cx="7.5" cy="16" r="1.5"/><circle cx="16.5" cy="16" r="1.5"/>',
  eye: '<path d="M2 12s4-7 10-7 10 7 10 7-4 7-10 7S2 12 2 12Z"/><circle cx="12" cy="12" r="3"/>',
  app: '<rect x="4" y="2.5" width="16" height="19" rx="3.5"/><path d="M9 7h6M9 11h6M9 15h3"/>',
  phone: '<rect x="6.5" y="2" width="11" height="20" rx="3"/><path d="M10.5 18.5h3"/>',
  circle: '<circle cx="12" cy="12" r="9"/>'
};

function icon(name, cls) {
  var c = cls ? ' class="' + cls + '"' : '';
  return '<svg' + c + ' viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">' + (ICONS[name] || ICONS.circle) + '</svg>';
}

function $(id) { return document.getElementById(id); }
function esc(value) {
  return String(value == null ? '' : value).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}
function clamp(value, low, high) { return Math.max(low, Math.min(high, value)); }
function pad2(value) { return value < 10 ? '0' + value : '' + value; }
var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
function dateObj(iso) { var d = new Date(iso); return isNaN(d.getTime()) ? null : d; }
function fmtDate(iso) {
  var d = dateObj(iso); if (!d) return '—';
  return MONTHS[d.getUTCMonth()] + ' ' + d.getUTCDate() + ', ' + d.getUTCFullYear();
}
function fmtDateTime(iso) {
  var d = dateObj(iso); if (!d) return '—';
  return MONTHS[d.getUTCMonth()] + ' ' + d.getUTCDate() + ', ' + d.getUTCFullYear() + ', ' + pad2(d.getUTCHours()) + ':' + pad2(d.getUTCMinutes());
}
function fmtClock(seconds) {
  var s = Math.max(0, Number(seconds) || 0);
  var mins = Math.floor(s / 60), secs = Math.floor(s) % 60;
  return pad2(mins) + ':' + pad2(secs) + '.' + Math.floor((s - Math.floor(s)) * 10);
}
function fmtDuration(seconds) {
  var s = Math.max(0, Number(seconds) || 0);
  return Math.floor(s / 60) + ':' + pad2(Math.floor(s) % 60);
}
function fmtBytes(n) {
  n = Number(n) || 0;
  if (n < 1000) return n + ' B';
  if (n < 100000) return (n / 1000).toFixed(1) + ' KB';
  if (n < 1e6) return Math.round(n / 1000) + ' KB';
  return (n / 1e6).toFixed(2) + ' MB';
}
function fmtFixed(v, d) { v = Number(v); if (!isFinite(v)) v = 0; return v.toFixed(d == null ? 2 : d); }
function fmtSigned(v, d) { v = Number(v); if (!isFinite(v)) v = 0; var t = v.toFixed(d == null ? 2 : d); return v >= 0 ? '+' + t : t; }
function fmtCoord(value, isLat) {
  var hemi = isLat ? (value >= 0 ? 'N' : 'S') : (value >= 0 ? 'E' : 'W');
  return Math.abs(value).toFixed(6) + '° ' + hemi;
}
function fmtZoom(value) {
  if (Math.abs(value - 0.5) < 0.03) return '0.5×';
  if (Math.abs(Math.round(value) - value) < 0.04) return Math.round(value) + '×';
  return value.toFixed(1) + '×';
}
function fmtZoomChip(value) {
  return Math.abs(Math.round(value) - value) < 0.01 ? String(Math.round(value)) : value.toFixed(1);
}
function normHeading(deg) { var v = deg % 360; return v < 0 ? v + 360 : v; }
function shortestDelta(from, to) {
  var d = (to - from) % 360;
  if (d > 180) d -= 360;
  if (d < -180) d += 360;
  return d;
}
function unwrapHeadings(values) {
  var out = [], offset = 0, prev = null;
  for (var i = 0; i < values.length; i++) {
    var norm = normHeading(values[i]);
    if (prev != null) { var delta = shortestDelta(prev, norm); offset += delta - (norm - prev); }
    out.push(norm + offset); prev = norm;
  }
  return out;
}
function postureName(p) {
  return ({ portrait: 'Portrait', portraitUpsideDown: 'Portrait Upside Down', landscapeLeft: 'Landscape Left', landscapeRight: 'Landscape Right', faceUp: 'Face Up', faceDown: 'Face Down' })[p] || 'Unknown';
}
function queryBool(name) { var v = params.get(name); return v === '1' || v === 'true' || v === 'yes'; }

var params = new URLSearchParams(window.location.search);
var STILL = queryBool('still');
var VALID_SCREENS = ['camera', 'library', 'settings', 'detail', 'lab'];
function initialScreen() { var s = params.get('screen'); return VALID_SCREENS.indexOf(s) >= 0 ? s : 'camera'; }
function initialCaptureIndex() {
  if (!DATA.records.length) return 0;
  if (!params.has('capture')) return DATA.defaultCaptureIndex || 0;
  var n = Number(params.get('capture'));
  return isFinite(n) ? clamp(Math.trunc(n), 0, DATA.records.length - 1) : (DATA.defaultCaptureIndex || 0);
}
var initialScenario = params.get('scenario');
if (['walk', 'drive', 'still'].indexOf(initialScenario) < 0) initialScenario = 'walk';

var state = {
  screen: initialScreen(),
  captureId: DATA.records.length ? DATA.records[initialCaptureIndex()].record.id : '',
  detailTab: params.get('tab') || 'overview',
  libraryFilter: 'all',
  search: '',
  selecting: false,
  selected: new Set(),
  pendingScroll: params.has('scroll') ? clamp(Number(params.get('scroll')) || 0, 0, 99999) : 0,
  scrollToTabs: false,
  focusSearch: false,
  liveTick: STILL ? 12 : 0,
  exporting: false,
  settings: {
    gps: true, heading: true, sensors: true, rate: 20, grid: true, hud: true, haptics: true,
    timer: 0, flash: 'auto', sim: true, scenario: initialScenario, seed: 20261220,
    lat: 10.7769, lon: 106.7009, noise: 1.0
  },
  camera: { video: queryBool('video'), flash: 'auto', timer: 0, exposure: false, exposureBias: 0, zoom: 1.0, recording: false, recStart: 0, front: false },
  libraryUi: {},
  lab: { generating: false, progress: 0, last: null, kind: 'video' },
  toastTimer: null
};

if (queryBool('generated')) {
  var genScenario = initialScenario;
  var genKind = params.get('genkind') === 'photo' ? 'photo' : 'video';
  state.lab.last = { kind: genKind, scenario: genScenario, title: 'Simulation Lab · ' + scenarioName(genScenario) + ' · ' + (genKind === 'video' ? '4s video' : 'photo') };
}
if (params.has('noise')) state.settings.noise = clamp(parseFloat(params.get('noise')) || 1.0, 0, 2);
if (params.has('seed')) state.settings.seed = Number(params.get('seed')) || 20261220;
if (params.has('video')) {
  state.camera.video = queryBool('video');
  state.settings.gps = params.get('gps') !== '0';
  state.settings.heading = params.get('heading') !== '0';
  state.settings.sensors = params.get('sensors') !== '0';
}

function scenarioName(name) {
  return ({ walk: 'Walking loop', drive: 'City drive', still: 'Handheld still' })[name] || 'Walking loop';
}
function scenarioSummary(name) {
  return ({
    walk: '2.4 m/s stroll around a 15 m loop, 1.85 Hz gait, compass turns with the path.',
    drive: '25 m/s circuit with sustained lateral acceleration and a steady yaw rate.',
    still: 'Handheld stationary capture with breathing sway and gentle GPS wander.'
  })[name] || '';
}

/* ---------- data access ---------- */
function recordById(id) { return DATA.records.find(function (b) { return b.record.id === id; }) || null; }
function currentBundle() { return recordById(state.captureId) || DATA.records[0] || null; }
function libraryTotals() {
  var zip = 0;
  DATA.records.forEach(function (b) { zip += b.record.zipByteSize || 0; });
  return { captures: DATA.records.length, zipBytes: zip, simulated: DATA.records.filter(function (b) { return b.record.source === 'simulated'; }).length };
}
function recordIdByTitle(fragment) {
  var found = null;
  DATA.records.forEach(function (b) { if (!found && b.record.title.indexOf(fragment) >= 0) found = b.record.id; });
  return found;
}
function allFileEntries(b) {
  var r = b.record, m = b.manifest, out = [];
  function sizeOf(path) { return (b.fileSizes && b.fileSizes[path] != null) ? b.fileSizes[path] : 0; }
  out.push({ path: 'README.txt', role: 'readme', contentType: 'text/plain', byteSize: sizeOf('README.txt'), recordCount: null });
  out.push({ path: 'manifest.json', role: 'manifest', contentType: 'application/json', byteSize: sizeOf('manifest.json'), recordCount: null });
  (m.files || []).forEach(function (f) { out.push(f); });
  return out;
}
function roleStyle(role) {
  if (role === 'media') return { icon: 'video', tint: 'var(--accent)', label: 'Primary media' };
  if (role === 'thumbnail') return { icon: 'image', tint: 'var(--teal)', label: 'Library thumbnail' };
  if (role.indexOf('location') === 0) return { icon: 'mapPin', tint: 'var(--teal)', label: 'GPS location' };
  if (role.indexOf('orientation') === 0 || role.indexOf('heading') === 0) return { icon: 'compass', tint: 'var(--sky)', label: 'Orientation / heading' };
  if (role.indexOf('sensors') === 0) return { icon: 'activity', tint: 'var(--violet)', label: 'Motion sensors' };
  if (role === 'readme') return { icon: 'doc', tint: 'var(--teal)', label: 'Bundle guide and units' };
  if (role === 'manifest') return { icon: 'doc', tint: 'var(--accent)', label: 'Metadata and SHA-256 hashes' };
  if (role === 'metadata') return { icon: 'doc', tint: 'var(--accent)', label: 'App / ZIP identity metadata' };
  return { icon: 'doc', tint: 'var(--text3)', label: 'Data file' };
}
function fileListHTML(path) {
  var b = currentBundle();
  return allFileEntries(b).map(function (f) {
    var s = roleStyle(f.role);
    var subtitle = s.label;
    if (f.recordCount != null) subtitle += ' · ' + f.recordCount + ' records';
    subtitle += ' · ' + f.contentType;
    return '<div class="file-row" onclick="openRaw(\'' + encodeURIComponent(f.path) + '\')">' +
      '<div class="icon-tile" style="color:' + s.tint + ';background:rgba(255,255,255,.06)">' + icon(s.icon) + '</div>' +
      '<div class="file-info"><div class="file-path">' + esc(f.path) + '</div><div class="file-sub">' + esc(subtitle) + '</div></div>' +
      '<div class="file-size">' + fmtBytes(f.byteSize) + '</div>' + icon('chevronRight') + '</div>';
  }).join('');
}

/* ---------- live sample ---------- */
function scenarioBundle() {
  var id = DATA.scenarioBases[state.settings.scenario];
  return recordById(id) || DATA.records[0] || null;
}
function currentSnapshot() {
  var b = scenarioBundle();
  var sList = b.sensors || [], lList = b.location || [], oList = b.orientations || [], hList = b.headings || [];
  var n = Math.max(sList.length, lList.length, oList.length, hList.length, 1);
  var idx = STILL ? Math.min(12, n - 1) : (((state.liveTick % n) + n) % n);
  var s = sList[Math.min(idx, sList.length - 1)] || {}, loc = lList[Math.min(idx, lList.length - 1)] || {},
    ori = oList[Math.min(idx, oList.length - 1)] || {}, hd = hList[Math.min(idx, hList.length - 1)] || {};
  var ax = s.userAccelerationXG || 0, ay = s.userAccelerationYG || 0, az = s.userAccelerationZG || 0;
  var gx = s.rotationRateXRadS || 0, gy = s.rotationRateYRadS || 0, gz = s.rotationRateZRadS || 0;
  var mx = s.magneticFieldXMicrotesla || 0, my = s.magneticFieldYMicrotesla || 0, mz = s.magneticFieldZMicrotesla || 0;
  var heading = hd.trueHeading != null ? hd.trueHeading : (ori.trueHeadingDegrees != null ? ori.trueHeadingDegrees : (hd.magneticHeading != null ? hd.magneticHeading : (ori.magneticHeadingDegrees != null ? ori.magneticHeadingDegrees : (ori.yawDegrees || 0))));
  return {
    lat: loc.latitude != null ? loc.latitude : state.settings.lat,
    lon: loc.longitude != null ? loc.longitude : state.settings.lon,
    alt: loc.altitude != null ? loc.altitude : 0,
    speed: loc.speed != null ? loc.speed : 0,
    heading: heading,
    roll: ori.rollDegrees != null ? ori.rollDegrees : 0,
    pitch: ori.pitchDegrees != null ? ori.pitchDegrees : 0,
    posture: ori.posture || 'portrait',
    accel: Math.sqrt(ax * ax + ay * ay + az * az),
    gyro: Math.sqrt(gx * gx + gy * gy + gz * gz),
    gyroZ: gz,
    mag: Math.sqrt(mx * mx + my * my + mz * mz),
    pressure: s.pressureHectopascals
  };
}
function setText(id, text) {
  var el = document.getElementById(id);
  if (el) el.textContent = text;
}
function updateLive() {
  var snap = currentSnapshot();
  setText('hudLoc', fmtFixed(snap.lat, 5) + ', ' + fmtFixed(snap.lon, 5) + '   ±' + Math.max(0, Math.round((scenarioBundle().location[0] || {}).horizontalAccuracy || 0)) + 'm');
  setText('hudAtt', 'HDG ' + Math.round(snap.heading) + '°  R ' + fmtSigned(snap.roll, 0) + '°  P ' + Math.round(snap.pitch) + '°');
  setText('hudMove', 'ACC ' + fmtFixed(snap.accel, 2) + 'g  ROT ' + fmtFixed(snap.gyro, 2) + ' rad/s' + (snap.pressure != null ? '  ' + fmtFixed(snap.pressure, 1) + ' hPa' : ''));
  setText('simLat', fmtFixed(snap.lat, 5));
  setText('simLon', fmtFixed(snap.lon, 5));
  setText('simAlt', fmtFixed(snap.alt, 1));
  setText('simSpeed', fmtFixed(snap.speed, 2));
  setText('simHeading', fmtFixed(snap.heading, 0));
  setText('simAccel', fmtFixed(snap.accel, 3));
  setText('simRoll', fmtSigned(snap.roll, 1));
  setText('simPitch', fmtFixed(snap.pitch, 1));
  setText('simPressure', snap.pressure == null ? '—' : fmtFixed(snap.pressure, 1));
  setText('simGyroZ', fmtSigned(snap.gyroZ, 2));
  setText('simMag', fmtFixed(snap.mag, 1));
  setText('simPosture', postureName(snap.posture));
  var tick = STILL ? state.liveTick : state.liveTick;
  setText('labLiveTime', 'T+' + fmtClock(tick * 0.2));
  if (state.camera.recording) {
    var secs = (Date.now() - state.camera.recStart) / 1000;
    setText('recTime', fmtClock(secs));
  }
  var exp = document.getElementById('exposureValue');
  if (exp) exp.textContent = fmtSigned(state.camera.exposureBias, 1) + ' EV';
  if (state.camera.recording) {
    var fill = document.getElementById('recTrack');
    if (fill) fill.style.width = clamp((Date.now() - state.camera.recStart) / 30000 * 100, 0, 100) + '%';
  }
}

/* ---------- toast + modal ---------- */
function showToast(message, iconName) {
  var el = $('toast'); if (!el) return;
  el.innerHTML = icon(iconName || 'check') + '<span>' + esc(message) + '</span>';
  el.classList.add('show');
  if (state.toastTimer) clearTimeout(state.toastTimer);
  state.toastTimer = setTimeout(function () { el.classList.remove('show'); }, 2600);
}
function openModal(html) {
  var m = $('modal'); m.innerHTML = html; m.classList.add('open');
}
function closeModal() {
  var m = $('modal'); m.classList.remove('open'); m.innerHTML = '';
}
function modalBackdrop(event) { if (event.target === event.currentTarget) closeModal(); }
function sheetHelper(title, path, body, note) {
  return '<div class="modal open" id="modalInner" onclick="if(event.target===this) closeModal()">' +
    '<div class="sheet"><div class="sheet-head"><div style="min-width:0;flex:1"><div class="sht">' + esc(title) + '</div>' +
    (path ? '<div class="shp">' + esc(path) + '</div>' : '') + '</div>' +
    '<button class="iconbtn" onclick="closeModal()">' + icon('x') + '</button></div>' +
    '<div class="sheet-body">' + body + (note ? '<div class="sheet-note">' + esc(note) + '</div>' : '') + '</div></div></div>';
}

/* ---------- navigation ---------- */
function ensureTab() {
  var b = currentBundle(); if (!b) return;
  var tabs = availableTabs(b);
  if (tabs.indexOf(state.detailTab) < 0) state.detailTab = 'overview';
}
function go(screen) {
  closeModal();
  state.screen = screen;
  state.pendingScroll = 0;
  state.focusSearch = false;
  if (screen === 'lab') state.lab.scenario = state.settings.scenario;
  render();
}
function openCapture(id) {
  closeModal();
  state.captureId = id;
  state.detailTab = 'overview';
  state.screen = 'detail';
  state.pendingScroll = 0;
  state.selecting = false;
  state.selected = new Set();
  render();
}
function backToLibrary() { go('library'); }
function backToSettings() { go('settings'); }
function setDetailTab(tab) {
  state.detailTab = tab;
  state.scrollToTabs = true;
  render();
}
function detailMenu() { showToast('Rename and delete are handled by the native iOS app.', 'info'); }
function scrollToTabs() {
  var vp = $('viewport'), el = document.getElementById('tabs'); if (!el) return;
  var top = el.getBoundingClientRect().top - vp.getBoundingClientRect().top + vp.scrollTop;
  vp.scrollTop = Math.max(0, top - 104);
  revealActiveTab();
}
function revealActiveTab() {
  var strip = document.getElementById('tabs'); if (!strip) return;
  var active = strip.querySelector('.tabchip.active'); if (!active) return;
  var sr = strip.getBoundingClientRect(), ar = active.getBoundingClientRect();
  if (ar.left < sr.left + 1 || ar.right > sr.right - 1) strip.scrollLeft += (ar.left - sr.left) - (sr.width - ar.width) / 2;
}
function rerenderKeepScroll() {
  var vp = $('viewport');
  state.pendingScroll = vp ? vp.scrollTop : 0;
  render();
}
function renderTabbar() {
  var el = $('tabbar'); if (!el) return;
  if (state.screen === 'camera') { el.innerHTML = ''; return; }
  var active = (state.screen === 'settings' || state.screen === 'lab') ? 'settings' : 'library';
  function tab(id, label, iconName) {
    return '<button class="tab' + (active === id ? ' active' : '') + '" onclick="go(\'' + id + '\')">' + icon(iconName) + '<span>' + label + '</span></button>';
  }
  el.innerHTML = tab('camera', 'Camera', 'camera') + tab('library', 'Library', 'image') + tab('settings', 'Settings', 'sliders');
}
function renderSelectionBar() {
  var el = $('selectionBar'); if (!el) return;
  var visible = state.screen === 'library' && state.selecting && state.recordsLoaded !== false && DATA.records.length > 0;
  if (!visible) { el.classList.remove('show'); el.innerHTML = ''; return; }
  var count = state.selected.size;
  el.classList.add('show');
  el.innerHTML = '<button class="btn selbtn' + (count ? ' ready teal' : '') + '" onclick="shareSelected()">' + icon('share') + '<span>Share ZIPs' + (count ? ' (' + count + ')' : '') + '</span></button>' +
    '<button class="btn selbtn' + (count ? ' ready danger' : '') + '" onclick="deleteSelectedPreview()">' + icon('trash') + '<span>Delete' + (count ? ' (' + count + ')' : '') + '</span></button>';
}
function render() {
  if (state.screen === 'detail') ensureTab();
  var vp = $('viewport'), device = $('device');
  if (!vp || !device) return;
  device.className = 'device' + (state.screen === 'camera' ? ' camera-mode' : '');
  var html = '';
  if (state.screen === 'camera') html = cameraHTML();
  else if (state.screen === 'library') html = libraryHTML();
  else if (state.screen === 'detail') html = renderDetail();
  else if (state.screen === 'settings') html = settingsHTML();
  else html = labHTML();
  vp.innerHTML = html;
  renderTabbar();
  renderSelectionBar();
  updateLive();
  if (state.focusSearch) {
    state.focusSearch = false;
    var input = document.getElementById('libSearch');
    if (input) { try { input.focus(); input.setSelectionRange(input.value.length, input.value.length); } catch (e) { } }
  }
  var pending = state.pendingScroll;
  state.pendingScroll = null;
  if (pending != null) {
    var apply = function () { vp.scrollTop = pending; };
    requestAnimationFrame(apply); setTimeout(apply, 40);
  }
  if (state.scrollToTabs) {
    state.scrollToTabs = false;
    requestAnimationFrame(function () { scrollToTabs(); });
  }
  if (state.screen === 'detail') requestAnimationFrame(revealActiveTab);
  var toast = $('toast'); if (toast) toast.style.display = 'flex';
}

/* ---------- shared small UI ---------- */
function statsTile(iconName, label, value, unit, tint) {
  return '<div class="stat-tile"><div class="st-label"><span style="color:' + tint + ';display:inline-flex">' + icon(iconName) + '</span>' + esc(label) + '</div>' +
    '<div class="st-value"><b>' + esc(value) + '</b>' + (unit ? '<span>' + esc(unit) + '</span>' : '') + '</div></div>';
}
function kvRow(label, value, iconName, mono) {
  return '<div class="kv"><div class="k">' + (iconName ? icon(iconName) : '') + esc(label) + '</div><div class="v' + (mono ? ' mono' : '') + '">' + esc(value) + '</div></div>';
}
function sectionHead(title, subtitle) {
  return '<div class="section-head"><div><div class="eyebrow">' + esc(title) + '</div>' + (subtitle ? '<div class="sub">' + esc(subtitle) + '</div>' : '') + '</div></div>';
}
function navBar(title, backFn, menuFn) {
  return '<div class="navbar"><button class="iconbtn" onclick="' + backFn + '()">' + icon('chevronLeft') + '</button>' +
    '<div class="navtitle">' + esc(title) + '</div>' +
    '<button class="iconbtn" onclick="' + menuFn + '()">' + icon('ellipsis') + '</button></div>';
}
function summaryCard(title, iconName, tint, rows) {
  var body = rows.map(function (row) { return kvRow(row[0], row[1]); }).join('');
  return '<div class="summary-card"><div class="sc-title"><span style="color:' + tint + ';display:inline-flex">' + icon(iconName) + '</span>' + esc(title) + '</div>' + body + '</div>';
}
function settingRow(iconName, tint, title, desc, isOn, key, amber) {
  return '<div class="setrow"><div class="icon-tile" style="color:' + tint + ';background:rgba(255,255,255,.06)">' + icon(iconName) + '</div>' +
    '<div class="st-body"><div class="st-title">' + esc(title) + '</div><div class="st-desc">' + esc(desc) + '</div></div>' +
    '<div class="toggle' + (isOn ? ' on' : '') + (amber ? ' amber' : '') + '" onclick="toggleSetting(\'' + key + '\')"><span></span></div></div>';
}
function emptyTab(iconName, title, message) {
  return '<div class="empty-state">' + icon(iconName) + '<div style="font-size:14px;font-weight:750;color:#fff;margin-bottom:4px">' + esc(title) + '</div>' + esc(message) + '</div>';
}

/* ---------- camera ---------- */
function cameraHTML() {
  if (!state.settings.sim) return cameraFallbackHTML();
  var vid = state.camera.video, rec = state.camera.recording, front = state.camera.front;
  var flash = state.camera.flash;
  var chips = front ? [1, 2, 3] : [0.5, 1, 2, 3];
  if (chips.indexOf(state.camera.zoom) < 0) chips = front ? [1, 2, 3] : [0.5, 1, 2, 3];
  var zoomScale = state.camera.zoom > 1 ? 1 + (state.camera.zoom - 1) * 0.075 : 1;
  var transform = 'transform:scale(' + zoomScale.toFixed(3) + ')' + (front ? ' scaleX(-1)' : '');
  var html = '<div class="camera-screen">';
  html += '<img class="camera-bg" src="' + ASSETS.camera + '" style="' + transform + '" alt="">';
  html += '<div class="camera-grid"' + (state.settings.grid ? '' : ' style="display:none"') + '></div>';
  html += '<div class="camera-topshade"></div><div class="camera-bottomshade"></div>';
  html += '<div class="cam-top"><div class="brandpill"><div class="brand">FIELDCAM</div><div class="modeline' + (state.settings.sim ? '' : ' real') + '">' + (vid ? 'VIDEO' : 'PHOTO') + ' · SIMULATED</div></div><div class="cam-actions">';
  html += '<button class="cam-icon' + (flash !== 'off' ? ' active' : '') + '" onclick="cycleFlash()" aria-label="Flash">' + icon(flash === 'off' ? 'flashOff' : 'flash') + (flash === 'auto' ? '<span class="cap">A</span>' : '') + '</button>';
  html += '<button class="cam-icon' + (state.camera.timer > 0 ? ' active' : '') + '" onclick="cycleTimer()" aria-label="Timer">' + icon('timer') + (state.camera.timer > 0 ? '<span class="cap">' + state.camera.timer + 's</span>' : '') + '</button>';
  html += '<button class="cam-icon' + (state.camera.exposure ? ' active' : '') + '" onclick="toggleExposure()" aria-label="Exposure">' + icon('sun') + '</button>';
  html += '<button class="cam-icon" onclick="go(\'settings\')" aria-label="Settings">' + icon('sliders') + '</button>';
  html += '</div></div>';

  if (state.settings.hud && (state.settings.gps || state.settings.heading || state.settings.sensors)) {
    html += '<div class="cam-hud"><div class="hud-head"><span class="hud-dot"></span>LIVE SIM FEED</div>';
    if (state.settings.gps) html += '<div class="hud-row"><span style="color:var(--teal);display:inline-flex">' + icon('mapPin') + '</span><span id="hudLoc">—</span></div>';
    if (state.settings.heading) html += '<div class="hud-row"><span style="color:var(--sky);display:inline-flex">' + icon('compass') + '</span><span id="hudAtt">—</span></div>';
    if (state.settings.sensors) html += '<div class="hud-row"><span style="color:var(--violet);display:inline-flex">' + icon('activity') + '</span><span id="hudMove">—</span></div>';
    html += '</div>';
  }
  if (rec) {
    html += '<div class="rec-pill"><span class="dot"></span>REC <span id="recTime">' + fmtClock((Date.now() - state.camera.recStart) / 1000) + '</span><span style="color:rgba(255,255,255,.55)">/ 0:30</span></div>';
  } else {
    html += '<div class="cam-center"><div class="status-pill"><span class="dot" style="background:var(--success)"></span>SIMULATED CAMERA</div></div>';
  }

  html += '<div class="cam-bottom">';
  if (state.camera.exposure) {
    html += '<div class="exposure-bar">' + icon('sun') + '<input type="range" min="-2" max="2" step="0.25" value="' + state.camera.exposureBias + '" oninput="setExposure(this.value)">' +
      '<span id="exposureValue">' + fmtSigned(state.camera.exposureBias, 1) + ' EV</span></div>';
  }
  html += '<div class="zoom-row"><div class="zoom-bar">';
  chips.forEach(function (chip) {
    var active = Math.abs(chip - state.camera.zoom) < 0.01;
    html += '<button class="zoom-chip' + (active ? ' active' : '') + '" onclick="setZoom(' + chip + ')">' + fmtZoomChip(chip) + '×</button>';
  });
  html += '</div></div>';
  html += '<div class="feature-strip">';
  html += featureChip('GPS', 'mapPin', 'var(--teal)', state.settings.gps, 'gps', false);
  html += featureChip('Heading', 'compass', 'var(--sky)', state.settings.heading, 'heading', false);
  html += featureChip('Sensors', 'activity', 'var(--violet)', state.settings.sensors, 'sensors', false);
  html += featureChip('Video', 'video', 'var(--danger)', vid, 'video', true);
  html += '</div>';
  html += '<div class="shutter-row">';
  html += '<button class="thumb-btn" onclick="go(\'library\')" aria-label="Open library"><img src="' + ASSETS.thumb + '" alt=""></button>';
  html += '<button class="shutter' + (vid ? ' video' : '') + (rec ? ' recording' : '') + '" onclick="shutterPressed()" aria-label="Shutter"><span class="inner"></span></button>';
  html += '<button class="flip-btn" onclick="flipCamera()" aria-label="Flip camera">' + icon('refresh') + '</button>';
  html += '</div></div></div>';
  return html;
}
function featureChip(title, iconName, tint, on, key, isVideo) {
  return '<button class="ftoggle' + (on ? ' on' : '') + (isVideo ? ' red' : '') + (isVideo ? '' : '') + '" onclick="' + (isVideo ? 'toggleVideo()' : 'toggleSetting(\'' + key + '\')') + '"' +
    (isVideo ? '' : ' style="' + (on ? 'color:' + tint : '') + '"') + '>' + icon(iconName) + '<span>' + title + '</span><span class="fd"></span></button>';
}
function cameraFallbackHTML() {
  return '<div class="camera-fallback"><div class="notice-card"><div class="ni">' + icon('camera') + '</div>' +
    '<h3>Camera access is off</h3><p>This browser preview has no camera hardware. Simulator Mode renders the synthetic dusk scene and feeds the recorded simulated sensors through the preview pipeline.</p>' +
    '<button class="btn primary" onclick="enableSimulator()">' + icon('sparkles') + 'Enable Simulator Mode</button>' +
    '<button class="btn secondary" style="margin-top:9px" onclick="go(\'settings\')">Open Settings</button></div></div>';
}
function enableSimulator() { state.settings.sim = true; showToast('Simulator Mode enabled in preview', 'sparkles'); rerenderKeepScroll(); }
function toggleVideo() {
  if (state.camera.recording) { showToast('Stop recording before changing mode', 'video'); return; }
  state.camera.video = !state.camera.video;
  render();
}
function setZoom(z) { state.camera.zoom = z; render(); }
function flipCamera() {
  if (state.camera.recording) { showToast('Stop recording before flipping the camera', 'camera'); return; }
  state.camera.front = !state.camera.front;
  state.camera.zoom = state.camera.front ? 1.0 : state.camera.zoom;
  render();
}
function cycleFlash() {
  virtualHaptic('light');
  var order = ['auto', 'on', 'off'];
  state.camera.flash = order[(order.indexOf(state.camera.flash) + 1) % order.length];
  render();
}
function cycleTimer() {
  virtualHaptic('light');
  var order = [0, 3, 10];
  state.camera.timer = order[(order.indexOf(state.camera.timer) + 1) % order.length];
  render();
}
function toggleExposure() { state.camera.exposure = !state.camera.exposure; rerenderKeepScroll(); }
function setExposure(v) { state.camera.exposureBias = clamp(parseFloat(v) || 0, -2, 2); setText('exposureValue', fmtSigned(state.camera.exposureBias, 1) + ' EV'); }
function virtualHaptic(style) { if (state.settings.haptics && navigator.vibrate) { try { navigator.vibrate(4); } catch (e) { } } }
function shutterPressed() {
  if (!state.settings.sim) return;
  if (state.camera.video) {
    if (state.camera.recording) stopPreviewRecording(); else startPreviewRecording();
    return;
  }
  var base = recordById(DATA.scenarioBases.walk) || currentBundle();
  if (!base) return;
  var clone = JSON.parse(JSON.stringify(base));
  var now = new Date();
  clone.record.id = 'preview-photo-' + now.getTime();
  clone.record.createdAt = now.toISOString().slice(0, 23) + 'Z';
  clone.record.exportedToPhotosAt = null; clone.record.lastExportedAt = null;
  clone.record.title = 'Simulated ' + scenarioSummaryName(state.settings.scenario) + ' - photo';
  clone.record.zipFileName = clone.record.id + '.zip';
  clone.record.simulatedPreview = true;
  clone.manifest.id = clone.record.id; clone.manifest.title = clone.record.title; clone.manifest.createdAt = clone.record.createdAt;
  clone.rawFiles = {}; clone.fileSizes = clone.fileSizes || {};
  DATA.records.unshift(clone);
  state.captureId = clone.record.id;
  virtualHaptic('medium');
  showToast('Photo saved as ZIP · ' + fmtBytes(clone.record.zipByteSize), 'camera');
  render();
}
function scenarioSummaryName(name) { return ({ walk: 'walking loop', drive: 'city drive', still: 'handheld still' })[name] || 'walking loop'; }
function startPreviewRecording() {
  state.camera.recording = true;
  state.camera.recStart = Date.now();
  virtualHaptic('medium');
  render();
}
function stopPreviewRecording() {
  state.camera.recording = false;
  state.camera.recStart = 0;
  var base = recordById(DATA.scenarioBases.drive) || recordById(DATA.scenarioBases[state.settings.scenario]) || currentBundle();
  if (base) {
    var clone = JSON.parse(JSON.stringify(base));
    var now = new Date();
    clone.record.id = 'preview-video-' + now.getTime();
    clone.record.createdAt = now.toISOString().slice(0, 23) + 'Z';
    clone.record.exportedToPhotosAt = null; clone.record.lastExportedAt = null;
    clone.record.title = 'Simulated ' + scenarioSummaryName(state.settings.scenario) + ' - video';
    clone.record.zipFileName = clone.record.id + '.zip';
    clone.record.simulatedPreview = true;
    clone.manifest.id = clone.record.id; clone.manifest.title = clone.record.title; clone.manifest.createdAt = clone.record.createdAt;
    clone.rawFiles = {};
    DATA.records.unshift(clone);
    state.captureId = clone.record.id;
  }
  virtualHaptic('light');
  showToast('Video saved as ZIP', 'video');
  render();
}

/* ---------- library ---------- */
function filteredRecords() {
  var list = DATA.records.slice();
  var q = state.search.trim().toLowerCase();
  return list.filter(function (b) {
    var r = b.record;
    var ok = true;
    if (state.libraryFilter === 'photos') ok = r.kind === 'photo';
    else if (state.libraryFilter === 'videos') ok = r.kind === 'video';
    else if (state.libraryFilter === 'simulated') ok = r.source === 'simulated';
    else if (state.libraryFilter === 'gps') ok = r.hasLocation;
    if (!ok) return false;
    if (!q) return true;
    return (r.title || '').toLowerCase().indexOf(q) >= 0 || (r.notes || '').toLowerCase().indexOf(q) >= 0 || (r.kind || '').toLowerCase().indexOf(q) >= 0;
  });
}
function captureCardHTML(b) {
  var r = b.record;
  var selected = state.selected.has(r.id);
  var click = state.selecting ? 'toggleSelect(\'' + r.id + '\')' : 'openCapture(\'' + r.id + '\')';
  var html = '<div class="capture-card' + (selected ? ' selected' : '') + '" onclick="' + click + '">';
  html += '<div class="capture-thumb"><img src="' + ASSETS.thumb + '" alt="" style="' + (r.kind === 'video' ? 'filter:saturate(1.05)' : '') + '"><div class="grad"></div><div class="capture-badges">' +
    '<span class="media-chip">' + icon(r.kind === 'video' ? 'video' : 'image') + (r.kind === 'video' ? fmtDuration(r.durationSeconds) : 'PHOTO') + '</span>' +
    (r.source === 'simulated' ? '<span class="sim-chip">SIM</span>' : '<span></span>') + '</div>';
  if (state.selecting) {
    html += '<div class="capture-check' + (selected ? ' selected' : '') + '">' + icon(selected ? 'check' : 'circle') + '</div>';
  }
  html += '</div><div class="capture-info"><div class="capture-title">' + esc(r.title) + '</div>' +
    '<div class="capture-meta"><span>' + esc(fmtDateTime(r.createdAt)) + '</span><span>' + fmtBytes(r.zipByteSize) + '</span></div>' +
    '<div class="capture-icons"><div class="fi">' +
    (r.hasLocation ? '<span style="color:var(--teal);display:inline-flex">' + icon('mapPin') + '</span>' : '') +
    (r.hasOrientation ? '<span style="color:var(--sky);display:inline-flex">' + icon('compass') + '</span>' : '') +
    (r.hasSensors ? '<span style="color:var(--violet);display:inline-flex">' + icon('activity') + '</span>' : '') +
    '</div><div class="fi">' +
    (r.exportedToPhotosAt ? '<span style="color:var(--success);display:inline-flex">' + icon('seal') + '</span>' : '') +
    '<span style="display:inline-flex">' + icon('box') + '</span></div></div></div></div>';
  return html;
}
function libraryHTML() {
  var total = libraryTotals();
  var recs = filteredRecords();
  var html = '<div class="page lib-screen">';
  html += '<div class="lib-topline"><div class="h1">Library</div><div class="top-actions"><button class="btn small neutral" onclick="toggleSelecting()">' + (state.selecting ? 'Done' : 'Select') + '</button></div></div>';
  html += '<div class="card gradient lib-summary" style="border-color:rgba(255,176,32,.24)">' +
    '<div class="eyebrow">CAPTURE ARCHIVE</div>' +
    '<div class="count">' + total.captures + ' capture' + (total.captures === 1 ? '' : 's') + '</div>' +
    '<div class="sub">' + fmtBytes(total.zipBytes) + ' stored as ZIP · ' + total.simulated + ' simulated</div>' +
    '<button class="btn primary" onclick="exportAll()">' + icon('upload') + 'Export All Data as ZIP</button>' +
    '<div class="tiny">One ZIP containing README.txt, export_manifest.json, catalog.csv and every capture archive. Share it to Files, AirDrop or another app.</div></div>';
  html += '<div class="search-row">' + icon('search') + '<input id="libSearch" type="search" autocomplete="off" placeholder="Search captures" value="' + esc(state.search) + '" oninput="setSearch(this.value)"></div>';
  var filters = [['all', 'All', 'grid'], ['photos', 'Photos', 'image'], ['videos', 'Videos', 'video'], ['simulated', 'Simulated', 'sparkles'], ['gps', 'With GPS', 'mapPin']];
  html += '<div class="filter-strip">' + filters.map(function (f) {
    return '<button class="filter-chip' + (state.libraryFilter === f[0] ? ' active' : '') + '" onclick="setFilter(\'' + f[0] + '\')">' + icon(f[2]) + f[1] + '</button>';
  }).join('') + '</div>';
  if (recs.length) {
    html += '<div class="lib-grid">' + recs.map(captureCardHTML).join('') + '</div>';
  } else {
    html += '<div class="lib-empty">' + icon('search') + ' No captures match this view. Try another filter or clear the search.</div>';
  }
  html += '</div>';
  return html;
}
function setFilter(id) { state.libraryFilter = id; rerenderKeepScroll(); }
function setSearch(value) {
  state.search = value;
  state.focusSearch = true;
  var vp = $('viewport');
  state.pendingScroll = vp ? vp.scrollTop : 0;
  render();
}
function toggleSelecting() {
  state.selecting = !state.selecting;
  state.selected = new Set();
  render();
}
function toggleSelect(id) {
  if (state.selected.has(id)) state.selected.delete(id); else state.selected.add(id);
  render();
}
function shareSelected() {
  if (!state.selected.size) return;
  showToast((state.selected.size === 1 ? '1 capture' : state.selected.size + ' captures') + ' selected · sharing is native in the app', 'share');
}
function deleteSelectedPreview() {
  if (!state.selected.size) return;
  showToast('Delete is disabled in the browser preview', 'trash');
}
function exportAll() {
  if (state.exporting) return;
  state.exporting = true;
  showToast('Building ZIP archive…', 'box');
  setTimeout(function () {
    state.exporting = false;
    var e = DATA.export;
    showToast(e ? ('Exported ' + e.captureCount + ' captures · ' + fmtBytes(e.bytes) + ' · ' + e.name) : 'Export bundle ready', 'check');
  }, 900);
}

/* ---------- settings ---------- */
function toggleSetting(key) {
  if (key === 'sim') {
    state.settings.sim = !state.settings.sim;
    if (!state.settings.sim) showToast('Simulator Mode off · camera hardware is unavailable in this preview', 'info');
  } else {
    state.settings[key] = !state.settings[key];
  }
  rerenderKeepScroll();
}
function setRate(v) { state.settings.rate = Number(v); rerenderKeepScroll(); }
function setTimer(v) { state.settings.timer = Number(v); state.camera.timer = Number(v); rerenderKeepScroll(); }
function setFlash(v) { state.settings.flash = v; state.camera.flash = v; rerenderKeepScroll(); }
function resetPreferences() {
  var scenario = state.settings.scenario;
  state.settings = { gps: true, heading: true, sensors: true, rate: 20, grid: true, hud: true, haptics: true, timer: 0, flash: 'auto', sim: true, scenario: scenario, seed: 20261220, lat: 10.7769, lon: 106.7009, noise: 1.0 };
  state.camera.flash = 'auto'; state.camera.timer = 0;
  showToast('Preferences reset to defaults', 'refresh');
  rerenderKeepScroll();
}
function permissionTap(title) { showToast(title + ' permission prompts are handled by iOS', 'lock'); }
function settingsHTML() {
  var s = state.settings, total = libraryTotals();
  var html = '<div class="page settings-screen">';
  html += '<div class="h1">Settings</div>';
  html += '<div class="settings-brand"><div class="brandmark">' + icon('camera') + '</div><div><h2>FieldCam</h2><div class="sbtag">Camera + geospatial, orientation and motion evidence</div>' +
    '<div class="brandtags"><span class="tag accent">' + icon('app') + 'v1.0.0</span><span class="tag teal">' + icon('phone') + 'iPhone 12+ · iOS 17+</span></div></div></div>';

  html += '<div class="card"><div class="section-head"><div><div class="eyebrow">Data recording</div><div class="sub">Choose what gets packaged into every capture ZIP. All three can be toggled live from the camera screen too.</div></div></div>';
  html += settingRow('mapPin', 'var(--teal)', 'GPS location', 'WGS-84 fixes, altitude, speed, course, GeoJSON track and CSV.', s.gps, 'gps', false);
  html += '<div class="divider"></div>' + settingRow('compass', 'var(--sky)', 'Orientation & bearing', 'Compass heading, roll, pitch, yaw and device posture.', s.heading, 'heading', false);
  html += '<div class="divider"></div>' + settingRow('activity', 'var(--violet)', 'Motion sensors', 'User acceleration, gravity, gyroscope, magnetometer, attitude and barometric pressure.', s.sensors, 'sensors', false);
  html += '<div class="divider"></div><div class="rate-box"><div class="field-row" style="margin-bottom:7px"><div class="fw" style="font-size:13px">Sensor sample rate</div><div class="fv">' + fmtFixed(s.rate, 0) + ' Hz</div></div>' +
    '<div class="chip-row">' + [10, 20, 50].map(function (r) { return '<button class="chip' + (Number(s.rate) === r ? ' active' : '') + '" onclick="setRate(' + r + ')">' + r + ' Hz</button>'; }).join('') + '</div>' +
    '<div class="tiny ratesub">Motion samples are captured at this rate while the camera tab is active. 20 Hz is a good balance. Pre-roll 1.5 s and post-roll 0.35 s are included around each capture.</div></div>';
  html += '<div class="hintbox">' + icon('info') + '<span>The camera always launches in Photo mode (the default camera mode). Video is a session toggle on the camera screen: turn it on to record a 1080p clip up to 60 seconds, then it resets to Photo on the next launch.</span></div></div>';

  html += '<div class="card"><div class="section-head"><div><div class="eyebrow">Camera controls</div><div class="sub">Defaults for the viewfinder controls on the Camera tab.</div></div></div>';
  html += settingRow('grid', 'var(--teal)', 'Rule-of-thirds grid', 'Overlay composition guides on the viewfinder.', s.grid, 'grid', false);
  html += '<div class="divider"></div>' + settingRow('eye', 'var(--sky)', 'Live data HUD', 'Show live GPS, heading and acceleration readouts over the preview.', s.hud, 'hud', false);
  html += '<div class="divider"></div>' + settingRow('activity', 'var(--accent)', 'Haptic feedback', 'Tactile ticks for shutter, toggles and timers.', s.haptics, 'haptics', false);
  html += '<div class="divider"></div><div class="field-label">Self-timer</div><div class="chip-row">' + [[0, 'Off'], [3, '3 seconds'], [10, '10 seconds']].map(function (o) { return '<button class="chip' + (Number(s.timer) === o[0] ? ' active' : '') + '" onclick="setTimer(' + o[0] + ')">' + o[1] + '</button>'; }).join('') + '</div>';
  html += '<div class="field-label" style="margin-top:10px">Flash</div><div class="chip-row">' + [['auto', 'Auto'], ['on', 'On'], ['off', 'Off']].map(function (o) { return '<button class="chip' + (s.flash === o[0] ? ' active' : '') + '" onclick="setFlash(&quot;' + o[0] + '&quot;)">' + o[1] + '</button>'; }).join('') + '</div>';
  html += '<div class="tiny" style="margin-top:8px">In Photo mode flash fires with the capture. In Video mode “On” keeps the torch lit while filming.</div>';
  html += '<button class="reset-btn" onclick="resetPreferences()">' + icon('refresh') + 'Reset preferences</button></div>';

  html += '<div class="card accentline"><div class="section-head"><div><div class="row" style="gap:7px"><span style="color:var(--accent);display:inline-flex">' + icon('sparkles') + '</span><span class="eyebrow" style="color:var(--accent)">Testing</span></div></div><div>' + (s.sim ? '<span class="tag accent">' + icon('check') + 'ACTIVE</span>' : '') + '</div></div>';
  html += settingRow('sparkles', 'var(--accent)', 'Simulator Mode', 'Replaces the camera and sensors with FieldCam’s synthetic scene and deterministic sensor generator. Photos, videos, ZIP packaging, library and exports all run through the same pipeline.', s.sim, 'sim', true);
  html += '<div class="sim-chips"><span class="tag teal">' + icon('mapPin') + scenarioName(s.scenario) + '</span><span class="tag sky">' + icon('grid') + 'seed ' + s.seed + '</span><span class="tag violet">' + icon('activity') + fmtFixed(s.rate, 0) + ' Hz</span></div>';
  html += '<button class="link-row" style="margin-top:11px;width:100%" onclick="openLab()">' + icon('activity') + '<span>Open Simulation Lab</span><span class="sub">Feed test data</span>' + icon('chevronRight') + '</button>';
  html += '<div class="tiny" style="margin-top:10px">Simulator Mode is also enabled automatically on the iOS Simulator (or launch with “-FieldCamSimulation YES”). No camera, location or motion permissions are needed while it is on.</div></div>';

  html += '<div class="card"><div class="section-head"><div><div class="eyebrow">Storage</div><div class="sub">Captures live in Documents/FieldCam and are visible in the Files app.</div></div></div>';
  html += '<div class="grid2 storage-grid">' +
    statsTile('box', 'CAPTURE ZIPS', fmtBytes(total.zipBytes), '', 'var(--accent)') +
    statsTile('box', 'EXPORT ZIPS', fmtBytes(DATA.export ? DATA.export.bytes : 0), '', 'var(--teal)') +
    statsTile('image', 'CAPTURES', String(total.captures), '', 'var(--sky)') +
    statsTile('disk', 'FREE SPACE', '—', '', 'var(--violet)') + '</div>';
  html += kvRow('Library folder', 'Documents/FieldCam', 'folder', true) + kvRow('Archive layout', 'Captures · Thumbnails · Exports', 'box');
  html += '</div>';

  html += '<div class="card"><div class="section-head"><div><div class="eyebrow">Permissions</div><div class="sub">FieldCam asks only for access used by the toggles you enable.</div></div></div>';
  html += permRow('camera', 'var(--accent)', 'Camera', 'Viewfinder, photos and video capture', 'Preview') +
    permRow('mic', 'var(--teal)', 'Microphone', 'Audio track for Video mode (optional)', 'Preview') +
    permRow('mapPin', 'var(--sky)', 'Location', 'GPS fixes and compass heading', 'Simulated') +
    permRow('image', 'var(--violet)', 'Photos (Add Only)', 'Export videos and photos to the Photos library', 'Preview');
  html += '<div class="divider"></div><div class="setrow"><div class="icon-tile" style="color:var(--teal)">' + icon('activity') + '</div><div class="st-body"><div class="st-title">Motion sensors</div><div class="st-desc">Accelerometer, gyroscope, magnetometer and barometer are read with CoreMotion while the Camera tab is active. No separate prompt is required.</div></div></div>';
  html += '<div class="btn-row"><button class="btn secondary" onclick="permissionTap(\'Camera\')">' + icon('lock') + 'Request Needed</button><button class="btn accentsoft" onclick="permissionTap(\'iOS Settings\')">' + icon('sliders') + 'iOS Settings</button></div>';
  html += '<div class="tiny" style="margin-top:10px">Denied a permission? Enable it in iOS Settings → FieldCam. You can also leave hardware untouched and turn on Simulator Mode above.</div></div>';

  html += '<div class="card"><div class="section-head"><div><div class="eyebrow">About & privacy</div></div></div>';
  html += kvRow('App', 'FieldCam 1.0.0 (1)', 'app') + kvRow('Target', 'iPhone 12 and later · iOS 17+', 'phone') +
    kvRow('Capture format', 'Schema v1 · ZIP with manifest + SHA-256', 'box') + kvRow('Simulator', 'SensorSimulator v1.0', 'sparkles');
  html += '<div class="about-text">Privacy: all captures stay on this device. FieldCam does not upload anything. Data leaves the app only when you share a ZIP or save media to the Photos library. Simulated captures are marked “SIMULATED” in their manifest, README, library badge and viewer.</div></div>';
  html += '</div>';
  return html;
}
function permRow(iconName, tint, title, detail, status) {
  return '<div class="perm-row"><div class="icon-tile" style="color:' + tint + ';background:rgba(255,255,255,.06)">' + icon(iconName) + '</div>' +
    '<div class="pbody"><div class="ptitle">' + esc(title) + '</div><div class="pdesc">' + esc(detail) + '</div></div><div class="pstatus">' + esc(status) + '</div></div>';
}

/* ---------- simulation lab ---------- */
function openLab() { state.lab.scenario = state.settings.scenario; go('lab'); }
function setLabScenario(name) { state.settings.scenario = name; state.lab.scenario = name; rerenderKeepScroll(); }
function stepSeed(delta) {
  var v = Number(state.settings.seed) || 0;
  state.settings.seed = delta >= 0 ? v + 1 : Math.max(0, v - 1);
  rerenderKeepScroll();
}
function randomSeed() { state.settings.seed = Math.floor(1 + Math.random() * 9999999); rerenderKeepScroll(); }
function stepBase(which, delta) {
  if (which === 'lat') state.settings.lat = clamp(Number((state.settings.lat + delta).toFixed(4)), -90, 90);
  else state.settings.lon = clamp(Number((state.settings.lon + delta).toFixed(4)), -180, 180);
  rerenderKeepScroll();
}
function setNoise(v) {
  state.settings.noise = Math.round(parseFloat(v) * 10) / 10;
  setText('noiseValue', state.settings.noise.toFixed(1) + '×');
}
function resetGenerator() {
  state.settings.scenario = 'walk'; state.settings.seed = 20261220; state.settings.lat = 10.7769; state.settings.lon = 106.7009;
  state.settings.noise = 1.0; state.settings.rate = 20; state.lab.scenario = 'walk';
  rerenderKeepScroll();
}
function labHTML() {
  var s = state.settings;
  var html = navBar('Simulation Lab', 'backToSettings', 'labMenu');
  html += '<div class="page lab-screen">';
  html += '<div class="card gradient accentline">';
  html += '<div class="live-feed-head"><span class="lfdot"></span><div><div class="lft">LIVE SIMULATED SENSOR FEED</div><div class="lfs">' + esc(scenarioName(s.scenario)) + ' · seed ' + s.seed + '</div></div><div class="live-time" id="labLiveTime">T+0:02.4</div></div>';
  html += '<div class="simgrid">' +
    simCell('LATITUDE', 'simLat', '°') + simCell('LONGITUDE', 'simLon', '°') + simCell('ALTITUDE', 'simAlt', 'm') +
    simCell('SPEED', 'simSpeed', 'm/s') + simCell('TRUE HEADING', 'simHeading', '°') + simCell('ACCEL |a|', 'simAccel', 'g') +
    simCell('ROLL', 'simRoll', '°') + simCell('PITCH', 'simPitch', '°') + simCell('PRESSURE', 'simPressure', 'hPa') +
    simCell('GYRO Z', 'simGyroZ', 'rad/s') + simCell('MAG FIELD', 'simMag', 'µT') + simCell('POSTURE', 'simPosture', '') +
    '</div>';
  html += '<div class="tiny" style="margin-top:10px">' + esc(scenarioSummary(s.scenario)) + '</div></div>';

  html += '<div class="card">' + sectionHead('Scenario', 'Pick the motion pattern the simulator generates around the base coordinate.');
  var scenarios = [['walk', 'mapPin', 'Walking loop', scenarioSummary('walk')], ['drive', 'navigation', 'City drive', scenarioSummary('drive')], ['still', 'pause', 'Handheld still', scenarioSummary('still')]];
  scenarios.forEach(function (sc) {
    html += '<div class="scenario' + (s.scenario === sc[0] ? ' active' : '') + '" onclick="setLabScenario(\'' + sc[0] + '\')">' +
      '<div class="si">' + icon(sc[1]) + '</div><div class="sbody"><div class="sname">' + sc[2] + '</div><div class="sdesc">' + sc[3] + '</div></div>' +
      '<div class="radio' + (s.scenario === sc[0] ? ' on' : '') + '"></div></div>';
  });
  html += '</div>';

  html += '<div class="card">' + sectionHead('Generator parameters', 'Every change restarts the live feed with the new deterministic generator.');
  html += '<div class="seed-row"><button class="sqbtn" onclick="stepSeed(-1)">' + icon('minus') + '</button>' +
    '<div class="seed-box"><div class="sl">SEED</div><div class="sv">' + s.seed + '</div></div>' +
    '<button class="sqbtn" onclick="stepSeed(1)">' + icon('plus') + '</button>' +
    '<button class="sqbtn accent" onclick="randomSeed()">' + icon('dice') + '</button></div>';
  html += '<div class="coord-row">' + coordBox('BASE LATITUDE', s.lat.toFixed(4) + '°', 'lat') + coordBox('BASE LONGITUDE', s.lon.toFixed(4) + '°', 'lon') + '</div>';
  html += '<div class="field-row"><div class="fw">Noise scale</div><div class="fv" id="noiseValue">' + s.noise.toFixed(1) + '×</div></div>';
  html += '<input type="range" min="0" max="2" step="0.1" value="' + s.noise + '" oninput="setNoise(this.value)">';
  html += '<div class="tiny" style="margin-top:6px">Scales sensor noise only; motion and GPS paths are seed-deterministic.</div>';
  html += '<div class="field-label" style="margin-top:12px">Sample rate</div><div class="chip-row">' + [10, 20, 50].map(function (r) { return '<button class="chip' + (Number(s.rate) === r ? ' active' : '') + '" onclick="setRate(' + r + ')">' + r + ' Hz</button>'; }).join('') + '</div>';
  html += '<button class="reset-btn" onclick="resetGenerator()">' + icon('refresh') + 'Reset generator</button></div>';

  html += '<div class="card">' + sectionHead('Run a test capture', 'Feeds simulated sensors through the real ZIP pipeline and adds the result to your library.');
  html += '<div class="row wrap" style="gap:6px"><span class="tag" style="color:var(--teal)">' + icon('mapPin') + 'GPS ' + (s.gps ? 'ON' : 'OFF') + '</span><span class="tag" style="color:var(--sky)">' + icon('compass') + 'HEADING ' + (s.heading ? 'ON' : 'OFF') + '</span><span class="tag" style="color:var(--violet)">' + icon('activity') + 'SENSORS ' + (s.sensors ? 'ON' : 'OFF') + '</span></div>';
  if (!s.gps && !s.heading && !s.sensors) html += '<div class="tiny" style="color:var(--accent);margin-top:9px">All data toggles are currently off, so test captures will contain media only. Turn on GPS, Heading or Sensors in Settings to include data.</div>';
  if (state.lab.generating) {
    html += '<div class="lab-progress"><div class="ptrack"><div class="pfill" style="width:' + Math.round(state.lab.progress * 100) + '%"></div></div><div class="prow"><span class="spinner"></span><span>' + (state.lab.progress < 0.85 ? 'Rendering simulated video frames and sensor data…' : 'Packaging media, CSV/JSON and manifest into ZIP…') + '</span><span class="spacer"></span><span>' + Math.round(state.lab.progress * 100) + '%</span></div></div>';
  } else {
    html += '<div class="btn-row"><button class="btn primary" style="margin-top:2px" onclick="generateLab(\'video\')">' + icon('video') + 'Generate 4 s Test Video</button></div>';
    html += '<div class="btn-row"><button class="btn secondary" onclick="generateLab(\'photo\')">' + icon('image') + 'Generate Test Photo</button></div>';
  }
  if (state.lab.last) {
    var last = state.lab.last;
    var base = labBaseId(last.kind, last.scenario);
    html += '<div class="lab-success"><div class="lshead"><div class="lsicon">' + icon('seal') + '</div><div><div class="lst">Test capture saved</div><div class="lss">' + esc(last.title) + '</div></div></div>' +
      '<div class="row wrap" style="gap:6px;margin-top:9px"><span class="tag accent">' + icon('box') + 'ZIP archive</span><span class="tag teal">' + icon('mapPin') + 'GPS + heading</span><span class="tag violet">' + icon('activity') + 'sensors</span></div>' +
      '<div class="lsdesc">The capture is stored as a ZIP archive with real simulated samples. Open it to inspect the GPS, bearing and motion data in the viewer.</div>' +
      '<button class="link-row" onclick="openCapture(\'' + base + '\')">' + icon('activity') + '<span>View recorded data</span>' + icon('chevronRight') + '</button></div>';
  }
  html += '</div>';

  html += '<div class="card lab-explain">' + sectionHead('How simulator testing works') +
    '<p><span class="exnum">1</span><span>SensorSimulator generates GPS, heading, attitude and motion samples deterministically from the scenario, seed, base coordinate and sample rate.</span></p>' +
    '<p><span class="exnum">2</span><span>The live feed above uses recorded samples from the Swift simulator; the iOS app calls the same generator live, with the numbers you see here.</span></p>' +
    '<p><span class="exnum">3</span><span>Generated media, CSV/JSON data, manifest and README are written into a compressed ZIP using the same CaptureBuilder and CaptureLibrary code paths as real captures.</span></p>' +
    '<p><span class="exnum">4</span><span>Simulated captures are labelled “SIMULATED” in the manifest, README, library cards and viewer so they can never be mistaken for hardware measurements.</span></p></div>';
  html += '</div>';
  return html;
}
function simCell(label, id, unit) {
  return '<div class="simcell"><div class="sl">' + label + '</div><div class="sv"><span id="' + id + '">—</span>' + (unit ? '<span class="su">' + unit + '</span>' : '') + '</div></div>';
}
function coordBox(label, text, which) {
  return '<div class="coord-box"><div class="cl">' + label + '</div><div class="cline"><button class="sqbtn" onclick="stepBase(\'' + which + '\', -0.001)">' + icon('minus') + '</button>' +
    '<div class="cv">' + text + '</div><button class="sqbtn" onclick="stepBase(\'' + which + '\', 0.001)">' + icon('plus') + '</button></div></div>';
}
function labMenu() { showToast('Simulation Lab tools are native to the iOS app', 'sparkles'); }
function labBaseId(kind, scenario) {
  var candidates = [];
  if (kind === 'video') candidates.push(DATA.scenarioBases[scenario], DATA.scenarioBases.drive);
  else candidates.push(DATA.scenarioBases[scenario], DATA.scenarioBases.walk);
  for (var i = 0; i < candidates.length; i++) {
    var b = candidates[i] ? recordById(candidates[i]) : null;
    if (b && b.record.kind === kind) return b.record.id;
  }
  return (recordById(DATA.scenarioBases.walk) || DATA.records[0]).record.id;
}
function generateLab(kind) {
  if (state.lab.generating) return;
  state.lab.generating = true;
  state.lab.progress = 0;
  state.lab.kind = kind;
  state.lab.last = null;
  rerenderKeepScroll();
  var timer = setInterval(function () {
    state.lab.progress = Math.min(0.82, state.lab.progress + 0.07);
    var el = document.querySelector('.lab-progress .pfill');
    if (el) el.style.width = Math.round(state.lab.progress * 100) + '%';
    var labels = document.querySelector('.lab-progress .prow');
    if (labels && state.lab.progress > 0.55) {
      labels.innerHTML = '<span class="spinner"></span><span>Packaging media, CSV/JSON and manifest into ZIP…</span><span class="spacer"></span><span>' + Math.round(state.lab.progress * 100) + '%</span>';
    }
  }, 140);
  setTimeout(function () {
    clearInterval(timer);
    state.lab.progress = 1;
    state.lab.generating = false;
    state.lab.last = { kind: kind, scenario: state.settings.scenario, title: 'Simulation Lab · ' + scenarioName(state.settings.scenario) + ' · ' + (kind === 'video' ? '4s video' : 'photo') };
    rerenderKeepScroll();
    showToast('Simulated ' + (kind === 'video' ? 'video' : 'photo') + ' capture saved as ZIP', kind === 'video' ? 'video' : 'image');
  }, 1450);
}
