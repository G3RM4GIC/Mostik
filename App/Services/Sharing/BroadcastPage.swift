import Foundation

/// The page that people see after scanning the QR code. It is self-contained,
/// because the viewers may have no internet connection.
enum BroadcastPage {
    static func html(title: String) -> String {
        template.replacingOccurrences(of: "{{TITLE}}", with: title)
    }

    private static let template = #"""
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <meta name="robots" content="noindex">
    <title>{{TITLE}}</title>
    <style>
      :root { color-scheme: light dark; --bg: #ffffff; --fg: #14171c; --soft: #5a6270; --line: #e3e6eb; --original: #1f4e9e; --translation: #a33b12; --size: 30px; }
      @media (prefers-color-scheme: dark) { :root { --bg: #0e1116; --fg: #f2f4f7; --soft: #a5adba; --line: #2a303a; --original: #9cc2ff; --translation: #ffb48c; } }
      * { box-sizing: border-box; }
      body { margin: 0; background: var(--bg); color: var(--fg); font: 16px/1.4 -apple-system, system-ui, "Segoe UI", Roboto, sans-serif; }
      header { position: sticky; top: 0; display: flex; align-items: center; gap: 12px; padding: 12px 20px; padding-top: max(12px, env(safe-area-inset-top)); background: var(--bg); border-bottom: 1px solid var(--line); }
      #status { display: flex; align-items: center; gap: 8px; flex: 1; font-weight: 600; min-width: 0; }
      #dot { width: 10px; height: 10px; border-radius: 50%; background: #9aa3b0; flex: none; }
      .live #dot { background: #1f9d55; }
      .lost #dot { background: #c8372d; }
      button { font: inherit; font-weight: 600; min-width: 44px; height: 44px; padding: 0 12px; border: 1px solid var(--line); border-radius: 12px; background: transparent; color: var(--fg); cursor: pointer; }
      button[aria-pressed="true"] { background: var(--fg); color: var(--bg); }
      button:focus-visible { outline: 3px solid var(--original); outline-offset: 2px; }
      main { max-width: 860px; margin: 0 auto; padding: 8px 20px 40vh; }
      article { padding: 18px 0; border-bottom: 1px solid var(--line); scroll-margin-bottom: 25vh; }
      .meta { color: var(--soft); font-size: 14px; }
      .translation { color: var(--translation); font-size: var(--size); line-height: 1.25; font-weight: 600; margin: 4px 0 0; overflow-wrap: anywhere; }
      .original { color: var(--original); font-size: calc(var(--size) * .6); margin: 6px 0 0; overflow-wrap: anywhere; }
      .hide-original .original { display: none; }
      #draft { opacity: .75; }
      #empty { color: var(--soft); padding: 40px 0; }
      @media (prefers-reduced-motion: no-preference) { article { animation: appear .25s ease-out; } @keyframes appear { from { opacity: 0; transform: translateY(8px); } } }
    </style>
    </head>
    <body>
    <header>
      <div id="status" role="status"><span id="dot"></span><span id="state"></span></div>
      <button id="toggle" aria-pressed="true"></button>
      <button id="smaller">A−</button>
      <button id="larger">A+</button>
    </header>
    <main>
      <div id="list" aria-live="polite"></div>
      <article id="draft" hidden><p class="translation" dir="auto"></p><p class="original" dir="auto"></p></article>
      <p id="empty"></p>
    </main>
    <script>
    (function () {
      var texts = {
        en: { live: "Live", paused: "Paused", lost: "Connecting again…", empty: "The translation appears here as soon as somebody speaks.", original: "Original", smaller: "Smaller text", larger: "Larger text" },
        de: { live: "Live", paused: "Pausiert", lost: "Verbindung wird wiederhergestellt …", empty: "Die Übersetzung erscheint hier, sobald jemand spricht.", original: "Original", smaller: "Kleinere Schrift", larger: "Größere Schrift" },
        ru: { live: "В эфире", paused: "Пауза", lost: "Восстанавливаем связь…", empty: "Перевод появится здесь, как только кто-нибудь заговорит.", original: "Оригинал", smaller: "Мельче", larger: "Крупнее" }
      };
      var code = (navigator.language || "en").slice(0, 2);
      var t = texts[code] || texts.en;
      document.documentElement.lang = texts[code] ? code : "en";
      var $ = function (id) { return document.getElementById(id); };
      var list = $("list"), draft = $("draft"), body = document.body, known = {};
      $("empty").textContent = t.empty;
      $("toggle").textContent = t.original;
      $("smaller").setAttribute("aria-label", t.smaller);
      $("larger").setAttribute("aria-label", t.larger);

      var size = 30;
      function resize(step) {
        size = Math.min(80, Math.max(18, size + step));
        document.documentElement.style.setProperty("--size", size + "px");
      }
      $("smaller").onclick = function () { resize(-4); };
      $("larger").onclick = function () { resize(4); };
      $("toggle").onclick = function () {
        var hidden = body.classList.toggle("hide-original");
        this.setAttribute("aria-pressed", String(!hidden));
      };

      function setState(name) {
        body.classList.toggle("live", name === "live");
        body.classList.toggle("lost", name === "lost");
        $("state").textContent = t[name];
      }
      function fill(article, item) {
        var translation = article.querySelector(".translation"), original = article.querySelector(".original");
        translation.textContent = item.translation || item.original;
        translation.lang = item.translation ? item.target : item.source;
        original.textContent = item.translation ? item.original : "";
        original.lang = item.source;
      }
      function render(data) {
        var nearEnd = window.innerHeight + window.scrollY > document.documentElement.scrollHeight - window.innerHeight * .6;
        var current = {};
        (data.sentences || []).forEach(function (item) {
          current[item.id] = true;
          var article = known[item.id];
          if (!article) {
            article = document.createElement("article");
            article.innerHTML = '<div class="meta"></div><p class="translation" dir="auto"></p><p class="original" dir="auto"></p>';
            known[item.id] = article;
            list.appendChild(article);
          }
          article.querySelector(".meta").textContent = [item.time, item.speaker].filter(Boolean).join(" · ");
          fill(article, item);
        });
        Object.keys(known).forEach(function (id) {
          if (!current[id]) { known[id].remove(); delete known[id]; }
        });
        draft.hidden = !(data.draft && data.draft.original);
        if (!draft.hidden) { fill(draft, data.draft); }
        $("empty").hidden = !draft.hidden || Object.keys(known).length > 0;
        setState(data.listening ? "live" : "paused");
        if (nearEnd) { (draft.hidden ? list.lastElementChild || draft : draft).scrollIntoView({ block: "nearest" }); }
      }

      setState("lost");
      var source = new EventSource(location.pathname.replace(/\/$/, "") + "/events");
      source.onmessage = function (event) {
        try { render(JSON.parse(event.data)); } catch (error) { /* wait for the next message */ }
      };
      source.onerror = function () { setState("lost"); };
    })();
    </script>
    </body>
    </html>
    """#
}
