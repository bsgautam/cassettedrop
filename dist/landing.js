'use strict';
// Existing installed browser apps and pairing links land on the transfer workspace.
const standalone=['standalone','minimal-ui','fullscreen','window-controls-overlay'].some(mode=>matchMedia('(display-mode: '+mode+')').matches)||navigator.standalone===true;
if(standalone||(location.hash.startsWith('#pair=')||location.hash.startsWith('#cdq=')))location.replace('/app/'+location.hash);
if('serviceWorker'in navigator)navigator.serviceWorker.register('/sw.js').catch(()=>{});
