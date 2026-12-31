window.EXCALIDRAW_ASSET_PATH = 'desk://local/';
window.notify = (action, value = '') => window.webkit.messageHandlers.desk.postMessage({action, value});
window.addEventListener('error', (event) => {
  if(!window.editorReady && event.message) notify('startupError', event.message);
});
window.addEventListener('unhandledrejection', (event) => {
  if(!window.editorReady) notify('startupError', String(event.reason));
});
