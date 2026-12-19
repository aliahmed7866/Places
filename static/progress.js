(() => {
  'use strict';
  const {catalog, records, flag, node, showEditor} = window.placesAtlas;
  const $ = id => document.getElementById(id);
  // Each country has one home region so all denominators sum to the world total.
  const countries = {
    'Europe': 'AL AD AT BY BE BA BG HR CZ DK EE FI FR DE GR VA HU IS IE IT LV LI LT LU MT MD MC ME NL MK NO PL PT RO RU SM RS SK SI ES SE CH UA GB',
    'Asia': 'AF AM AZ BH BD BT BN KH CN CY GE IN ID IR IQ IL JP JO KZ KW KG LA LB MY MV MN MM NP KP OM PK PS PH QA SA SG KR LK SY TJ TH TL TR TM AE UZ VN YE',
    'Africa': 'DZ AO BJ BW BF BI CV CM CF TD KM CG CD CI DJ EG GQ ER SZ ET GA GM GH GN GW KE LS LR LY MG MW ML MR MU MA MZ NA NE NG RW ST SN SC SL SO ZA SS SD TZ TG TN UG ZM ZW',
    'North America': 'AG BS BB BZ CA CR CU DM DO SV GD GT HT HN JM MX NI PA KN LC VC TT US',
    'South America': 'AR BO BR CL CO EC GY PY PE SR UY VE',
    'Oceania': 'AU FJ KI MH FM NR NZ PW PG WS SB TO TV VU',
    Antarctica: ''
  };
  const extras = {
    'Europe': 'AX FO GG GI IM JE SJ XK',
    'Asia': 'HK IO MO TW',
    'Africa': 'EH RE SH YT',
    'North America': 'AI AW BL BM BQ CW GL GP KY MF MQ MS PM PR SX TC VG VI',
    'South America': 'FK GF GS',
    'Oceania': 'AS CC CK CX GU HM MP NC NF NU PF PN TK UM WF',
    'Antarctica': 'AQ BV TF',
  };
  const regions = Object.keys(countries);
  const sets = Object.fromEntries(regions.map(r => [r, {
    base: countries[r].split(' ').filter(Boolean),
    extra: extras[r].split(' ')
  }]));
  const toggle = $('include-extras');
  const sheet = $('region-sheet');
  const tabs = [...$('region-tabs').children];
  let allVisits = false;
  let current = 'World', filter = 'All';
  const statuses = {visited:new Set(), planned:new Set(), wishlist:new Set()};
  try { toggle.checked = localStorage.getItem('places-extras') === 'yes'; } catch {}
  function codes(r, extended=toggle.checked) {
    const group = r === 'World' ? regions : [r];
    return group.flatMap(k => extended ? sets[k].base.concat(sets[k].extra) : sets[k].base);
  }
  const visited = c => statuses.visited.has(c);
  function stats(r) {
    const list = codes(r);
    const n = list.filter(visited).length, total = list.length;
    const pct = total ? +(100*n/total).toFixed(1) : 0;
    const label = total ? n+' / '+total+' · '+pct+'%' :
      (codes(r,true).some(visited) ? 'Visited' : 'No countries');
    return {n,total,pct,label};
  }
  function updateMap() {
    const r = $('atlas-region').value;
    $('atlas-progress').textContent = r+' · '+stats(r).label;
  }
  window.placesProgress = {updateMap, stats, visited, openList, regionOf: code => regions.find(r => codes(r,true).includes(code))};
  function render() {
    Object.values(statuses).forEach(s => s.clear());
    records().forEach(x => statuses[x.status]?.add(x.country));
    const {n,total,pct} = stats('World');
    $('unit').textContent = toggle.checked ? 'places' : 'countries';
    $('countries-total').textContent = n;
    $('denominator').textContent = total;
    $('world-percent').textContent = pct+'%';
    $('pass-fill').style.width = pct+'%';
    $('basis').textContent = 'Based on '+total+(toggle.checked?' places':' countries')+' ⓘ';
    $('continents-total').textContent = regions.filter(r=>codes(r,true).some(visited)).length+' / 7';
    $('count-label').textContent = 'Counting '+total+(toggle.checked?' countries and territories':' countries');
    $('region-list').replaceChildren(...regions.map(r => {
      const {label,pct,total} = stats(r);
      const b = node('button','','region-row');
      b.append(node('strong',r),node('span',label),node('i','›'));
      if(total){
        const track = node('div','','region-track');
        const fill = node('div');
        fill.style.width = pct+'%';
        track.append(fill);
        b.append(track);
      }
      b.onclick = () => openList(r);
      return b;
    }));
    updateMap();
    if(sheet.open) renderList();
    window.placesPassport?.refresh();
  }
  function openList(r, initial='All', includeAll=false) {
    allVisits = includeAll;
    current = r;
    filter = initial;
    $('region-search').value = '';
    $('region-title').textContent = r;
    renderList();
    sheet.showModal();
  }
  const normal = s => s.toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g,'');
  function renderList() {
    const {n,total,label} = stats(current);
    $('region-summary').textContent = total ? label+' · '+(total-n)+' left' : 'No sovereign countries · showing all places';
    if(allVisits) $('region-summary').textContent = statuses.visited.size+' visited · including territories';
    tabs.forEach(t => t.setAttribute('aria-pressed',String(t.textContent===filter)));
    const query = normal($('region-search').value.trim());
    const allowed = new Set(codes(current, allVisits || toggle.checked || !total));
    const items = [];
    for(const [code,name] of catalog) {
      if(!allowed.has(code)) continue;
      const aliases = {GB:'UK England Wales Scotland Northern Ireland',US:'USA',TR:'Turkey',AE:'UAE',CZ:'Czech Republic'};
      if(!normal([name,code,aliases[code]].join(' ')).includes(query)) continue;
      if(filter==='Left' ? visited(code) : filter!=='All' && !statuses[filter.toLowerCase()].has(code)) continue;
      const row = node('div','','place-choice');
      const info = node('button',flag(code)+'  '+name);
      const labels = ['Visited','Planned','Wishlist'].filter(k=>statuses[k.toLowerCase()].has(code));
      if(labels.length) info.append(node('small',labels.join(' · ')));
      info.onclick = () => {sheet.close();window.placesProgress.openCountry(code);};
      const add = node('button','＋');
      add.setAttribute('aria-label','Add visit to '+name);
      add.onclick = () => {sheet.close();showEditor(null,{country:code});};
      row.append(info,add);
      items.push(row);
    }
    $('region-items').replaceChildren(...(items.length ? items : [node('p','No matching places')]));
    $('region-items').scrollTop = 0;
  }
  tabs.forEach(t=>t.onclick=()=>{filter=t.textContent;renderList();});
  $('region-close').onclick = () => sheet.close();
  $('region-search').oninput = renderList;
  $('region-map').onclick = () => {
    sheet.close();
    window.placesAtlas.switchView("map");
    window.placesProgress.explore(current);
    $('atlas-progress').scrollIntoView({block:'start'});
  };
  $('world-total').onclick = $('world-rate').onclick = () => openList('World');
  toggle.onchange = () => {
    try {localStorage.setItem('places-extras',toggle.checked?'yes':'no');} catch {}
    render();
  };
  window.addEventListener('places:changed',render);
  render();
})();
