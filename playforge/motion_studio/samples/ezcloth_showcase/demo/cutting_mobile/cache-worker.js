/* Generated builds replace the manifest below with per-file content hashes. */
const versions = /* CUT_VERSIONS */ {};
const cacheName = 'ezcloth-cutting-v1:' + self.registration.scope;
const entries = new Map(Object.entries(versions).map(([path, hash]) => {
  const url = new URL(path, self.registration.scope).href;
  return [url, url + '?cut-rev=' + hash];
}));

self.addEventListener('install', event => event.waitUntil(self.skipWaiting()));
self.addEventListener('activate', event => event.waitUntil((async () => {
  try {
    const store = await caches.open(cacheName);
    const keep = new Set(entries.values());
    for (const key of await store.keys()) {
      if (!keep.has(key.url)) await store.delete(key);
    }
  } catch { /* Private mode or quota restrictions must not block startup. */ }
  await self.clients.claim();
})()));

self.addEventListener('fetch', event => {
  const request = event.request;
  const key = entries.get(request.url);
  if (!key || request.method !== 'GET' || request.headers.has('range')) return;
  // Stream the response to Godot while the browser persists the other branch.
  let write;
  const result = (async () => {
    let store;
    try {
      store = await caches.open(cacheName);
      const hit = await store.match(key, {ignoreVary:true});
      if (hit) return hit;
    } catch { /* Storage is optional. */ }
    const response = await fetch(request, {cache:'no-store'});
    if (store && response.status === 200 && !response.redirected &&
        !/text\/html/i.test(response.headers.get('content-type') || '')) {
      write = store.put(key, response.clone()).catch(() => {});
    }
    return response;
  })();
  event.respondWith(result);
  event.waitUntil(result.then(() => write, () => {}));
});
