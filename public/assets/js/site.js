"use strict";
(function () {
  var btn = document.querySelector(".menu-btn");
  var ul = document.querySelector("nav ul");
  if (btn && ul) {
    btn.addEventListener("click", function () {
      var open = ul.classList.toggle("open");
      btn.setAttribute("aria-expanded", String(open));
    });
  }
  var y = document.getElementById("year");
  if (y) y.textContent = String(new Date().getFullYear());

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) e.className = cls;
    if (text) e.textContent = text;
    return e;
  }
  function safeUrl(u) {
    try { var p = new URL(u, location.href); return /^https?:$/.test(p.protocol) ? p.href : null; }
    catch (_) { return null; }
  }
  function pick(val) {
    if (!val) return "";
    if (typeof val === "string") return val;
    var lang = window.SiteI18n ? window.SiteI18n.getLang() : "pt";
    return val[lang] || val.pt || val.en || "";
  }
  function card(item) {
    var c = el("article", "card");
    c.appendChild(el("h3", "", pick(item.title) || "—"));
    var desc = pick(item.description);
    if (desc) c.appendChild(el("p", "", desc));
    if (item.tags && item.tags.length) {
      var t = el("ul", "tags");
      item.tags.forEach(function (x) { t.appendChild(el("li", "", x)); });
      c.appendChild(t);
    }
    var href = item.url && safeUrl(item.url);
    if (href) {
      var p = el("p");
      var label = pick(item.linkText) || (window.SiteI18n ? window.SiteI18n.t("js.open") : "Abrir →");
      var a = el("a", "", label);
      a.href = href; a.rel = "noopener";
      p.appendChild(a); c.appendChild(p);
    }
    return c;
  }

  var feedCache = {};
  function renderFeeds() {
    document.querySelectorAll("[data-feed]").forEach(function (box) {
      var src = box.getAttribute("data-feed");
      var key = box.getAttribute("data-key");
      var req = feedCache[src] || (feedCache[src] = fetch(src, { cache: "no-cache" }).then(function (r) {
        if (!r.ok) throw new Error(r.status);
        return r.json();
      }));
      req.then(function (data) {
        var list = key ? data[key] : data;
        if (!list || !list.length) return;
        box.textContent = "";
        list.forEach(function (i) { box.appendChild(card(i)); });
      }).catch(function () { /* mantém placeholder */ });
    });
  }

  renderFeeds();
  document.addEventListener("langchange", renderFeeds);
})();
