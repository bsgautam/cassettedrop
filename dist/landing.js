'use strict';
// Legacy shortcuts and installed PWAs land on the app, not the download page.
const standalone=['standalone','minimal-ui','fullscreen','window-controls-overlay'].some(mode=>matchMedia('(display-mode: '+mode+')').matches)||navigator.standalone===true;
if(standalone||location.hash.startsWith('#pair='))location.replace('/app/'+location.hash);
for(const b of document.querySelectorAll('[data-install]'))b.addEventListener('click',()=>{const p=b.dataset.install;document.getElementById('installHelp').textContent=p==='Windows'?'Open the dedicated app, then in Chrome or Edge select Install CassetteDrop or Apps → Install this site as an app.':p==='Android'?'Open the app, then in Chrome choose Install app or Add to Home screen.':'Open the app in Safari, tap Share, then Add to Home Screen.';});
if('serviceWorker'in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{});
