// Serves the built site as an iOS 12.5 Safari would experience it: removes the browser features it lacks, before any
// page script runs, and refuses scripts it couldn't read. Usage: node oldipad-proxy.cjs <target port> <listen port> <repo>
const http=require("http"),path=require("path");
const [,,target,listen,root]=process.argv;const acorn=require(path.join(root,"node_modules/acorn"));
const strip=`<script>(function(){
var M=MediaQueryList.prototype;try{delete EventTarget.prototype.__x}catch(e){}
Object.defineProperty(M,"addEventListener",{value:undefined,configurable:true,writable:true});
Object.defineProperty(M,"removeEventListener",{value:undefined,configurable:true,writable:true});
["MediaQueryList","ResizeObserver","PointerEvent","HTMLDialogElement","createImageBitmap","BroadcastChannel","OffscreenCanvas","WebGL2RenderingContext","Notification","PushManager","requestIdleCallback","structuredClone","WeakRef"].forEach(function(k){try{delete window[k]}catch(e){}});
delete Array.prototype.at;delete String.prototype.at;delete String.prototype.replaceAll;delete Object.hasOwn;delete Array.prototype.findLast;delete Array.prototype.findLastIndex;delete Array.prototype.toSorted;delete Promise.allSettled;delete String.prototype.matchAll;
delete Blob.prototype.arrayBuffer;delete Blob.prototype.text;delete Blob.prototype.stream;delete Crypto.prototype.randomUUID;delete HTMLFormElement.prototype.requestSubmit;
delete Element.prototype.setPointerCapture;delete Element.prototype.releasePointerCapture;delete Element.prototype.animate;delete Element.prototype.replaceChildren;
delete Navigator.prototype.locks;delete Navigator.prototype.connection;delete Navigator.prototype.deviceMemory;delete AbortSignal.timeout;delete AbortSignal.any;
var g=HTMLCanvasElement.prototype.getContext;HTMLCanvasElement.prototype.getContext=function(t){return t==="webgl2"?null:g.apply(this,arguments)};
var sup=CSS.supports.bind(CSS);CSS.supports=function(a,b){return /inset|aspect-ratio|dvh|svh|:has/.test(a+" "+(b||""))?false:sup.apply(null,arguments)};
var mm=window.matchMedia.bind(window);window.matchMedia=function(q){return mm(q)};
var stop=function(e){if(e.isTrusted)e.stopImmediatePropagation()};["pointerdown","pointermove","pointerup","pointercancel"].forEach(function(t){window.addEventListener(t,stop,true)});
window.__noGap=function(){[].forEach.call(document.querySelectorAll("body *"),function(e){if(/flex/.test(getComputedStyle(e).display))e.style.setProperty("gap","0px","important")})};window.__errs=[];window.addEventListener("error",function(e){__errs.push(String(e.message))});window.addEventListener("unhandledrejection",function(e){__errs.push("rejection: "+String(e.reason))});
})();</script>`;
http.createServer((q,r)=>{const h={...q.headers,"accept-encoding":"identity"};
 const p=http.request({port:target,path:q.url,method:q.method,headers:h},res=>{const ct=res.headers["content-type"]||"";const c=[];res.on("data",d=>c.push(d));res.on("end",()=>{let b=Buffer.concat(c);const H={...res.headers};delete H["content-length"];delete H["transfer-encoding"];
  if(/html/.test(ct))b=Buffer.from(b.toString().replace(/<head>/,"<head>"+strip));
  else if(/javascript/.test(ct)){try{acorn.parse(b.toString(),{ecmaVersion:2019})}catch(e){console.log("UNREADABLE",q.url,e.message);b=Buffer.from("throw new SyntaxError('iOS 12 cannot read "+q.url+"')")}}
  else if(/css/.test(ct)){let s=b.toString().replace(/@supports not \(inset:\s*0(?:px)?\)|@supports not \(aspect-ratio:\s*1\s*\/\s*1\)|@supports not \(height:\s*100dvh\)/g,"@supports (display:block)").replace(/([{;])inset:[^;}]*/g,"$1").replace(/([{;])aspect-ratio:(?!auto)[^;}]*/g,"$1").replace(/([{;])[a-z-]+:[^;}]*[ds]vh[^;}]*/g,"$1");
   b=Buffer.from(s)}
  H["cache-control"]="no-store";r.writeHead(res.statusCode,H);r.end(b)})});p.on("error",e=>{r.writeHead(502);r.end(String(e))});q.pipe(p)}).listen(listen,()=>console.log("old iPad view on",listen));
