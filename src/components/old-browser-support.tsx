// Runs while the page is being read, before anything else. Browsers missing what the site needs (such as the first
// iPad Air, iOS 12, used at the security post) load two small extra files with fallbacks. Every newer browser fails
// this quick check, downloads nothing and works exactly as before. See .claude/skills/old-devices/SKILL.md.
// document.write is on purpose: it makes the old browser finish loading the fallbacks before the page starts.
const check = `(function(w,d){try{
if(typeof globalThis==="undefined")w.globalThis=w;
var m=w.MediaQueryList&&w.MediaQueryList.prototype;
var css=!(w.CSS&&CSS.supports&&CSS.supports("inset","0px")&&CSS.supports("aspect-ratio","1 / 1")&&CSS.supports("height","100dvh"));
var js=!(m&&m.addEventListener&&w.ResizeObserver&&w.PointerEvent&&w.HTMLDialogElement&&w.createImageBitmap&&[].at&&w.Blob&&Blob.prototype.arrayBuffer&&HTMLFormElement.prototype.requestSubmit&&(!w.isSecureContext||w.crypto.randomUUID));
if(css||!w.HTMLDialogElement){d.documentElement.classList.add("gf-old");d.write('<link rel="stylesheet" href="/old-browsers.css">')}
if(js)d.write('<script src="/old-browsers.js"><\\/script>');
}catch(e){}})(window,document)`;

export function OldBrowserSupport() {
  return <script dangerouslySetInnerHTML={{ __html: check }} />;
}
