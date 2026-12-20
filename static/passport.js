(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const {catalog,flag,node,showEditor} = window.placesAtlas;
  const {visited,stats,openList} = window.placesProgress;
  const go = view => document.querySelector('[data-view="'+view+'"]').click();
  const settings = $('pass-settings');
  const initial = $('initials');
  try { initial.value = localStorage.getItem('passport-initials') || ''; } catch {}
  function displayInitial() {
    $('profile').textContent = initial.value.trim().toUpperCase() || 'P';
  }
  displayInitial();
  initial.oninput = () => {
    displayInitial();
    try { localStorage.setItem('passport-initials',initial.value); } catch {}
  };
  for(const id of ['profile','configure','basis']) $(id).onclick=()=>settings.showModal();
  $('close-settings').onclick = $('settings-done').onclick = () => settings.close();
  $('pass-add').onclick = () => showEditor();
  $('pass-map').onclick = $('to-map').onclick = () => go('map');
  $('show-days').onclick = () => go('calendar');
  $('show-visits').onclick = () => window.placesAtlas.showJournal('visited');
  $('show-wishes').onclick = () => window.placesAtlas.showJournal('wishlist');
  $('my-list').onclick = $('all-visits').onclick = () => openList('World','Visited',true);
  $('browse-all').onclick = () => openList('World','All',true);
  $('reach').onclick = $('breakdown').onclick = () => $('region-list').scrollIntoView({block:'start'});
  const slides = $('slides'), dots = [...$('pass-dots').children];
  dots.forEach((dot,i)=>dot.onclick=()=>slides.scrollTo({left:i*slides.clientWidth,behavior:matchMedia('(prefers-reduced-motion: reduce)').matches?'instant':'smooth'}));
  slides.onscroll = () => {
    const index = Math.round(slides.scrollLeft/slides.clientWidth);
    dots.forEach((dot,i)=>dot.setAttribute('aria-pressed',String(i===index)));
  };
  const svg = d3.select('#pass-map svg');
  const projection = d3.geoMercator().scale(720/(2*Math.PI)).translate([360,337]).clipExtent([[0,0],[720,465]]);
  const path = d3.geoPath(projection).pointRadius(2.6);
  // Representative points for territories without separate polygons in this atlas.
  const points = {
    CX:[105.63,-10.45], BV:[3.35,-54.42], GI:[-5.35,36.14], TK:[-171.85,-9.2],
    BQ:[-68.28,12.15], CC:[96.83,-12.16], GF:[-53,4], MQ:[-61,14.65],
    RE:[55.53,-21.13], YT:[45.16,-12.83], GP:[-61.55,16.25],
    UM:[-177.36,28.21], SJ:[15.63,78.22]
  };
  const colour = f => visited(f.properties.code) ? '#ff8b0b' : '#cdcdcd';
  const visible = f => f.geometry.type!=='Point' || visited(f.properties.code);
  let land = [];
  function load(world) {
    land = world.features.filter(f=>f.properties.code!=='AQ');
    for (const [code,coordinates] of Object.entries(points)) {
      land.push({type:'Feature', properties:{code}, geometry:{type:'Point',coordinates}});
    }
    svg.selectAll('path').data(land).join('path').attr('d',path).attr('stroke','#323232').attr('stroke-width',0.55);
    $('share-passport').disabled = false;
    refresh();
  }
  function refresh() {
    svg.selectAll('path').attr('fill',colour).attr('display',f=>visible(f)?null:'none');
    const list = [...catalog].filter(([c])=>visited(c));
    const rows = list.slice(0,5).map(([code,name])=>{
      const row = node('button');
      row.append(node('span',flag(code)),node('span',name));
      row.onclick=()=>window.placesProgress.openCountry(code);
      return row;
    });
    $('flag-list').replaceChildren(...rows);
    $('my-list').querySelector('small').textContent=list.length+' including territories';
    $('all-visits').textContent = list.length ? 'View all '+list.length+' ›' : 'Mark your first country ›';
    $('all-visits').onclick = list.length ? $('my-list').onclick : () => openList('World');
    $('reach-fill').style.width = (100*parseInt($('continents-total').textContent,10)/7)+'%';
  }
  $('share-passport').onclick = async () => {
    const {n,total,pct} = stats('World');
    const canvas = document.createElement('canvas');
    canvas.width=1440;canvas.height=1260;
    const ctx=canvas.getContext('2d');
    ctx.scale(2,2);
    ctx.fillStyle='#252525';ctx.fillRect(0,0,720,630);
    ctx.save();ctx.translate(0,24);
    const draw = d3.geoPath(projection,ctx).pointRadius(2.6);
    ctx.lineWidth=.55;ctx.strokeStyle='#323232';
    for(const f of land) {
      if(!visible(f)) continue;
      ctx.beginPath();draw(f);ctx.fillStyle=colour(f);ctx.fill();ctx.stroke();
    }
    ctx.restore();
    ctx.textAlign='center';ctx.fillStyle='#ff8b0b';ctx.font='bold 54px sans-serif';
    ctx.fillText(n+' / '+total+'     '+pct+'%',360,553);
    ctx.fillStyle='#eee';ctx.font='24px sans-serif';
    ctx.fillText(total===195?'Countries visited':'Countries and territories visited',360,594);
    const blob=await new Promise(resolve=>canvas.toBlob(resolve,'image/png'));
    if(!blob) return;
    const file=new File([blob],'Places-passport.png',{type:'image/png'});
    try {
      if(navigator.canShare?.({files:[file]})) {
        await navigator.share({files:[file]});return;
      }
    } catch(e) {if(e.name==='AbortError')return;}
    const link=document.createElement('a');
    link.href=URL.createObjectURL(blob);link.download=file.name;link.click();
    setTimeout(()=>URL.revokeObjectURL(link.href),30000);
  };
  window.placesPassport={load,refresh};
  refresh();
})();
