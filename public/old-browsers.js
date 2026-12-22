/* Fallbacks for old browsers, such as the first iPad Air (iOS 12). Loaded ONLY by browsers that need it: see
   src/components/old-browser-support.tsx. Every block checks first and never replaces something the browser has.
   Write plain ES5 here (var, function, no arrow functions): this file is served as it is, without a build step. */
(function () {
  "use strict";
  var w = window;

  // Screen-size and motion changes: Safari before 14 only has addListener. Without this every page crashes.
  // Safari 12 hides the name MediaQueryList, so take the shared parent from a real one instead of looking it up.
  function addListening(target) {
    target.addEventListener = function (type, fn) { if (type === "change" && this.addListener) this.addListener(fn); };
    target.removeEventListener = function (type, fn) { if (type === "change" && this.removeListener) this.removeListener(fn); };
  }
  if (w.matchMedia && !w.matchMedia("all").addEventListener) {
    addListening(Object.getPrototypeOf(w.matchMedia("all")));
    if (!w.matchMedia("all").addEventListener) {
      var original = w.matchMedia;
      w.matchMedia = function (query) {
        var m = original.call(w, query);
        if (!m.addEventListener) addListening(m);
        return m;
      };
    }
  }

  // Knowing what is on screen (iOS 12.0 and 12.1 don't): treat everything as visible.
  if (!w.IntersectionObserver) {
    w.IntersectionObserver = function (callback) {
      var self = this;
      self.observe = function (el) {
        setTimeout(function () {
          var r = el.getBoundingClientRect();
          callback([{ target: el, isIntersecting: true, intersectionRatio: 1, boundingClientRect: r, intersectionRect: r, rootBounds: null, time: 0 }], self);
        }, 0);
      };
      self.unobserve = self.disconnect = function () {};
      self.takeRecords = function () { return []; };
    };
  }

  if (!Array.prototype.at) {
    Object.defineProperty(Array.prototype, "at", {
      configurable: true, writable: true,
      value: function (i) { i = Math.trunc(i) || 0; return this[i < 0 ? this.length + i : i]; }
    });
  }

  // Unique file names for uploads. Uses the browser's secure random numbers.
  if (w.crypto && w.crypto.getRandomValues && !w.crypto.randomUUID) {
    w.crypto.randomUUID = function () {
      var b = w.crypto.getRandomValues(new Uint8Array(16));
      b[6] = (b[6] & 15) | 64;
      b[8] = (b[8] & 63) | 128;
      var s = "";
      for (var i = 0; i < 16; i++) s += (i === 4 || i === 6 || i === 8 || i === 10 ? "-" : "") + (b[i] + 256).toString(16).slice(1);
      return s;
    };
  }

  if (w.Blob && !w.Blob.prototype.arrayBuffer) {
    w.Blob.prototype.arrayBuffer = function () { return new Response(this).arrayBuffer(); };
  }

  // Sending a form from code (staff sign in and out, filters): press a hidden button, so the form is checked and
  // sent exactly as if someone had pressed it.
  if (w.HTMLFormElement && !w.HTMLFormElement.prototype.requestSubmit) {
    w.HTMLFormElement.prototype.requestSubmit = function (submitter) {
      if (submitter) { submitter.click(); return; }
      var b = document.createElement("button");
      b.type = "submit";
      b.style.display = "none";
      this.appendChild(b);
      b.click();
      this.removeChild(b);
    };
  }

  // Size changes: report once at the start, then whenever the window changes size or turns.
  if (!w.ResizeObserver) {
    w.ResizeObserver = function (callback) {
      var self = this, items = [];
      function check() {
        var changed = [];
        items.forEach(function (it) {
          var r = it.el.getBoundingClientRect();
          if (r.width !== it.w || r.height !== it.h) {
            it.w = r.width; it.h = r.height;
            changed.push({ target: it.el, contentRect: { x: 0, y: 0, top: 0, left: 0, width: r.width, height: r.height, right: r.width, bottom: r.height } });
          }
        });
        if (changed.length) callback(changed, self);
      }
      function later() { setTimeout(check, 60); }
      self.observe = function (el) {
        if (!items.length) { w.addEventListener("resize", later); w.addEventListener("orientationchange", later); }
        items.push({ el: el, w: -1, h: -1 });
        setTimeout(check, 0);
      };
      self.unobserve = function (el) { items = items.filter(function (it) { return it.el !== el; }); };
      self.disconnect = function () { items = []; w.removeEventListener("resize", later); w.removeEventListener("orientationchange", later); };
    };
  }

  // Opening a chosen photo so it can be made smaller before it is uploaded.
  if (!w.createImageBitmap) {
    w.createImageBitmap = function (blob) {
      return new Promise(function (resolve, reject) {
        var url = URL.createObjectURL(blob), img = new Image();
        img.onload = function () { img.close = function () {}; resolve(img); setTimeout(function () { URL.revokeObjectURL(url); }, 10000); };
        img.onerror = function () { URL.revokeObjectURL(url); reject(new Error("The picture couldn't be opened.")); };
        img.src = url;
      });
    };
  }

  // Pop-up boxes (School policy). The look is in old-browsers.css.
  if (!w.HTMLDialogElement) {
    var el = w.HTMLElement.prototype;
    el.showModal = el.show = function () { this.setAttribute("open", ""); };
    el.close = function () {
      if (!this.hasAttribute("open")) return;
      this.removeAttribute("open");
      this.dispatchEvent(new Event("close"));
    };
  }

  // Finger drawing and swiping (the signature box, the home page pictures): turn touches into pointer events.
  if (!w.PointerEvent) {
    var ep = w.Element.prototype;
    if (!ep.setPointerCapture) { ep.setPointerCapture = ep.releasePointerCapture = function () {}; ep.hasPointerCapture = function () { return false; }; }
    var names = { touchstart: "pointerdown", touchmove: "pointermove", touchend: "pointerup", touchcancel: "pointercancel" };
    Object.keys(names).forEach(function (type) {
      document.addEventListener(type, function (e) {
        var t = e.changedTouches[0];
        if (!t || !e.target || !e.target.dispatchEvent) return;
        var p = new Event(names[type], { bubbles: true, cancelable: true });
        ["clientX", "clientY", "pageX", "pageY", "screenX", "screenY"].forEach(function (k) { p[k] = t[k]; });
        p.pointerId = 1; p.pointerType = "touch"; p.isPrimary = true; p.button = type === "touchmove" ? -1 : 0;
        p.buttons = type === "touchstart" || type === "touchmove" ? 1 : 0; p.pressure = p.buttons ? 0.5 : 0; p.width = p.height = 1;
        e.target.dispatchEvent(p);
        // Drawing must not scroll the page (new browsers do this with the touch-none class).
        if (type === "touchmove" && e.cancelable && e.target.closest && e.target.closest(".touch-none")) e.preventDefault();
      }, { capture: true, passive: false });
    });
  }
})();
