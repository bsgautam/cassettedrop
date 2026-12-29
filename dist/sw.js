self.addEventListener('install',e=>self.skipWaiting());self.addEventListener('activate',e=>e.waitUntil(self.clients.claim()));
// Keep the app fresh and avoid caching private pairing/transfer data.
self.addEventListener('fetch',()=>{});
