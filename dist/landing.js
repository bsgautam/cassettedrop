'use strict';
// Legacy shortcuts and installed PWAs land on the app, not the download page.
const standalone=['standalone','minimal-ui','fullscreen','window-controls-overlay'].some(mode=>matchMedia('(display-mode: '+mode+')').matches)||navigator.standalone===true;
if(standalone||(location.hash.startsWith('#pair=')||location.hash.startsWith('#cdq=')))location.replace('/app/'+location.hash);
let installPrompt;
window.addEventListener('beforeinstallprompt',event=>{event.preventDefault();installPrompt=event});
function installMessage(message){const el=document.getElementById('installHelp');el.textContent=message;el.scrollIntoView({block:'nearest',behavior:'smooth'})}
window.addEventListener('appinstalled',()=>installMessage('CassetteDrop web app installed. Open it from your home screen or apps menu.'));
for(const b of document.querySelectorAll('[data-install]'))b.addEventListener('click',async()=>{const p=b.dataset.install;if(installPrompt&&p!=='iOS'){try{const prompt=installPrompt;installPrompt=null;await prompt.prompt();const choice=await prompt.userChoice;installMessage(choice?.outcome==='accepted'?'Web app installation accepted. Open CassetteDrop from your apps menu.':'Installation dismissed. You can install from the browser menu later.');return}catch{}}
installMessage(p==='Windows'?'Open the dedicated app, then in Chrome or Edge select Install CassetteDrop or Apps → Install this site as an app.':p==='Android'?'This installs a web app, not an APK. In Chrome, open the app menu (three dots), then Install app or Add to Home screen. To download a file instead, use Download Android APK.':'Open the app in Safari, tap Share, then Add to Home Screen.');
});
if('serviceWorker'in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{});
