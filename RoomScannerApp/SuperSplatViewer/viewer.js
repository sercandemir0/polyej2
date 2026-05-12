const params = new URLSearchParams(window.location.search);
const content = params.get('content') || 'sample.ply';
const settings = params.get('settings') || 'settings.json';
const poster = params.get('poster');

const overlay = document.getElementById('overlay');
const statusEl = document.getElementById('status');

const setStatus = (message, ready = false) => {
  statusEl.textContent = message;
  overlay.classList.toggle('ready', ready);
};

const loadSettings = async () => {
  try {
    const response = await fetch(settings);
    if (!response.ok) throw new Error(`${response.status} ${response.statusText}`);
    return await response.json();
  } catch (error) {
    console.warn('Unable to load viewer settings', error);
    return {
      background: { color: [0.02, 0.02, 0.03] },
      cameras: [{ initial: { position: [0, 1, 3], target: [0, 0, 0], fov: 60 } }]
    };
  }
};

const runFallbackViewer = async () => {
  const canvas = document.getElementById('app');
  const ctx = canvas.getContext('2d');
  const resize = () => {
    canvas.width = window.innerWidth * window.devicePixelRatio;
    canvas.height = window.innerHeight * window.devicePixelRatio;
  };
  resize();
  window.addEventListener('resize', resize);

  const response = await fetch(content);
  const text = await response.text();
  const firstVertex = text.split('end_header')[1]?.trim().split(/\s+/).slice(0, 3).map(Number) ?? [0, 0, 0];
  let t = 0;

  const draw = () => {
    t += 0.012;
    const width = canvas.width;
    const height = canvas.height;
    ctx.clearRect(0, 0, width, height);
    const cx = width * 0.5 + Math.sin(t) * width * 0.12;
    const cy = height * 0.48 + Math.cos(t * 0.7) * height * 0.08;
    const radius = Math.min(width, height) * (0.16 + Math.sin(t * 1.7) * 0.015);

    const gradient = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius);
    gradient.addColorStop(0, 'rgba(255, 214, 152, 0.96)');
    gradient.addColorStop(0.5, 'rgba(108, 157, 255, 0.56)');
    gradient.addColorStop(1, 'rgba(108, 157, 255, 0)');
    ctx.fillStyle = gradient;
    ctx.beginPath();
    ctx.arc(cx, cy, radius, 0, Math.PI * 2);
    ctx.fill();

    ctx.fillStyle = 'rgba(255, 255, 255, 0.88)';
    ctx.font = `${14 * window.devicePixelRatio}px -apple-system`;
    ctx.fillText(`Sample gaussian at [${firstVertex.map(n => n.toFixed(1)).join(', ')}]`, 24 * window.devicePixelRatio, 34 * window.devicePixelRatio);
    requestAnimationFrame(draw);
  };

  draw();
  setStatus('Fallback canvas loaded. PlayCanvas module can replace this shell when production viewer assets are bundled.', true);
};

const runPlayCanvasViewer = async () => {
  const settingsJson = await loadSettings();
  setStatus('Loading PlayCanvas engine...');

  const pc = await import('https://cdn.jsdelivr.net/npm/playcanvas@latest/build/playcanvas.mjs');
  const canvas = document.getElementById('app');
  const app = new pc.Application(canvas, {
    mouse: new pc.Mouse(canvas),
    touch: new pc.TouchDevice(canvas)
  });

  app.setCanvasFillMode(pc.FILLMODE_FILL_WINDOW);
  app.setCanvasResolution(pc.RESOLUTION_AUTO);
  window.addEventListener('resize', () => app.resizeCanvas());

  const background = settingsJson.background?.color || [0.02, 0.02, 0.03];
  const cameraSettings = settingsJson.cameras?.[0]?.initial || { position: [0, 1, 3], target: [0, 0, 0], fov: 60 };

  const camera = new pc.Entity('Camera');
  camera.addComponent('camera', {
    clearColor: new pc.Color(background[0], background[1], background[2]),
    fov: cameraSettings.fov || 60
  });
  camera.setPosition(...cameraSettings.position);
  camera.lookAt(new pc.Vec3(...cameraSettings.target));
  app.root.addChild(camera);

  const asset = new pc.Asset('TourSplat', 'gsplat', { url: content });
  app.assets.add(asset);
  asset.on('progress', (received, total) => {
    if (total) setStatus(`Loading splat ${(received / total * 100).toFixed(0)}%`);
  });
  asset.on('error', (error) => {
    console.warn('PlayCanvas gsplat load failed, switching to fallback', error);
    app.destroy();
    runFallbackViewer();
  });
  asset.ready((loadedAsset) => {
    const splat = new pc.Entity('GaussianSplat');
    splat.addComponent('gsplat', { asset: loadedAsset });
    app.root.addChild(splat);
    setStatus('Interactive splat loaded.', true);
  });

  app.assets.load(asset);

  let yaw = 0;
  let pitch = 0.25;
  let distance = 3;
  let dragging = false;
  let lastX = 0;
  let lastY = 0;
  const target = new pc.Vec3(...cameraSettings.target);

  const updateCamera = () => {
    camera.setPosition(
      target.x + Math.sin(yaw) * Math.cos(pitch) * distance,
      target.y + Math.sin(pitch) * distance,
      target.z + Math.cos(yaw) * Math.cos(pitch) * distance
    );
    camera.lookAt(target);
  };

  canvas.addEventListener('pointerdown', (event) => {
    dragging = true;
    lastX = event.clientX;
    lastY = event.clientY;
  });
  canvas.addEventListener('pointermove', (event) => {
    if (!dragging) return;
    yaw -= (event.clientX - lastX) * 0.006;
    pitch = Math.max(-1.2, Math.min(1.2, pitch - (event.clientY - lastY) * 0.006));
    lastX = event.clientX;
    lastY = event.clientY;
    updateCamera();
  });
  canvas.addEventListener('pointerup', () => { dragging = false; });
  canvas.addEventListener('wheel', (event) => {
    distance = Math.max(0.4, Math.min(12, distance + Math.sign(event.deltaY) * 0.25));
    updateCamera();
  });

  updateCamera();
  app.start();
};

if (poster) {
  document.body.style.backgroundImage = `url(${poster})`;
  document.body.style.backgroundSize = 'cover';
  document.body.style.backgroundPosition = 'center';
}

runPlayCanvasViewer().catch((error) => {
  console.warn('Unable to start PlayCanvas viewer, switching to fallback', error);
  runFallbackViewer().catch((fallbackError) => {
    setStatus(`Viewer failed: ${fallbackError.message}`);
  });
});
