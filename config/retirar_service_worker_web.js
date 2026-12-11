'use strict';

// Este archivo se publica en la URL del service worker histórico de Flutter.
// Las notificaciones tienen su propio registro y el acceso mantiene su sesión.
self.addEventListener('install', (event) => {
  event.waitUntil(self.skipWaiting());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const ventanas = await self.clients.matchAll({ type: 'window' });
    await Promise.allSettled([
      caches.delete('flutter-app-manifest'),
      caches.delete('flutter-temp-cache'),
      caches.delete('flutter-app-cache'),
    ]);
    await self.registration.unregister();
    await Promise.allSettled(ventanas.map((ventana) => ventana.navigate(ventana.url)));
  })());
});
