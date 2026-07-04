import Globe from 'globe.gl';

const container = document.getElementById('globe-container');
if (!container) throw new Error('Globe container not found');

const loading = document.getElementById('globe-loading');

function getSize() {
  return {
    w: container.clientWidth || container.parentElement?.clientWidth || window.innerWidth,
    h: container.clientHeight || 500,
  };
}

const EASTSIDE_WA = {
  woodinville: { lat: 47.7549, lng: -122.1633, label: 'Woodinville' },
  redmond: { lat: 47.6740, lng: -122.1215, label: 'Redmond' },
  bothell: { lat: 47.7601, lng: -122.2085, label: 'Bothell' },
  kirkland: { lat: 47.6815, lng: -122.2087, label: 'Kirkland' },
  seattle: { lat: 47.6062, lng: -122.3321, label: 'Seattle' },
};

const academies = [
  { lat: 47.7549, lng: -122.1633, label: 'Pacific Batting Lanes', type: 'academy' },
  { lat: 47.6720, lng: -122.1180, label: 'Redmond Cow Corner', type: 'academy' },
  { lat: 47.6680, lng: -122.1190, label: 'MLC Academy', type: 'academy' },
  { lat: 47.6900, lng: -122.1270, label: 'Thunderbolts Cricket Academy', type: 'academy' },
  { lat: 47.7580, lng: -122.2060, label: 'North Creek Sports Field', type: 'academy' },
  { lat: 47.7560, lng: -122.1500, label: 'Woodinville Sports Field', type: 'academy' },
];

const routes = [
  { start: EASTSIDE_WA.bothell, end: EASTSIDE_WA.woodinville, color: '#10b981' },
  { start: EASTSIDE_WA.redmond, end: EASTSIDE_WA.woodinville, color: '#3b82f6' },
  { start: EASTSIDE_WA.kirkland, end: EASTSIDE_WA.woodinville, color: '#f59e0b' },
  { start: EASTSIDE_WA.seattle, end: EASTSIDE_WA.woodinville, color: '#ef4444' },
  { start: EASTSIDE_WA.bothell, end: EASTSIDE_WA.redmond, color: '#8b5cf6' },
  { start: EASTSIDE_WA.redmond, end: EASTSIDE_WA.kirkland, color: '#ec4899' },
];

const sz = getSize();
const globe = Globe()
  .globeImageUrl('//unpkg.com/three-globe/example/img/earth-blue-marble.jpg')
  .bumpImageUrl('//unpkg.com/three-globe/example/img/earth-topology.png')
  .backgroundImageUrl('//unpkg.com/three-globe/example/img/night-sky.png')
  .width(sz.w)
  .height(sz.h)
  .pointOfView({ lat: 47.7, lng: -122.2, altitude: 2.8 }, 0)
  .atmosphereColor('#3a86ff')
  .atmosphereAltitude(0.15)
  .container(container);

globe.onGlobeReady(() => {
  if (loading) loading.style.display = 'none';
});

const labels = globe.labelsData(academies)
  .labelLat(d => d.lat)
  .labelLng(d => d.lng)
  .labelText(d => d.label)
  .labelColor(() => '#ffffff')
  .labelDotRadius(0.3)
  .labelDotOrientation(() => 'bottom')
  .labelResolution(6)
  .labelSize(d => d.type === 'academy' ? 0.7 : 0.5)
  .labelAltitude(0.02);

const points = globe.pointsData(academies)
  .pointLat(d => d.lat)
  .pointLng(d => d.lng)
  .pointColor(() => '#10b981')
  .pointRadius(0.25)
  .pointAltitude(0.01)
  .pointResolution(12);

const arcs = globe.arcsData(routes)
  .arcStartLat(d => d.start.lat)
  .arcStartLng(d => d.start.lng)
  .arcEndLat(d => d.end.lat)
  .arcEndLng(d => d.end.lng)
  .arcColor(d => [d.color, '#f59e0b'])
  .arcDashLength(0.35)
  .arcDashGap(0.15)
  .arcDashAnimateTime(2500)
  .arcStroke(0.8)
  .arcAltitude(0.15);

globe.pointsTransitionDuration(3000);

function animatePulse() {
  const now = Date.now();
  points.pointRadius(d => 0.2 + 0.12 * Math.sin(now / 800 + d.lat));
  requestAnimationFrame(animatePulse);
}
animatePulse();

globe.controls().autoRotate = true;
globe.controls().autoRotateSpeed = 0.6;

globe.onGlobeClick(({ lat, lng }) => {
  globe.pointOfView({ lat, lng, altitude: 1.8 }, 1000);
  setTimeout(() => {
    globe.controls().autoRotate = true;
  }, 3000);
});

const ro = new ResizeObserver(() => {
  const s = getSize();
  globe.width(s.w);
  globe.height(s.h);
});
ro.observe(container);

function hideLoading() {
  if (loading && loading.style.display !== 'none') {
    loading.style.display = 'none';
  }
}

try {
  const testCanvas = document.createElement('canvas');
  const gl = testCanvas.getContext('webgl') || testCanvas.getContext('experimental-webgl');
  if (!gl) {
    if (loading) loading.textContent = '3D globe requires WebGL — try a modern browser.';
    setTimeout(hideLoading, 2000);
  }
} catch (_) {}

if (loading) {
  setTimeout(hideLoading, 5000);
}

window.addEventListener('error', (e) => {
  if (e.target && e.target.tagName === 'SCRIPT' && e.target.src && e.target.src.includes('unpkg')) {
    console.warn('Globe/Three.js CDN load error — hiding loader');
    hideLoading();
  }
}, { capture: true });
