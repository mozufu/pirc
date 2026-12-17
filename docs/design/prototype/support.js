// pirc 設計原型的本機檢視器（簡化版，非設計工具的執行環境）。
// 支援：{{hole}}、sc-if、sc-for、dc-import、事件（onClick 等）、網址參數當 props（?start=chats&dark=true）。
// 子元件（dc-import）從 dc-bundle.js 讀取，所以直接用瀏覽器打開檔案（file://）也能看。
// 重繪時對 DOM 做就地比對更新，元素會保留，所以 CSS 轉場與動畫可以正常播放。
if (!window.__DC_SOURCES) document.write('<script src="./dc-bundle.js"></scr' + 'ipt>');
(function () {
  window.DCLogic = class {
    constructor(props) { this.props = props || {}; this.state = {}; }
    setState(p) { this.state = Object.assign({}, this.state, typeof p === 'function' ? p(this.state) : p); if (this.__rerender) this.__rerender(); }
    forceUpdate() { if (this.__rerender) this.__rerender(); }
  };
  const cache = {};
  function parseDoc(d) {
    const xdc = d.querySelector('x-dc');
    const sc = d.querySelector('script[data-dc-script]');
    let Cls = null;
    try { Cls = new Function('DCLogic', sc.textContent + ';return Component;')(window.DCLogic); } catch (e) { console.error('compile', e); }
    return { xdc, Cls, props: JSON.parse(sc.getAttribute('data-props') || '{}') };
  }
  function load(name) {
    if (cache[name]) return cache[name];
    let src = window.__DC_SOURCES && window.__DC_SOURCES[name];
    if (!src) { const x = new XMLHttpRequest(); x.open('GET', name + '.dc.html', false); x.send(); src = x.responseText; }
    const d = new DOMParser().parseFromString(src, 'text/html');
    cache[name] = parseDoc(d);
    d.querySelectorAll('x-dc helmet style').forEach((s) => document.head.appendChild(s.cloneNode(true)));
    return cache[name];
  }
  function lookup(path, scope) {
    path = path.trim();
    if (path === 'true') return true; if (path === 'false') return false; if (path === 'null') return null;
    if (/^-?\d+(\.\d+)?$/.test(path)) return parseFloat(path);
    if (/^['"].*['"]$/.test(path)) return path.slice(1, -1);
    let v = scope; for (const k of path.split('.')) { if (v == null) return undefined; v = v[k]; } return v;
  }
  const whole = /^\s*\{\{([^}]+)\}\}\s*$/;
  const interp = (s, scope) => s.replace(/\{\{([^}]+)\}\}/g, (m, p) => { const v = lookup(p, scope); return v == null ? '' : String(v); });
  const camel = (s) => s.replace(/-([a-z])/g, (m, c) => c.toUpperCase());
  function listen(el, ev) {
    el.__ls = el.__ls || {};
    if (el.__ls[ev]) return; el.__ls[ev] = true;
    el.addEventListener(ev, (e) => { const f = el.__h && el.__h[ev]; if (f) { if (ev === 'click') e.stopPropagation(); f(e); } });
  }
  function renderChildren(src, dst, scope) { for (const n of Array.from(src.childNodes)) renderNode(n, dst, scope); }
  function renderNode(n, dst, scope) {
    if (n.nodeType === 3) { dst.appendChild(document.createTextNode(interp(n.textContent, scope))); return; }
    if (n.nodeType !== 1) return;
    const tag = n.tagName.toLowerCase();
    if (tag === 'helmet') return;
    if (tag === 'sc-if') { const a = n.getAttribute('value'); const m = a.match(whole); const v = m ? lookup(m[1], scope) : a; if (v && v !== 'false') renderChildren(n, dst, scope); return; }
    if (tag === 'sc-for') { const m = n.getAttribute('list').match(whole); const list = m ? lookup(m[1], scope) : []; const as = n.getAttribute('as') || 'item'; (list || []).forEach((it, i) => renderChildren(n, dst, Object.assign({}, scope, { [as]: it, $index: i }))); return; }
    if (tag === 'dc-import') {
      const props = {};
      for (const at of Array.from(n.attributes)) { if (at.name === 'name' || at.name.startsWith('hint-')) continue; const m = at.value.match(whole); props[camel(at.name)] = m ? lookup(m[1], scope) : interp(at.value, scope); }
      const wrap = document.createElement('div'); wrap.style.display = 'contents'; dst.appendChild(wrap);
      mount(load(n.getAttribute('name')), props, wrap, true); return;
    }
    const svg = n.namespaceURI === 'http://www.w3.org/2000/svg';
    const el = svg ? document.createElementNS(n.namespaceURI, n.tagName) : document.createElement(tag);
    let val;
    for (const at of Array.from(n.attributes)) {
      if (at.name.startsWith('hint-')) continue;
      const m = at.value.match(whole);
      if (/^on[a-z]+$/i.test(at.name) && m) {
        const fn = lookup(m[1], scope);
        if (typeof fn === 'function') { let ev = at.name.slice(2).toLowerCase(); if (ev === 'change' && (tag === 'textarea' || tag === 'input')) ev = 'input'; el.__h = el.__h || {}; el.__h[ev] = fn; listen(el, ev); }
        continue;
      }
      const v = m ? lookup(m[1], scope) : interp(at.value, scope);
      if (at.name === 'value' && (tag === 'textarea' || tag === 'input' || tag === 'select')) { val = v == null ? '' : String(v); continue; }
      if (v === false || v == null) continue;
      el.setAttribute(at.name, v === true ? '' : String(v));
    }
    renderChildren(n, el, scope);
    if (val !== undefined) { el.value = val; el.__val = val; }
    dst.appendChild(el);
  }
  function morph(old, nw) {
    if (old.nodeType === 3) { if (old.nodeValue !== nw.nodeValue) old.nodeValue = nw.nodeValue; return; }
    for (const a of Array.from(old.attributes)) if (!nw.hasAttribute(a.name)) old.removeAttribute(a.name);
    for (const a of Array.from(nw.attributes)) if (old.getAttribute(a.name) !== a.value) old.setAttribute(a.name, a.value);
    old.__h = nw.__h; if (nw.__h) Object.keys(nw.__h).forEach((ev) => listen(old, ev));
    const oc = Array.from(old.childNodes), nc = Array.from(nw.childNodes);
    for (let i = 0; i < nc.length; i++) {
      const o = oc[i], n = nc[i];
      if (!o) { old.appendChild(n); continue; }
      if (o.nodeType !== n.nodeType || o.nodeName !== n.nodeName) { old.replaceChild(n, o); continue; }
      morph(o, n);
    }
    for (let i = nc.length; i < oc.length; i++) old.removeChild(oc[i]);
    if (nw.__val !== undefined && old.value !== nw.__val) old.value = nw.__val;
  }
  function mount(def, props, container, fresh) {
    const defaults = {};
    for (const k in def.props) if (def.props[k] && 'default' in def.props[k]) defaults[k] = def.props[k].default;
    const inst = def.Cls ? new def.Cls(Object.assign({}, props)) : { renderVals() { return {}; } };
    let first = true;
    const render = () => {
      let vals = {}; try { vals = inst.renderVals() || {}; } catch (e) { console.error('renderVals', e); }
      const tmp = document.createElement('div'); renderChildren(def.xdc, tmp, vals);
      if (first || fresh) { container.innerHTML = ''; Array.from(tmp.childNodes).forEach((c) => container.appendChild(c)); first = false; }
      else morph(container, Object.assign(tmp, {}));
    };
    inst.__rerender = () => { fresh = false; render(); };
    render();
    if (inst.componentDidMount) inst.componentDidMount();
    return inst;
  }
  window.addEventListener('DOMContentLoaded', () => {
    const def = parseDoc(document);
    document.querySelectorAll('x-dc helmet style, x-dc helmet link').forEach((s) => document.head.appendChild(s.cloneNode(true)));
    const root = document.createElement('div'); def.xdc.replaceWith(root);
    const props = {};
    new URLSearchParams(location.search).forEach((v, k) => { props[k] = v === 'true' ? true : v === 'false' ? false : (/^-?\d+(\.\d+)?$/.test(v) ? parseFloat(v) : v); });
    mount(def, props, root);
    window.__ready = true;
  });
})();
