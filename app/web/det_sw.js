// det versioned PWA static-shell service worker.
//
// Strategy:
//   * Never intercept cross-origin requests, Matrix APIs (/_matrix/, /.well-known/),
//     or this worker script itself.
//   * Network-first for HTML navigations and flutter_bootstrap.js so every new
//     deploy is picked up immediately when online, with offline fallback.
//   * Build-versioned cache-first (keyed by __DET_BUILD_ID__) for immutable
//     app-shell assets (main.dart.js, CanvasKit, bundled fonts, vodozemac Wasm,
//     icons) so repeat visits boot instantaneously with zero redundant downloads.
//   * Automatically purges all previous det-shell-* and legacy flutter-* caches
//     on activation so stale bundles can never strand a client.

const BUILD_ID = '__DET_BUILD_ID__';
const CACHE_NAME = 'det-shell-' + BUILD_ID;

const CACHEABLE_PATH_PATTERNS = [
  /\/main\.dart\.js$/,
  /\/canvaskit\//,
  /\/assets\//,
  /\/pkg\//,
  /\/icons\//,
  /\/favicon\.png$/,
  /\/manifest\.json$/,
];

const NETWORK_FIRST_PATTERNS = [
  /\/$/,
  /\/index\.html$/,
  /\/flutter_bootstrap\.js$/,
];

function isCacheableShellAsset(pathname) {
  return CACHEABLE_PATH_PATTERNS.some((re) => re.test(pathname));
}

function isNetworkFirstAsset(pathname) {
  return NETWORK_FIRST_PATTERNS.some((re) => re.test(pathname));
}

self.addEventListener('install', (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) =>
        Promise.all(
          keys
            .filter(
              (k) =>
                k !== CACHE_NAME &&
                (k.startsWith('det-shell-') || k.startsWith('flutter-')),
            )
            .map((k) => caches.delete(k)),
        ),
      )
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;

  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  const path = url.pathname;
  if (
    path.includes('/_matrix/') ||
    path.includes('/.well-known/') ||
    path.endsWith('/det_sw.js')
  ) {
    return;
  }

  if (req.mode === 'navigate' || isNetworkFirstAsset(path)) {
    event.respondWith(
      fetch(req)
        .then((resp) => {
          if (resp && resp.ok && resp.type === 'basic') {
            const copy = resp.clone();
            caches.open(CACHE_NAME).then((cache) => cache.put(req, copy)).catch(() => {});
          }
          return resp;
        })
        .catch(() =>
          caches.open(CACHE_NAME).then((cache) => cache.match(req)),
        ),
    );
    return;
  }

  if (isCacheableShellAsset(path)) {
    event.respondWith(
      caches.open(CACHE_NAME).then((cache) =>
        cache.match(req).then((cached) => {
          if (cached) return cached;
          return fetch(req).then((resp) => {
            if (resp && resp.ok && resp.type === 'basic') {
              cache.put(req, resp.clone()).catch(() => {});
            }
            return resp;
          });
        }),
      ),
    );
  }
});
