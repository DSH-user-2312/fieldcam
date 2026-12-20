/* FieldCam preview: detail viewer, charts, maps and boot. */

function availableTabs(b) {
  var tabs = ['overview'];
  if (b.record.hasLocation) tabs.push('location');
  if (b.record.hasOrientation) tabs.push('heading');
  if (b.record.hasSensors) tabs.push('motion');
  tabs.push('files');
  return tabs;
}
function seriesFrom(items, maxPoints) {
  var limit = maxPoints || 90;
  if (!items.length) return [];
  var b = items[0];
  var xs = items.map(function (v) { return (Date.parse(v.timestamp) - Date.parse(b.timestamp)) / 1000; });
  var ys = items.map(function (v) { return v[1]; });
  var step = Math.max(1, Math.ceil(items.length / limit));
  var points = [];
  for (var i = 0; i < items.length; i += step) points.push({ x: xs[i], y: ys[i] });
  if (items.length > 1 && (items.length - 1) % step !== 0) points.push({ x: xs[items.length - 1], y: ys[items.length - 1] });
  return points;
}

function makeSeries(name, color, samples, getter, maxPoints) {
  var pairs = [];
  for (var i = 0; i < samples.length; i++) {
    var value = getter(samples[i]);
    if (value != null && isFinite(value)) pairs.push([samples[i], value]);
  }
  var base = samples.length ? Date.parse(samples[0].timestamp) : 0;
  var pairsWithX = pairs.map(function (p) { return { x: (Date.parse(p[0].timestamp) - base) / 1000, y: p[1] }; });
  var limit = maxPoints || 90;
  var step = Math.max(1, Math.ceil(pairsWithX.length / limit));
  var points = [];
  for (var j = 0; j < pairsWithX.length; j += step) points.push(pairsWithX[j]);
  if (pairsWithX.length > 1 && (pairsWithX.length - 1) % step !== 0) points.push(pairsWithX[pairsWithX.length - 1]);
  return { name: name, color: color, points: points };
}

function chartSVG(series, opts) {
  opts = opts || {};
  var W = 330, H = opts.height || 142, padL = 38, padR = 8, padT = 10, padB = 23;
  var all = [];
  series.forEach(function (s) { s.points.forEach(function (p) { all.push(p); }); });
  if (!all.length) return '';
  var xmin = Math.min.apply(null, all.map(function (p) { return p.x; }));
  var xmax = Math.max.apply(null, all.map(function (p) { return p.x; }));
  var ymin = Math.min.apply(null, all.map(function (p) { return p.y; }));
  var ymax = Math.max.apply(null, all.map(function (p) { return p.y; }));
  if (xmin === xmax) xmax = xmin + 1;
  if (ymin === ymax) { ymin -= 1; ymax += 1; }
  var pad = (ymax - ymin) * 0.09; ymin -= pad; ymax += pad;
  var X = function (x) { return padL + (x - xmin) / (xmax - xmin) * (W - padL - padR); };
  var Y = function (y) { return padT + (ymax - y) / (ymax - ymin) * (H - padT - padB); };
  function axisNum(v) {
    var m = Math.abs(v);
    if (m >= 100) return v.toFixed(0);
    if (m >= 10) return v.toFixed(1);
    if (m >= 1) return v.toFixed(2);
    return v.toFixed(3);
  }
  var out = '<svg class="chart-svg" viewBox="0 0 ' + W + ' ' + H + '" role="img">';
  for (var i = 0; i <= 4; i++) {
    var gy = padT + i * (H - padT - padB) / 4;
    var gv = ymax - i * (ymax - ymin) / 4;
    out += '<line x1="' + padL + '" y1="' + gy.toFixed(1) + '" x2="' + (W - padR) + '" y2="' + gy.toFixed(1) + '" stroke="rgba(255,255,255,.08)" stroke-width="1"/>';
    out += '<text x="' + (padL - 5) + '" y="' + (gy + 3).toFixed(1) + '" text-anchor="end" font-size="8.4" fill="rgba(255,255,255,.4)" font-family="SF Mono, Consolas, monospace">' + axisNum(gv) + '</text>';
  }
  for (var j = 0; j <= 4; j++) {
    var xv = xmin + j * (xmax - xmin) / 4;
    var gx = X(xv);
    out += '<line x1="' + gx.toFixed(1) + '" y1="' + padT + '" x2="' + gx.toFixed(1) + '" y2="' + (H - padB) + '" stroke="rgba(255,255,255,.045)" stroke-width="1"/>';
    out += '<text x="' + gx.toFixed(1) + '" y="' + (H - 5) + '" text-anchor="middle" font-size="8.4" fill="rgba(255,255,255,.4)" font-family="SF Mono, Consolas, monospace">' + xv.toFixed(1) + 's</text>';
  }
  if (series.length === 1) {
    var pts = series[0].points.map(function (p) { return X(p.x).toFixed(1) + ',' + Y(p.y).toFixed(1); }).join(' ');
    var baseline = (H - padB).toFixed(1);
    out += '<polygon points="' + X(series[0].points[0].x).toFixed(1) + ',' + baseline + ' ' + pts + ' ' + X(series[0].points[series[0].points.length - 1].x).toFixed(1) + ',' + baseline + '" fill="' + series[0].color + '" opacity="0.10"/>';
  }
  series.forEach(function (s) {
    if (!s.points.length) return;
    var points = s.points.map(function (p) { return X(p.x).toFixed(1) + ',' + Y(p.y).toFixed(1); }).join(' ');
    out += '<polyline points="' + points + '" fill="none" stroke="' + s.color + '" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"/>';
  });
  out += '</svg>';
  return out;
}
function chartCard(title, unitText, series, footnote, height) {
  var html = '<div class="chart-card"><div class="chart-head"><div class="ct">' + esc(title) + '</div><div class="cu">' + esc(unitText) + '</div></div>' + chartSVG(series, { height: height || 142 });
  if (series.length > 1) {
    html += '<div class="chart-legend">' + series.map(function (s) { return '<span class="lg"><span class="dot" style="background:' + s.color + '"></span>' + esc(s.name) + '</span>'; }).join('') + '</div>';
  }
  if (footnote) html += '<div class="chart-foot">' + esc(footnote) + '</div>';
  html += '</div>';
  return html;
}

function mapSVG(samples) {
  var W = 330, H = 238, pad = 26;
  var lons = samples.map(function (s) { return s.longitude; }), lats = samples.map(function (s) { return s.latitude; });
  var minLon = Math.min.apply(null, lons), maxLon = Math.max.apply(null, lons);
  var minLat = Math.min.apply(null, lats), maxLat = Math.max.apply(null, lats);
  if (maxLon - minLon < 0.00006) { var cLon = (maxLon + minLon) / 2; minLon = cLon - 0.00003; maxLon = cLon + 0.00003; }
  if (maxLat - minLat < 0.00006) { var cLat = (maxLat + minLat) / 2; minLat = cLat - 0.00003; maxLat = cLat + 0.00003; }
  var X = function (lon) { return pad + (lon - minLon) / (maxLon - minLon) * (W - pad * 2); };
  var Y = function (lat) { return H - pad - (lat - minLat) / (maxLat - minLat) * (H - pad * 2); };
  var out = '<svg viewBox="0 0 ' + W + ' ' + H + '" preserveAspectRatio="xMidYMid slice" role="img">';
  out += '<defs><radialGradient id="mapGlow" cx="62%" cy="42%" r="72%"><stop offset="0" stop-color="#2E6F78" stop-opacity=".55"/><stop offset="1" stop-color="#0C1826" stop-opacity="1"/></radialGradient></defs>';
  out += '<rect width="' + W + '" height="' + H + '" fill="url(#mapGlow)"/>';
  for (var i = 0; i <= 8; i++) {
    var gx = pad * 0.5 + i * (W - pad) / 8;
    out += '<line x1="' + gx + '" y1="0" x2="' + gx + '" y2="' + H + '" stroke="rgba(255,255,255,.055)" stroke-width="1"/>';
  }
  for (var j = 0; j <= 6; j++) {
    var gy = pad * 0.5 + j * (H - pad) / 6;
    out += '<line x1="0" y1="' + gy + '" x2="' + W + '" y2="' + gy + '" stroke="rgba(255,255,255,.055)" stroke-width="1"/>';
  }
  out += '<path d="M-10 206 C70 160 118 212 190 184 S292 182 350 142" fill="none" stroke="rgba(79,209,197,.25)" stroke-width="10" opacity=".35"/>';
  out += '<path d="M-10 206 C70 160 118 212 190 184 S292 182 350 142" fill="none" stroke="rgba(79,209,197,.42)" stroke-width="1.4" stroke-dasharray="3 6"/>';
  out += '<path d="M24 12 C76 44 72 88 138 106 S244 132 302 236" fill="none" stroke="rgba(255,176,32,.16)" stroke-width="16" opacity=".32"/>';
  out += '<text x="22" y="188" fill="rgba(255,255,255,.22)" font-size="8" font-family="SF Mono, Consolas, monospace" letter-spacing="1.5">TRAIL ROAD</text>';
  out += '<text x="234" y="36" fill="rgba(255,255,255,.22)" font-size="8" font-family="SF Mono, Consolas, monospace" letter-spacing="1.5">VALLEY</text>';
  var coords = samples.map(function (s) { return X(s.longitude).toFixed(1) + ',' + Y(s.latitude).toFixed(1); }).join(' ');
  out += '<polyline points="' + coords + '" fill="none" stroke="rgba(255,176,32,.25)" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/>';
  out += '<polyline points="' + coords + '" fill="none" stroke="#FFB020" stroke-width="3.1" stroke-linecap="round" stroke-linejoin="round"/>';
  var first = samples[0], last = samples[samples.length - 1];
  var sx = X(first.longitude), sy = Y(first.latitude), ex = X(last.longitude), ey = Y(last.latitude);
  out += '<circle cx="' + sx.toFixed(1) + '" cy="' + sy.toFixed(1) + '" r="10" fill="#4FD1C5"/><text x="' + sx.toFixed(1) + '" y="' + (sy + 3.5).toFixed(1) + '" text-anchor="middle" fill="#061015" font-size="9.5" font-weight="800" font-family="' + 'system-ui, sans-serif' + '">A</text>';
  out += '<circle cx="' + ex.toFixed(1) + '" cy="' + ey.toFixed(1) + '" r="10" fill="#FFB020"/><text x="' + ex.toFixed(1) + '" y="' + (ey + 3.5).toFixed(1) + '" text-anchor="middle" fill="#1A1200" font-size="9.5" font-weight="800" font-family="' + 'system-ui, sans-serif' + '">B</text>';
  out += '<g transform="translate(' + (W - 28) + ' 28)"><circle r="13" fill="rgba(10,16,24,.55)" stroke="rgba(255,255,255,.14)"/><path d="M0 -8 4.5 4 0 1.4 -4.5 4Z" fill="#FFB020"/><text x="0" y="-17" text-anchor="middle" fill="rgba(255,255,255,.6)" font-size="7" font-weight="800">N</text></g>';
  out += '</svg>';
  return out;
}

function compassSVG(heading) {
  var c = 110, R = 86;
  var out = '<svg viewBox="0 0 220 220" style="width:220px;height:220px" role="img">';
  out += '<circle cx="110" cy="110" r="101" fill="rgba(27,38,51,.82)" stroke="rgba(255,255,255,.09)"/>';
  out += '<circle cx="110" cy="110" r="78" fill="none" stroke="rgba(255,255,255,.08)"/>';
  out += '<g transform="rotate(' + (-normHeading(heading)) + ' 110 110)">';
  for (var i = 0; i < 72; i++) {
    var a = (i * 5 - 90) * Math.PI / 180;
    var major = i % 18 === 0, medium = i % 6 === 0;
    var r1 = R - (major ? 17 : (medium ? 11 : 6)), r2 = R;
    var color = i === 0 ? '#FFB020' : (major ? 'rgba(255,255,255,.55)' : 'rgba(255,255,255,.25)');
    out += '<line x1="' + (110 + Math.cos(a) * r1).toFixed(1) + '" y1="' + (110 + Math.sin(a) * r1).toFixed(1) + '" x2="' + (110 + Math.cos(a) * r2).toFixed(1) + '" y2="' + (110 + Math.sin(a) * r2).toFixed(1) + '" stroke="' + color + '" stroke-width="' + (major ? 2.4 : (medium ? 1.5 : 1)).toFixed(1) + '" stroke-linecap="round"/>';
  }
  var cardinals = [['N', -90, 66, 17], ['E', 0, 65, 13], ['S', 90, 65, 13], ['W', 180, 65, 13]];
  cardinals.forEach(function (card) {
    var a = card[1] * Math.PI / 180, x = 110 + Math.cos(a) * card[2], y = 110 + Math.sin(a) * card[2];
    out += '<text x="' + x.toFixed(1) + '" y="' + (y + card[3] * 0.36).toFixed(1) + '" text-anchor="middle" font-size="' + card[3] + '" font-weight="800" fill="' + (card[0] === 'N' ? '#FFB020' : 'rgba(255,255,255,.82)') + '" font-family="system-ui, sans-serif">' + card[0] + '</text>';
  });
  out += '</g>';
  out += '<path d="M110 8 l6 11 h-12 Z" fill="#FFB020"/>';
  out += '<circle cx="110" cy="110" r="50" fill="#141C26" stroke="rgba(255,255,255,.09)"/>';
  out += '<text x="110" y="113" text-anchor="middle" font-size="30" font-weight="850" fill="#fff" font-family="system-ui, sans-serif">' + Math.round(normHeading(heading)) + '°</text>';
  out += '<text x="110" y="131" text-anchor="middle" font-size="8" font-weight="800" letter-spacing="1.6" fill="rgba(255,255,255,.42)" font-family="system-ui, sans-serif">HEADING</text>';
  out += '</svg>';
  return out;
}

/* ---------- detail viewer ---------- */
function detailHero(b) {
  var r = b.record;
  var isVideo = r.kind === 'video';
  return '<div class="detail-hero" onclick="openMedia()">' +
    '<img src="' + ASSETS.photo + '" alt="">' +
    '<div class="hero-shade"></div>' +
    '<div class="badge-row"><span class="media-chip">' + icon(isVideo ? 'video' : 'image') + (isVideo ? 'VIDEO' : 'PHOTO') + '</span>' +
    (r.source === 'simulated' ? '<span class="sim-chip">SIMULATED</span>' : '') + '</div>' +
    '<button class="iconbtn glass hero-btn" onclick="event.stopPropagation();openMedia()">' + icon('expand') + '</button>' +
    (isVideo ? '<div class="play-btn">' + icon('play') + '</div>' : '') +
    '</div>';
}
function detailTabsHTML(b) {
  var tabs = availableTabs(b);
  var meta = { overview: ['Overview', 'doc'], location: ['Location', 'mapPin'], heading: ['Heading', 'compass'], motion: ['Motion', 'activity'], files: ['Files', 'folder'] };
  return '<div class="tabs" id="tabs">' + tabs.map(function (t) {
    return '<button class="tabchip' + (state.detailTab === t ? ' active' : '') + '" onclick="setDetailTab(\'' + t + '\')">' + icon(meta[t][1]) + meta[t][0] + '</button>';
  }).join('') + '</div>';
}
function renderDetail() {
  var b = currentBundle(); if (!b) return '';
  var r = b.record, m = b.manifest;
  var html = navBar('Capture', 'backToLibrary', 'detailMenu');
  html += '<div class="page">';
  html += detailHero(b);
  html += '<h2 class="detail-title">' + esc(r.title) + '</h2>';
  html += '<div class="detail-meta"><span class="tag teal">' + icon('calendar') + esc(fmtDateTime(r.createdAt)) + '</span>' +
    (r.kind === 'video' ? '<span class="tag accent">' + icon('clock') + fmtDuration(r.durationSeconds) + '</span>' : '') +
    '<span class="tag sky">' + icon('box') + fmtBytes(r.zipByteSize) + '</span></div>';
  html += '<div class="detail-actions"><button class="btn primary"' + (state.lab.last ? '' : '') + ' onclick="savePhotosPreview()">' + icon('download') + 'Save ' + (r.kind === 'video' ? 'Video' : 'Photo') + ' to Photos</button>' +
    '<div class="btn-row"><button class="btn secondary" onclick="shareZipPreview()">' + icon('share') + 'Share ZIP</button>' +
    '<button class="btn accentsoft" onclick="shareMediaPreview()">' + icon(r.kind === 'video' ? 'video' : 'image') + 'Share ' + (r.kind === 'video' ? 'Video' : 'Photo') + '</button></div></div>';
  if (r.exportedToPhotosAt) html += '<div class="saved-line">' + icon('seal') + 'Saved to Photos · ' + esc(fmtDateTime(r.exportedToPhotosAt)) + '</div>';
  html += detailTabsHTML(b);
  html += '<div class="tab-body" id="tabBody">' + detailTabContent(b) + '</div>';
  html += '</div>';
  return html;
}
function detailTabContent(b) {
  if (state.detailTab === 'location') return locationTab(b);
  if (state.detailTab === 'heading') return headingTab(b);
  if (state.detailTab === 'motion') return motionTab(b);
  if (state.detailTab === 'files') return filesTab(b);
  return overviewTab(b);
}
function savePhotosPreview() { showToast('Saving to Photos is handled by the native app', 'image'); }
function shareZipPreview() { showToast('Share sheet is native. Use the ZIP files in artifacts/sample-captures in this repo.', 'share'); }
function shareMediaPreview() { showToast('Media sharing is handled by the native app', 'share'); }
function openMedia() {
  var b = currentBundle(); if (!b) return;
  var r = b.record;
  if (r.kind === 'video') {
    openModal(sheetHelper('Simulated video', r.mediaPath, '<div class="sheet-media"><video controls playsinline poster="' + ASSETS.thumb + '" src="' + ASSETS.video + '"></video></div>', 'H.264 · 540 × 960 · 20 fps · 4 s · generated by the demo media renderer.'));
  } else {
    openModal(sheetHelper('Simulated photo', r.mediaPath, '<div class="sheet-media"><img src="' + ASSETS.photo + '" alt="Simulated dusk landscape"></div>', 'JPEG · 1200 × 1600 · procedural scene generated by DemoMedia.'));
  }
}
function openRaw(encodedPath) {
  var path = decodeURIComponent(encodedPath);
  var b = currentBundle(); if (!b) return;
  var entry = allFileEntries(b).filter(function (f) { return f.path === path; })[0];
  var title = path.split('/').pop();
  var body = '', note = '';
  if (path.indexOf('media/') === 0) {
    if (b.record.kind === 'video') body = '<div class="sheet-media"><video controls playsinline poster="' + ASSETS.thumb + '" src="' + ASSETS.video + '"></video></div>';
    else body = '<div class="sheet-media"><img src="' + ASSETS.photo + '" alt=""></div>';
    note = 'Binary media file · ' + fmtBytes(entry ? entry.byteSize : 0);
  } else if (path === 'thumbnail.jpg') {
    body = '<div class="sheet-media"><img src="' + ASSETS.thumb + '" alt=""></div>';
    note = 'JPEG thumbnail · 360 × 480';
  } else if (b.rawFiles && b.rawFiles[path] != null) {
    body = '<pre class="raw">' + esc(b.rawFiles[path]) + '</pre>';
    note = 'UTF-8 text preview · ' + fmtBytes(entry ? entry.byteSize : 0) + ' in the ZIP. Long files are truncated in this preview.';
  } else {
    body = '<div class="empty-state">' + icon('doc') + 'No text preview is embedded for this file.</div>';
    note = 'Binary data file.';
  }
  openModal(sheetHelper(title, path, body, note));
}

function overviewTab(b) {
  var r = b.record, m = b.manifest, sum = m.summary || {};
  var totalRecords = (m.files || []).reduce(function (n, f) { return n + (f.recordCount || 0); }, 0);
  var html = '<div class="grid2 overview-tiles">' +
    statsTile('box', 'ZIP ARCHIVE', fmtBytes(r.zipByteSize), '', 'var(--accent)') +
    statsTile(m.kind === 'video' ? 'video' : 'image', 'MEDIA FILE', fmtBytes(m.media.byteSize), '', 'var(--teal)') +
    statsTile('doc', 'DATA RECORDS', String(totalRecords), '', 'var(--sky)') +
    statsTile('clock', 'CAPTURE WINDOW', fmtFixed(m.window.durationSeconds != null ? m.window.durationSeconds : ((Date.parse(m.window.end) - Date.parse(m.window.start)) / 1000), 2), 's', 'var(--violet)') + '</div>';

  html += '<div class="card tight"><div class="section-head"><div><div class="eyebrow">CAPTURE DETAILS</div></div></div>';
  html += kvRow('Created', fmtDateTime(m.createdAt), 'calendar') + kvRow('Media type', m.kind === 'video' ? 'Video' : 'Photo', 'camera') +
    kvRow('Source', m.source === 'simulated' ? 'Simulated feed' : 'Device hardware', m.source === 'simulated' ? 'sparkles' : 'phone') +
    kvRow('Device', m.device.model, 'phone') + kvRow('System', m.device.systemName + ' ' + m.device.systemVersion, 'sliders') +
    kvRow('App version', m.device.appVersion + ' (' + m.device.appBuild + ')', 'app');
  if (m.camera) html += kvRow('Camera', (m.camera.position || '').charAt(0).toUpperCase() + (m.camera.position || '').slice(1) + ' ' + m.camera.lens + ' · ' + fmtZoom(m.camera.zoomFactor) + ' · flash ' + m.camera.flashMode, 'compass');
  if (m.media.durationSeconds != null) html += kvRow('Media duration', fmtDuration(m.media.durationSeconds), 'clock');
  if (m.media.pixelWidth != null && m.media.pixelHeight != null) html += kvRow('Media dimensions', m.media.pixelWidth + ' × ' + m.media.pixelHeight, 'grid');
  html += '<div class="divider"></div>' + kvRow('Window start (UTC)', m.window.start, 'timer', true) + kvRow('Shutter (UTC)', m.window.shutter, 'camera', true) + kvRow('Window end (UTC)', m.window.end, 'timer', true);
  if (m.notes) html += '<div class="divider"></div><div class="tiny">' + esc(m.notes) + '</div>';
  html += '</div>';

  html += '<div class="card tight"><div class="section-head"><div><div class="eyebrow">RECORDER TOGGLES</div><div class="sub">Only data from enabled recorders is packaged into this ZIP.</div></div></div>';
  function toggleRow(iconName, tint, title, on, detail) {
    return '<div class="setrow"><div class="icon-tile" style="color:' + (on ? tint : 'var(--text3)') + ';background:rgba(255,255,255,.06)">' + icon(iconName) + '</div>' +
      '<div class="st-body"><div class="st-title">' + title + '</div><div class="st-desc">' + detail + '</div></div><span class="tag ' + (on ? '' : 'line') + '" style="' + (on ? 'color:' + tint : '') + '">' + (on ? 'ON' : 'OFF') + '</span></div>';
  }
  var locCount = 0, headingCount = sum.orientation ? sum.orientation.headingSampleCount : 0, oriCount = sum.orientation ? sum.orientation.orientationSampleCount : 0, sensorCount = sum.sensors ? sum.sensors.sampleCount : 0;
  (m.files || []).forEach(function (f) { if (f.role === 'location-csv') locCount = f.recordCount || 0; });
  html += toggleRow('mapPin', 'var(--teal)', 'GPS location', m.options.recordLocation, m.options.recordLocation ? locCount + ' fixes' : 'Disabled') +
    toggleRow('compass', 'var(--sky)', 'Orientation & bearing', m.options.recordOrientation, m.options.recordOrientation ? headingCount + ' headings · ' + oriCount + ' attitude samples' : 'Disabled') +
    toggleRow('activity', 'var(--violet)', 'Motion sensors', m.options.recordSensors, m.options.recordSensors ? sensorCount + ' samples at ' + fmtFixed(m.options.sensorSampleRateHz, 0) + ' Hz' : 'Disabled') +
    toggleRow('video', 'var(--danger)', 'Video mode', m.kind === 'video', m.kind === 'video' ? 'Recorded clip' : 'Photo mode (default)');
  html += '</div>';

  if (m.simulation) {
    var sim = m.simulation;
    html += '<div class="card accentline"><div class="row" style="gap:8px;margin-bottom:8px"><span style="color:var(--accent);display:inline-flex">' + icon('sparkles') + '</span><span class="eyebrow" style="color:var(--accent)">SIMULATED DATA</span></div>' +
      '<div class="tiny" style="margin-bottom:8px;color:var(--text2);font-size:11.5px">Synthetic camera scene and sensor streams generated by FieldCam’s deterministic simulator. Values look realistic but are not real-world measurements.</div>' +
      kvRow('Scenario', scenarioName(sim.scenario), 'mapPin') + kvRow('Seed', String(sim.seed), 'grid', true) + kvRow('Sample rate', fmtFixed(sim.sampleRateHz, 0) + ' Hz', 'activity') +
      kvRow('Noise scale', fmtFixed(sim.noiseScale, 2), 'waveform') + kvRow('Base coordinate', fmtCoord(sim.baseLatitude, true) + ', ' + fmtCoord(sim.baseLongitude, false), 'crosshair') + kvRow('Generator', 'Simulator ' + sim.generatorVersion, 'sliders') + '</div>';
  }

  html += '<div class="eyebrow" style="margin:2px 0 9px">DATA SUMMARY</div>';
  if (sum.location) {
    var L = sum.location;
    html += summaryCard('Location', 'mapPin', 'var(--teal)', [
      ['Fixes', String(L.sampleCount)], ['Distance travelled', fmtFixed(L.distanceMeters, 1) + ' m'], ['Mean speed', fmtFixed(L.meanSpeedMetersPerSecond, 2) + ' m/s'], ['Max speed', fmtFixed(L.maxSpeedMetersPerSecond, 2) + ' m/s'],
      ['Start', fmtCoord(L.start.latitude, true) + ', ' + fmtCoord(L.start.longitude, false)], ['End', fmtCoord(L.end.latitude, true) + ', ' + fmtCoord(L.end.longitude, false)],
      ['Start altitude', fmtFixed(L.start.altitude, 1) + ' m (±' + fmtFixed(L.start.verticalAccuracy, 1) + ' m)']
    ]);
  }
  if (sum.orientation) {
    var O = sum.orientation;
    html += summaryCard('Orientation & bearing', 'compass', 'var(--sky)', [
      ['Heading samples', String(O.headingSampleCount)], ['Attitude samples', String(O.orientationSampleCount)],
      ['Start heading', O.startHeadingDegrees != null ? fmtFixed(O.startHeadingDegrees, 1) + '°' : '—'], ['End heading', O.endHeadingDegrees != null ? fmtFixed(O.endHeadingDegrees, 1) + '°' : '—'],
      ['Heading travel', fmtFixed(O.headingTravelDegrees, 1) + '°'], ['Mean roll / pitch', fmtSigned(O.rollMeanDegrees, 1) + '° / ' + fmtSigned(O.pitchMeanDegrees, 1) + '°'],
      ['Roll / pitch swing', fmtFixed(O.rollPeakToPeakDegrees, 1) + '° / ' + fmtFixed(O.pitchPeakToPeakDegrees, 1) + '°'], ['Dominant posture', postureName(O.dominantPosture)]
    ]);
  }
  if (sum.sensors) {
    var S = sum.sensors;
    var P = S.pressureHectopascals;
    html += summaryCard('Motion sensors', 'activity', 'var(--violet)', [
      ['Samples', String(S.sampleCount)], ['Effective rate', fmtFixed(S.effectiveSampleRateHz, 2) + ' Hz'], ['Peak acceleration', fmtFixed(S.accelerationMagnitudePeakG, 3) + ' g'], ['RMS acceleration', fmtFixed(S.accelerationMagnitudeRMSG, 3) + ' g'],
      ['Peak rotation rate', fmtFixed(S.rotationRateMagnitudePeakRadS, 3) + ' rad/s'], ['Mean magnetic field', fmtFixed(S.magneticFieldMagnitudeMeanMicrotesla, 1) + ' µT'],
      ['Pressure', P && P.count > 0 ? fmtFixed(P.mean, 2) + ' hPa (' + fmtFixed(P.min, 2) + '–' + fmtFixed(P.max, 2) + ')' : 'No barometer data']
    ]);
  }

  html += '<div class="card tight"><div class="section-head"><div><div class="eyebrow">INTEGRITY</div></div></div>' +
    kvRow('ZIP archive', fmtBytes(r.zipByteSize), 'box') + kvRow('Media content type', m.media.contentType, 'doc') + kvRow('Manifest schema', 'v' + m.schemaVersion + ' · ' + m.generator, 'doc') +
    '<div style="font-size:11px;font-weight:700;color:var(--text2);margin-top:8px">Media SHA-256</div>' +
    '<div class="mono" style="font-size:11px;line-height:1.5;color:var(--teal);word-break:break-all;margin-top:3px">' + esc(m.media.sha256) + '</div>' +
    '<div class="tiny" style="margin-top:8px">Every file hash is stored in manifest.json inside the ZIP. The viewer checks CRC-32 and sizes each time the archive is opened.</div></div>';
  return html;
}

function locationTab(b) {
  var items = b.location || [], L = (b.manifest.summary || {}).location || {};
  if (!items.length) return emptyTab('mapPin', 'No GPS samples', 'The GPS toggle was on, but no location fixes were recorded in this capture window. Check Location permission and wait for a fix outdoors.');
  var html = '<div class="section-head"><div><div class="eyebrow" style="text-transform:none;font-size:12px;letter-spacing:1.2px">GPS TRACK</div><div class="sub">' + items.length + ' fixes in the capture data window</div></div></div>';
  html += '<div class="map-card">' + mapSVG(items) + '<div class="map-label">GPS TRACK · ' + items.length + ' FIXES</div><div class="map-legend"><span class="tag teal">' + icon('mapPin') + 'Start A</span><span class="tag accent">' + icon('crosshair') + 'End B</span></div></div>';
  var dist = L.distanceMeters != null ? L.distanceMeters : 0;
  var distVal = dist >= 1000 ? fmtFixed(dist / 1000, 2) : fmtFixed(dist, 1);
  html += '<div class="grid2 stat-tile-grid">' +
    statsTile('ruler', 'DISTANCE', distVal, dist >= 1000 ? 'km' : 'm', 'var(--teal)') +
    statsTile('speedometer', 'MAX SPEED', fmtFixed(L.maxSpeedMetersPerSecond || 0, 2), 'm/s', 'var(--accent)') +
    statsTile('navigation', 'MEAN SPEED', fmtFixed(L.meanSpeedMetersPerSecond || 0, 2), 'm/s', 'var(--sky)') +
    statsTile('mapPin', 'FIXES', String(items.length), '', 'var(--violet)') + '</div>';
  if (items.length > 1) {
    html += chartCard('Altitude profile', 'meters (MSL)', [makeSeries('Altitude', 'var(--teal)', items, function (s) { return s.altitude; })]);
    html += chartCard('Ground speed', 'm/s', [makeSeries('Speed', 'var(--accent)', items, function (s) { return Math.max(0, s.speed); })]);
  }
  var first = items[0], last = items[items.length - 1];
  var rows = [
    ['Start coordinate', fmtCoord(first.latitude, true) + ', ' + fmtCoord(first.longitude, false)],
    ['End coordinate', fmtCoord(last.latitude, true) + ', ' + fmtCoord(last.longitude, false)],
    ['Start altitude', fmtFixed(first.altitude, 2) + ' m'], ['End altitude', fmtFixed(last.altitude, 2) + ' m'],
    ['Start accuracy', '±' + fmtFixed(first.horizontalAccuracy, 1) + ' m horiz · ±' + fmtFixed(first.verticalAccuracy, 1) + ' m vert'],
    ['Speed (first / last)', fmtFixed(Math.max(0, first.speed), 2) + ' / ' + fmtFixed(Math.max(0, last.speed), 2) + ' m/s'],
    ['Course (first / last)', (first.course >= 0 ? fmtFixed(first.course, 1) + '°' : '—') + ' / ' + (last.course >= 0 ? fmtFixed(last.course, 1) + '°' : '—')],
    ['First fix (UTC)', first.timestamp], ['Last fix (UTC)', last.timestamp]
  ];
  if (L.minLatitude != null) rows.push(['Latitude range', fmtFixed(L.minLatitude, 6) + ' … ' + fmtFixed(L.maxLatitude, 6)]);
  if (L.minLongitude != null) rows.push(['Longitude range', fmtFixed(L.minLongitude, 6) + ' … ' + fmtFixed(L.maxLongitude, 6)]);
  html += summaryCard('Track summary', 'mapPin', 'var(--teal)', rows);
  return html;
}

function headingTab(b) {
  var ori = b.orientations || [], headings = b.headings || [], O = (b.manifest.summary || {}).orientation || {};
  if (!ori.length && !headings.length) return emptyTab('compass', 'No orientation samples', 'The orientation toggle was on, but no compass or attitude readings were recorded in this capture window.');
  var lastOri = ori.length ? ori[ori.length - 1] : null;
  var lastHeading = headings.length ? headings[headings.length - 1] : null;
  var finalHeading = 0;
  if (lastOri) finalHeading = lastOri.trueHeadingDegrees != null ? lastOri.trueHeadingDegrees : (lastOri.magneticHeadingDegrees != null ? lastOri.magneticHeadingDegrees : (lastOri.yawDegrees || 0));
  else if (lastHeading) finalHeading = lastHeading.trueHeading != null ? lastHeading.trueHeading : lastHeading.magneticHeading;
  var html = '<div class="section-head"><div><div class="eyebrow" style="text-transform:none;font-size:12px;letter-spacing:1.2px">ORIENTATION &amp; BEARING</div><div class="sub">Compass heading, roll, pitch and physical posture</div></div></div>';
  html += '<div class="compass-card">' + compassSVG(finalHeading) + '<div class="att-row">' +
    '<div class="att"><div class="al">ROLL</div><div class="av">' + esc(fmtSigned(lastOri ? lastOri.rollDegrees : (O.rollMeanDegrees || 0), 1)) + '<small>°</small></div></div>' +
    '<div class="att"><div class="al">PITCH</div><div class="av">' + esc(fmtFixed(lastOri ? lastOri.pitchDegrees : (O.pitchMeanDegrees || 0), 1)) + '<small>°</small></div></div>' +
    '<div class="att"><div class="al">POSTURE</div><div class="av" style="font-size:12.5px">' + esc(postureName(lastOri ? lastOri.posture : (O.dominantPosture || 'unknown'))) + '</div></div></div></div>';
  html += '<div class="grid2 stat-tile-grid">' +
    statsTile('navigation', 'HEADING TRAVEL', fmtFixed(O.headingTravelDegrees || 0, 0), '°', 'var(--sky)') +
    statsTile('refresh', 'ROLL SWING', fmtFixed(O.rollPeakToPeakDegrees || 0, 1), '°', 'var(--accent)') +
    statsTile('activity', 'PITCH SWING', fmtFixed(O.pitchPeakToPeakDegrees || 0, 1), '°', 'var(--teal)') +
    statsTile('compass', 'ATTITUDE SAMPLES', String(ori.length), '', 'var(--violet)') + '</div>';

  var xs = [], ys = [];
  if (ori.length > 1) {
    var base = Date.parse(ori[0].timestamp);
    ori.forEach(function (o) { xs.push((Date.parse(o.timestamp) - base) / 1000); ys.push(o.trueHeadingDegrees != null ? o.trueHeadingDegrees : (o.magneticHeadingDegrees != null ? o.magneticHeadingDegrees : (o.yawDegrees || 0))); });
  } else if (headings.length > 1) {
    var baseH = Date.parse(headings[0].timestamp);
    headings.forEach(function (h) { xs.push((Date.parse(h.timestamp) - baseH) / 1000); ys.push(h.trueHeading != null ? h.trueHeading : h.magneticHeading); });
  }
  if (xs.length > 1) {
    var unwrapped = unwrapHeadings(ys);
    var points = [];
    var step = Math.max(1, Math.ceil(xs.length / 90));
    for (var i = 0; i < xs.length; i += step) points.push({ x: xs[i], y: unwrapped[i] });
    if ((xs.length - 1) % step !== 0) points.push({ x: xs[xs.length - 1], y: unwrapped[unwrapped.length - 1] });
    html += chartCard('Heading over time', 'degrees (unwrapped)', [{ name: 'Heading', color: 'var(--sky)', points: points }], 'Unwrapped clockwise heading; final value ' + fmtFixed(finalHeading, 0) + '° (true north when available).');
  }
  if (ori.length > 1) {
    html += chartCard('Roll & pitch', 'degrees', [makeSeries('Roll', 'var(--accent)', ori, function (o) { return o.rollDegrees; }), makeSeries('Pitch', 'var(--teal)', ori, function (o) { return o.pitchDegrees; })]);
  }
  var rows = [['Heading samples (CoreLocation)', String(O.headingSampleCount || 0)], ['Attitude samples (CoreMotion)', String(O.orientationSampleCount || 0)],
    ['Start heading', O.startHeadingDegrees != null ? fmtFixed(O.startHeadingDegrees, 1) + '°' : '—'], ['End heading', O.endHeadingDegrees != null ? fmtFixed(O.endHeadingDegrees, 1) + '°' : '—']];
  if (lastHeading) {
    rows.push(['Final true heading', lastHeading.trueHeading != null ? fmtFixed(lastHeading.trueHeading, 1) + '°' : '—']);
    rows.push(['Final magnetic heading', fmtFixed(lastHeading.magneticHeading, 1) + '°']);
    rows.push(['Heading accuracy', lastHeading.accuracy >= 0 ? '±' + fmtFixed(lastHeading.accuracy, 1) + '°' : '—']);
  } else if (lastOri) {
    rows.push(['Final true heading', lastOri.trueHeadingDegrees != null ? fmtFixed(lastOri.trueHeadingDegrees, 1) + '°' : '—']);
    rows.push(['Final magnetic heading', lastOri.magneticHeadingDegrees != null ? fmtFixed(lastOri.magneticHeadingDegrees, 1) + '°' : '—']);
    rows.push(['Heading accuracy', lastOri.headingAccuracyDegrees != null ? '±' + fmtFixed(lastOri.headingAccuracyDegrees, 1) + '°' : '—']);
  }
  rows.push(['Heading travel (unwrapped)', fmtFixed(O.headingTravelDegrees || 0, 1) + '°'], ['Mean roll / pitch', fmtSigned(O.rollMeanDegrees || 0, 2) + '° / ' + fmtSigned(O.pitchMeanDegrees || 0, 2) + '°'],
    ['Roll peak-to-peak', fmtFixed(O.rollPeakToPeakDegrees || 0, 2) + '°'], ['Pitch peak-to-peak', fmtFixed(O.pitchPeakToPeakDegrees || 0, 2) + '°'], ['Dominant posture', postureName(O.dominantPosture || 'unknown')]);
  html += summaryCard('Bearing summary', 'compass', 'var(--sky)', rows);
  return html;
}

function motionTab(b) {
  var items = b.sensors || [], S = (b.manifest.summary || {}).sensors || null;
  if (!items.length) return emptyTab('activity', 'No sensor samples', 'The sensor toggle was on, but no motion samples were recorded in this capture window. CoreMotion may be unavailable on this device or simulator.');
  var html = '<div class="section-head"><div><div class="eyebrow" style="text-transform:none;font-size:12px;letter-spacing:1.2px">MOTION &amp; ENVIRONMENT</div><div class="sub">' + items.length + ' samples at ' + fmtFixed(S ? S.effectiveSampleRateHz : 0, 1) + ' Hz effective rate</div></div></div>';
  html += '<div class="grid2 stat-tile-grid">' +
    statsTile('flash', 'PEAK ACCEL', fmtFixed(S ? S.accelerationMagnitudePeakG : 0, 3), 'g', 'var(--accent)') +
    statsTile('activity', 'RMS ACCEL', fmtFixed(S ? S.accelerationMagnitudeRMSG : 0, 3), 'g', 'var(--teal)') +
    statsTile('refresh', 'PEAK ROTATION', fmtFixed(S ? S.rotationRateMagnitudePeakRadS : 0, 2), 'rad/s', 'var(--sky)') +
    statsTile('compass', 'MEAN FIELD', fmtFixed(S ? S.magneticFieldMagnitudeMeanMicrotesla : 0, 1), 'µT', 'var(--violet)') + '</div>';
  html += chartCard('User acceleration', 'g (gravity removed)', [
    makeSeries('X', 'var(--accent)', items, function (s) { return s.userAccelerationXG; }),
    makeSeries('Y', 'var(--teal)', items, function (s) { return s.userAccelerationYG; }),
    makeSeries('Z', 'var(--sky)', items, function (s) { return s.userAccelerationZG; })
  ]);
  html += chartCard('Rotation rate', 'rad/s', [
    makeSeries('X', 'var(--accent)', items, function (s) { return s.rotationRateXRadS; }),
    makeSeries('Y', 'var(--teal)', items, function (s) { return s.rotationRateYRadS; }),
    makeSeries('Z', 'var(--sky)', items, function (s) { return s.rotationRateZRadS; })
  ]);
  html += chartCard('Gravity vector', 'g', [
    makeSeries('X', 'var(--accent)', items, function (s) { return s.gravityXG; }),
    makeSeries('Y', 'var(--teal)', items, function (s) { return s.gravityYG; }),
    makeSeries('Z', 'var(--sky)', items, function (s) { return s.gravityZG; })
  ]);
  html += chartCard('Magnetic field', 'microtesla (µT)', [
    makeSeries('X', 'var(--accent)', items, function (s) { return s.magneticFieldXMicrotesla; }),
    makeSeries('Y', 'var(--teal)', items, function (s) { return s.magneticFieldYMicrotesla; }),
    makeSeries('Z', 'var(--sky)', items, function (s) { return s.magneticFieldZMicrotesla; })
  ]);
  var pressureSeries = makeSeries('Pressure', 'var(--violet)', items, function (s) { return s.pressureHectopascals; });
  if (pressureSeries.points.length > 1) html += chartCard('Barometric pressure', 'hPa', [pressureSeries]);
  var last = items[items.length - 1];
  var rows = [['Sample count', String(items.length)]];
  if (S) {
    rows.push(['Duration (sensor span)', fmtFixed(S.durationSeconds, 3) + ' s'], ['Effective sample rate', fmtFixed(S.effectiveSampleRateHz, 2) + ' Hz'],
      ['Peak acceleration', fmtFixed(S.accelerationMagnitudePeakG, 4) + ' g'], ['RMS acceleration', fmtFixed(S.accelerationMagnitudeRMSG, 4) + ' g'],
      ['Peak rotation rate', fmtFixed(S.rotationRateMagnitudePeakRadS, 4) + ' rad/s'], ['RMS rotation rate', fmtFixed(S.rotationRateMagnitudeRMSRadS, 4) + ' rad/s'],
      ['Mean magnetic magnitude', fmtFixed(S.magneticFieldMagnitudeMeanMicrotesla, 2) + ' µT']);
    if (S.pressureHectopascals && S.pressureHectopascals.count > 0) rows.push(['Pressure min / mean / max', fmtFixed(S.pressureHectopascals.min, 2) + ' / ' + fmtFixed(S.pressureHectopascals.mean, 2) + ' / ' + fmtFixed(S.pressureHectopascals.max, 2) + ' hPa']);
    else rows.push(['Pressure', 'Not available (no barometer data)']);
    if (S.relativeAltitudeMeters && S.relativeAltitudeMeters.count > 0) rows.push(['Relative altitude range', fmtFixed(S.relativeAltitudeMeters.min, 2) + ' … ' + fmtFixed(S.relativeAltitudeMeters.max, 2) + ' m']);
  }
  if (last && last.magneticFieldAccuracy != null) rows.push(['Magnetometer accuracy (last)', last.magneticFieldAccuracy === 2 ? 'High (calibrated)' : last.magneticFieldAccuracy === 1 ? 'Medium' : last.magneticFieldAccuracy === 0 ? 'Low' : 'Unknown']);
  html += summaryCard('Sensor summary', 'activity', 'var(--violet)', rows);
  if (S) {
    function rangeText(stats, d) {
      if (!stats || !stats.count) return '—';
      return 'min ' + fmtFixed(stats.min, d) + ' · max ' + fmtFixed(stats.max, d) + ' · mean ' + fmtFixed(stats.mean, d);
    }
    html += summaryCard('Channel statistics', 'grid', 'var(--teal)', [
      ['User accel X (g)', rangeText(S.userAccelerationXG, 3)], ['User accel Y (g)', rangeText(S.userAccelerationYG, 3)], ['User accel Z (g)', rangeText(S.userAccelerationZG, 3)],
      ['Gravity X (g)', rangeText(S.gravityXG, 4)], ['Gravity Y (g)', rangeText(S.gravityYG, 4)], ['Gravity Z (g)', rangeText(S.gravityZG, 4)],
      ['Gyro X (rad/s)', rangeText(S.rotationRateXRadS, 4)], ['Gyro Y (rad/s)', rangeText(S.rotationRateYRadS, 4)], ['Gyro Z (rad/s)', rangeText(S.rotationRateZRadS, 4)],
      ['Mag X (µT)', rangeText(S.magneticFieldXMicrotesla, 1)], ['Mag Y (µT)', rangeText(S.magneticFieldYMicrotesla, 1)], ['Mag Z (µT)', rangeText(S.magneticFieldZMicrotesla, 1)]
    ]);
  }
  return html;
}

function filesTab(b) {
  return '<div class="section-head"><div><div class="eyebrow" style="text-transform:none;font-size:12px;letter-spacing:1.2px">ARCHIVE CONTENTS</div><div class="sub">' + allFileEntries(b).length + ' files · tap a file to preview its raw contents or share it</div></div></div>' +
    '<div class="file-list">' + fileListHTML(b) + '</div>';
}

/* ---------- boot ---------- */
function boot() {
  if (typeof ensureTab === 'function') ensureTab();
  var checks = DATA.verification || {};
  setText('statHarness', checks.harnessChecks ? String(checks.harnessChecks) : '—');
  setText('statValidator', checks.validatorChecks ? String(checks.validatorChecks) : '—');
  setText('statTests', checks.unitTests ? String(checks.unitTests) : '—');
  var infoCapture = $('infoCapture');
  if (infoCapture) infoCapture.textContent = DATA.totals.captures + ' captures';
  render();
  if (!STILL) {
    setInterval(function () {
      state.liveTick += 1;
      updateLive();
    }, 200);
  }
  window.__previewReady = true;
}
if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', boot);
else boot();
