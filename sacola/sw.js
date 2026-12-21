// Nao guarda nada em cache. Serve para instalar e para mostrar avisos.
self.addEventListener('fetch',()=>{});
self.addEventListener('push',e=>e.waitUntil(self.registration.showNotification('Sacola: pedido novo',{body:'Toque para ver os pedidos abertos.',icon:'icon-192.png',badge:'icon-192.png',tag:'pedido',renotify:true,vibrate:[200,100,200]})));
self.addEventListener('notificationclick',e=>{e.notification.close();e.waitUntil(clients.matchAll({type:'window'}).then(w=>w.length?w[0].focus():clients.openWindow('./')))});
