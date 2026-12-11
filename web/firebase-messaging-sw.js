// Firebase Hosting supplies project-specific initialization at runtime.
// The reserved Hosting URLs also keep this worker free of copied API keys.
importScripts('/__/firebase/13.3.0/firebase-app-compat.js');
importScripts('/__/firebase/init.js');
importScripts('/__/firebase/13.3.0/firebase-messaging-compat.js');

const messaging = firebase.messaging();

messaging.onBackgroundMessage((payload) => {
  const title = payload.notification?.title || 'Inventory ERP';
  const options = {
    body: payload.notification?.body || 'A business alert needs your attention.',
    data: payload.data || {},
  };
  self.registration.showNotification(title, options);
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil(clients.openWindow('/notifications'));
});
