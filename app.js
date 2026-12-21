// 横瀬の札所はどこに建つ？ — YOKOZE Atlas 2026 / MORIGAWA 流域マップ v0.2.0
(() => {
  const V = 'v0.2.0';
  const YEARS = ['1976', '2021'];
  const DATA = {
    temples: `data/YOKOZEatlas2026_morigawa_temples_${V}.geojson`,
    summary: `data/YOKOZEatlas2026_morigawa_temples_summary_${V}.json`,
    landuse: (y) => `data/YOKOZEatlas2026_morigawa_landuse100m_${y}_${V}.geojson`,
    watershed: 'data/YOKOZEriverWatershed.geojson',
    town: 'data/YokozeTownBoundary_OSM.geojson'
  };
  // 共通7分類
  const LU = [
    ['rice', '田', '#f1df6b'],
    ['farm', '畑など', '#d7a94e'],
    ['forest', '森林', '#2f7a46'],
    ['waste', '荒地', '#a88f72'],
    ['built', '建物用地', '#d8584e'],
    ['water', '河川・湖沼', '#4f9fd3'],
    ['other', '道路・その他', '#b9b2a8']
  ];
  const POS = {
    '山の寺社': { cls: 'p-mount', color: '#1f6b3a' },
    '境目の寺社': { cls: 'p-edge', color: '#e08a00' },
    '里の寺社': { cls: 'p-sato', color: '#7a3fa0' }
  };
  const R = 300;
  const HOME = { center: [139.118, 35.978], zoom: 12.6 };
  const LU_OPACITY = 0.5;

  let year = '2021';
  let feats = [];
  let summary = null;

  const map = new maplibregl.Map({
    container: 'map',
    ...HOME,
    maxPitch: 75,
    hash: true,
    attributionControl: false,
    style: {
      version: 8,
      projection: { type: 'globe' },
      sources: {
        pale: { type: 'raster', tiles: ['https://cyberjapandata.gsi.go.jp/xyz/pale/{z}/{x}/{y}.png'], tileSize: 256, maxzoom: 18,
          attribution: '<a href="https://maps.gsi.go.jp/development/ichiran.html" target="_blank">地理院タイル</a>' },
        hillshade: { type: 'raster', tiles: ['https://cyberjapandata.gsi.go.jp/xyz/hillshademap/{z}/{x}/{y}.png'], tileSize: 256, minzoom: 2, maxzoom: 16 }
      },
      layers: [
        { id: 'bg', type: 'background', paint: { 'background-color': '#f3efe7' } },
        { id: 'base-pale', type: 'raster', source: 'pale' },
        { id: 'hillshade', type: 'raster', source: 'hillshade', paint: { 'raster-opacity': 0.22 } }
      ]
    }
  });
  map.addControl(new maplibregl.NavigationControl({ visualizePitch: true }), 'top-right');
  map.addControl(new maplibregl.ScaleControl({ unit: 'metric' }), 'bottom-right');
  map.addControl(new maplibregl.AttributionControl({
    compact: true,
    customAttribution: '国土数値情報（土地利用細分メッシュ 1976・2021）を加工 / Wikidata / YOKOZE Atlas 2026'
  }));
  // 引いた縮尺ではラベルを隠す（選択中・ホバー中は表示）
  const syncLabels = () => map.getContainer().classList.toggle('hide-labels', map.getZoom() < 14.6);
  map.on('zoom', syncLabels);
  syncLabels();

  const getJSON = (u) => fetch(u).then((r) => { if (!r.ok) throw new Error(`${u} ${r.status}`); return r.json(); });
  const fmt = (v) => (v == null ? '–' : Number(v).toFixed(1));
  const mean = (a) => (a.length ? a.reduce((s, v) => s + v, 0) / a.length : null);
  const label = (p) => (p.fudasho ? `札所${p.fudasho}番 ${p.name}` : p.name);
  const sortKey = (p) => (p.fudasho ? p.fudasho : p.kind === '寺院' ? 100 : 200) - p.forest_pct_2021 / 1000;
  const pos = (p, y = year) => POS[p[`position_${y}`]] || POS['境目の寺社'];

  function circle(lon, lat, r, n = 64) {
    const ring = [];
    const mLat = 111132.92 - 559.82 * Math.cos(2 * lat * Math.PI / 180);
    const mLon = 111412.84 * Math.cos(lat * Math.PI / 180);
    for (let i = 0; i <= n; i++) {
      const a = (i / n) * 2 * Math.PI;
      ring.push([lon + (r * Math.cos(a)) / mLon, lat + (r * Math.sin(a)) / mLat]);
    }
    return ring;
  }

  // ---------- 読み込み ----------
  Promise.all([getJSON(DATA.temples), getJSON(DATA.summary)]).then(([t, s]) => {
    feats = t.features.slice().sort((a, b) => sortKey(a.properties) - sortKey(b.properties));
    summary = s;
    document.getElementById('nocoord').textContent = s.no_coordinates_in_wikidata.length
      ? `・Wikidata に座標が無いため未表示：${s.no_coordinates_in_wikidata.join('、')}` : '';
    document.getElementById('lg-items').innerHTML = LU.map(([, n, c]) => `<div><i style="background:${c}"></i>${n}</div>`).join('');
    renderPanel();
    const addData = () => Promise.all([...YEARS.map((y) => getJSON(DATA.landuse(y))), getJSON(DATA.watershed), getJSON(DATA.town)])
      .then(([lu1976, lu2021, ws, town]) => {
        const color = ['match', ['get', 'c'], ...LU.flatMap(([k, , c]) => [k, c]), '#cccccc'];
        [['1976', lu1976], ['2021', lu2021]].forEach(([y, data]) => {
          map.addSource(`lu-${y}`, { type: 'geojson', data });
          map.addLayer({
            id: `lu-${y}`, type: 'fill', source: `lu-${y}`,
            paint: { 'fill-color': color, 'fill-antialias': false, 'fill-opacity': y === year ? LU_OPACITY : 0, 'fill-opacity-transition': { duration: 450 } }
          });
        });
        map.addSource('town', { type: 'geojson', data: town });
        map.addLayer({ id: 'town', type: 'line', source: 'town', paint: { 'line-color': '#3a3530', 'line-width': 1.2, 'line-dasharray': [4, 2], 'line-opacity': 0.7 } });
        map.addSource('watershed', { type: 'geojson', data: ws });
        map.addLayer({ id: 'watershed', type: 'line', source: 'watershed', paint: { 'line-color': '#1565c0', 'line-width': 3, 'line-opacity': 0.85 } });
        map.addSource('buffer', { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
        map.addLayer({ id: 'buffer-fill', type: 'fill', source: 'buffer', paint: { 'fill-color': ['get', 'color'], 'fill-opacity': 0.1 } });
        map.addLayer({ id: 'buffer-line', type: 'line', source: 'buffer', paint: { 'line-color': ['get', 'color'], 'line-width': 3, 'line-dasharray': [2, 1] } });
        addMarkers();
      }).catch(showError);
    if (map.isStyleLoaded()) addData(); else map.once('load', addData);
  }).catch(showError);

  function showError(e) {
    console.error(e);
    const d = document.createElement('div');
    d.className = 'card';
    d.innerHTML = `<b>データを読み込めませんでした。</b><p class="note">ローカルで開く場合は HTTP サーバー経由で開いてください。(${e.message})</p>`;
    document.getElementById('panel').prepend(d);
  }

  // ---------- パネル ----------
  function renderPanel() {
    document.querySelectorAll('[data-yr]').forEach((el) => (el.textContent = `${year}年`));
    document.querySelectorAll('[data-yr-num]').forEach((el) => (el.textContent = year));
    const s = summary.years[year];
    const rows = [
      ['札所（5〜10番）', s.fudasho_forest_pct_mean, 'fudasho', `${summary.fudasho_count}寺`],
      ['札所以外のお寺', s.non_fudasho_temples_forest_pct_mean, 'other', `${summary.non_fudasho_temples_count}寺`],
      ['町の建物用地', s.baseline_town_buildings.mean, 'base', `${s.baseline_town_buildings.n}マス（比較用）`]
    ];
    const bars = document.getElementById('bars');
    if (!bars.children.length) {
      bars.innerHTML = rows.map(([name, , cls, n]) => `
        <div class="bar-row"><div>${name}<small>${n}</small></div>
          <div class="bar-track"><div class="bar-fill ${cls}" style="width:0"></div></div>
          <div class="bar-val"></div></div>`).join('');
    }
    rows.forEach(([, v, , n], i) => {
      const row = bars.children[i];
      row.querySelector('small').textContent = n;
      row.querySelector('.bar-fill').style.width = `${Math.min(100, v)}%`;
      row.querySelector('.bar-val').textContent = `${fmt(v)}%`;
    });

    const fud = feats.filter((f) => f.properties.fudasho).map((f) => f.properties);
    const farm = mean(fud.map((p) => p[`farm_pct_${year}`]));
    const built = mean(fud.map((p) => p[`building_pct_${year}`]));
    document.getElementById('finding').innerHTML = year === '2021'
      ? `札所以外のお寺は、町の建物用地より森林が多い<b>里と山の境目</b>に建っています。札所は森林が少なく、<b>里の中</b>です。札所の周りは今、<b>建物用地が平均${fmt(built)}%</b>を占めています。`
      : `50年前も同じ傾向で、札所は<b>里の中</b>にありました。ただし当時の札所の周りは<b>田畑が平均${fmt(farm)}%</b>で、建物用地は${fmt(built)}%でした。里の中身が田畑から住宅へ変わったことがわかります。`;

    const ul = document.getElementById('list');
    ul.innerHTML = feats.map((f) => {
      const p = f.properties;
      return `<li data-qid="${p.qid}" class="${p.qid === selected ? 'active' : ''}">${badgeHTML(p)}<div>${label(p)}</div><div class="pct">森林 ${fmt(p[`forest_pct_${year}`])}%</div></li>`;
    }).join('');
    ul.querySelectorAll('li').forEach((li) => li.addEventListener('click', () => select(li.dataset.qid, true)));
  }

  function badgeHTML(p) {
    const txt = p.fudasho ? p.fudasho : p.kind === '寺院' ? '卍' : '⛩';
    return `<span class="badge ${pos(p).cls} ${p.kind === '神社' ? 'shrine' : ''}">${txt}</span>`;
  }

  // ---------- マーカー ----------
  const markers = {};
  const byQid = {};
  let popup = null;
  let selected = null;

  function addMarkers() {
    feats.forEach((f) => {
      const p = f.properties;
      byQid[p.qid] = f;
      const el = document.createElement('div');
      el.className = 'marker';
      el.innerHTML = `${badgeHTML(p)}<span class="label">${label(p)}</span>`;
      el.addEventListener('click', (e) => { e.stopPropagation(); select(p.qid, false); });
      markers[p.qid] = new maplibregl.Marker({ element: el, anchor: 'left', offset: [-14, 0] }).setLngLat(f.geometry.coordinates).addTo(map);
    });
  }
  function refreshMarkers() {
    Object.entries(markers).forEach(([q, m]) => {
      const b = m.getElement().querySelector('.badge');
      b.classList.remove('p-mount', 'p-edge', 'p-sato');
      b.classList.add(pos(byQid[q].properties).cls);
    });
  }

  function popupHTML(p) {
    const parts = [
      ['森林', 'forest_pct', '#2f7a46'], ['田畑', 'farm_pct', '#e0c25a'],
      ['建物用地', 'building_pct', '#d8584e'], ['荒地', 'wasteland_pct', '#a88f72'], ['その他', 'other_pct', '#bdb6ad']
    ];
    const links = [`<a href="${p.wikidata}" target="_blank" rel="noopener">Wikidata</a>`];
    if (p.jawiki) links.push(`<a href="${p.jawiki}" target="_blank" rel="noopener">Wikipedia</a>`);
    const cur = (y) => (y === year ? 'cur' : '');
    return `<div class="pop">
      <h3>${label(p)}</h3>
      <div class="meta">${p.kind}${p.sect ? '・' + p.sect : ''}　<span class="chip ${pos(p).cls}">${p[`position_${year}`]}（${year}年）</span></div>
      <div class="stack">${parts.map(([, k, c]) => `<span style="width:${p[`${k}_${year}`]}%;background:${c}"></span>`).join('')}</div>
      <table>
        <tr><th>周り${R}m</th><th class="${cur('1976')}">1976年</th><th class="${cur('2021')}">2021年</th></tr>
        ${parts.slice(0, 3).map(([n, k, c]) => `<tr><td><i style="background:${c}"></i>${n}</td>
          <td class="${cur('1976')}">${fmt(p[`${k}_1976`])}%</td><td class="${cur('2021')}">${fmt(p[`${k}_2021`])}%</td></tr>`).join('')}
      </table>
      <div class="links">${links.join('')}</div>
    </div>`;
  }

  function select(qid, fly) {
    const f = byQid[qid];
    if (!f) return;
    if (popup) { const old = popup; popup = null; old.remove(); }
    selected = qid;
    const p = f.properties;
    const src = map.getSource('buffer');
    if (src) src.setData({ type: 'FeatureCollection', features: [{ type: 'Feature', properties: { color: pos(p).color }, geometry: { type: 'Polygon', coordinates: [circle(...f.geometry.coordinates, R)] } }] });
    Object.entries(markers).forEach(([k, m]) => m.getElement().classList.toggle('active', k === qid));
    document.querySelectorAll('#list li').forEach((li) => li.classList.toggle('active', li.dataset.qid === qid));
    const pp = new maplibregl.Popup({ offset: 18, maxWidth: '300px' }).setLngLat(f.geometry.coordinates).setHTML(popupHTML(p)).addTo(map);
    pp.on('close', () => { if (popup === pp) { popup = null; clearSelection(); } });
    popup = pp;
    if (fly) map.flyTo({ center: f.geometry.coordinates, zoom: 16, pitch: 45, speed: 0.9, essential: true });
  }
  function clearSelection() {
    selected = null;
    const src = map.getSource('buffer');
    if (src) src.setData({ type: 'FeatureCollection', features: [] });
    Object.values(markers).forEach((m) => m.getElement().classList.remove('active'));
    document.querySelectorAll('#list li').forEach((li) => li.classList.remove('active'));
  }

  // ---------- 年の切り替え ----------
  const track = document.querySelector('.yb-track');
  const luToggle = document.getElementById('luToggle');
  function setYear(y) {
    year = y;
    track.classList.toggle('y2021', y === '2021');
    track.querySelectorAll('button').forEach((b) => b.classList.toggle('on', b.dataset.year === y));
    YEARS.forEach((yy) => map.getLayer(`lu-${yy}`) && map.setPaintProperty(`lu-${yy}`, 'fill-opacity', yy === y && luToggle.checked ? LU_OPACITY : 0));
    if (summary) renderPanel();
    refreshMarkers();
    if (selected) {
      const f = byQid[selected];
      if (popup && popup.isOpen()) popup.setHTML(popupHTML(f.properties));
      const src = map.getSource('buffer');
      if (src) src.setData({ type: 'FeatureCollection', features: [{ type: 'Feature', properties: { color: pos(f.properties).color }, geometry: { type: 'Polygon', coordinates: [circle(...f.geometry.coordinates, R)] } }] });
    }
  }
  track.querySelectorAll('button').forEach((b) => b.addEventListener('click', () => setYear(b.dataset.year)));
  document.addEventListener('keydown', (e) => {
    if (e.target.closest('input, textarea')) return;
    if (e.key === 'ArrowLeft') setYear('1976');
    if (e.key === 'ArrowRight') setYear('2021');
  });
  luToggle.addEventListener('change', () => setYear(year));
  setYear(year);

  // ---------- 札所めぐり ----------
  let storyTimer = null;
  const storyBtn = document.getElementById('story');
  storyBtn.addEventListener('click', () => (storyTimer ? stopStory(true) : startStory()));
  function startStory() {
    const seq = feats.filter((f) => f.properties.fudasho).sort((a, b) => a.properties.fudasho - b.properties.fudasho);
    if (!seq.length) return;
    let i = 0;
    storyBtn.classList.add('on');
    storyBtn.textContent = '■ 止める';
    const step = () => {
      if (i >= seq.length) { stopStory(false); map.flyTo({ ...HOME, pitch: 0, bearing: 0, speed: 0.8 }); return; }
      const f = seq[i++];
      select(f.properties.qid, false);
      map.flyTo({ center: f.geometry.coordinates, zoom: 16.3, pitch: 50, bearing: (i * 25) % 360 - 60, speed: 0.7, essential: true });
      storyTimer = setTimeout(step, 6000);
    };
    step();
  }
  function stopStory() {
    clearTimeout(storyTimer);
    storyTimer = null;
    storyBtn.classList.remove('on');
    storyBtn.textContent = '▶ 札所5→10番をめぐる';
  }
})();
