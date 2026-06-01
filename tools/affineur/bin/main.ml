open Core
open Async
open Cohttp_async
open Affineur_lib

let version = Version.version

let static_cache_control =
  if String.equal version "dev"
  then "no-cache"
  else "public, max-age=31536000, immutable"
;;

let asset_path path = sprintf "%s?v=%s" path (Uri.pct_encode version)

let json_response ~status body =
  let headers = Cohttp.Header.of_list [ "content-type", "application/json" ] in
  Server.respond_string ~status ~headers body
;;

let html_response ~status body =
  let headers = Cohttp.Header.of_list [ "content-type", "text/html; charset=utf-8" ] in
  Server.respond_string ~status ~headers body
;;

(* Escape text for safe interpolation into HTML element content and double
   quoted attribute values. Everything we template (commit messages, service
   names, system fields) is data we don't control, so it all goes through this. *)
let escape s =
  String.concat_map s ~f:(function
    | '&' -> "&amp;"
    | '<' -> "&lt;"
    | '>' -> "&gt;"
    | '"' -> "&quot;"
    | '\'' -> "&#39;"
    | c -> String.of_char c)
;;

(* Current wall-clock time in UTC, formatted like "2026-05-31 14:03:07 UTC". *)
let utc_now () =
  let now = Time_ns.now () in
  Time_ns.to_string_iso8601_basic now ~zone:Time_float.Zone.utc
  |> String.substr_replace_all ~pattern:"T" ~with_:" "
  |> fun s ->
  (* Drop the sub-second and offset suffix, keep "YYYY-MM-DD HH:MM:SS". *)
  Option.value_map (String.lsplit2 s ~on:'.') ~default:s ~f:fst
  ^ " UTC"
;;

(* Retro CRT terminal theme. Ported from the previous Bonsai SPA's HTML shell
   and inline styles so the server-rendered page keeps the same look: green
   phosphor text on a near-black background, scanline overlay, and a few accent
   colours for state and SHAs. *)
let style =
  {|
    :root {
      --background: oklch(0.08 0.01 240);
      --foreground: oklch(0.85 0.15 142);
      --secondary-foreground: oklch(0.7 0.12 142);
      --muted-foreground: oklch(0.62 0.08 142);
      --border: oklch(0.25 0.05 142);
      --terminal-green: oklch(0.75 0.2 142);
      --terminal-amber: oklch(0.7 0.18 80);
      --terminal-red: oklch(0.6 0.2 25);
      --terminal-cyan: oklch(0.7 0.12 200);
      --scanline: rgba(0, 0, 0, 0.1);
      --scrollbar-track: oklch(0.11 0.015 240);
      --scrollbar-thumb: oklch(0.34 0.08 142);
      --scrollbar-thumb-hover: oklch(0.48 0.13 142);
    }

    * {
      box-sizing: border-box;
      scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track);
      scrollbar-width: thin;
    }

    *::-webkit-scrollbar {
      width: 0.75rem;
      height: 0.75rem;
    }

    *::-webkit-scrollbar-track {
      background:
        repeating-linear-gradient(
          0deg,
          transparent,
          transparent 2px,
          var(--scanline) 2px,
          var(--scanline) 4px
        ),
        var(--scrollbar-track);
      border: 1px solid rgba(112, 255, 166, 0.08);
    }

    *::-webkit-scrollbar-thumb {
      background:
        linear-gradient(180deg, rgba(112, 255, 166, 0.3), rgba(112, 255, 166, 0.08)),
        var(--scrollbar-thumb);
      border: 2px solid var(--scrollbar-track);
      border-radius: 0;
      box-shadow: 0 0 6px rgba(112, 255, 166, 0.28);
    }

    *::-webkit-scrollbar-thumb:hover {
      background:
        linear-gradient(180deg, rgba(112, 255, 166, 0.42), rgba(112, 255, 166, 0.12)),
        var(--scrollbar-thumb-hover);
    }

    *::-webkit-scrollbar-corner {
      background: var(--scrollbar-track);
    }

    html, body {
      margin: 0;
      background: var(--background);
      color: var(--foreground);
      font-family: "JetBrains Mono", "Geist Mono", ui-monospace, "SF Mono", Menlo, Consolas, monospace;
      font-size: 15px;
      line-height: 1.6;
      -webkit-font-smoothing: antialiased;
    }

    .crt-overlay {
      pointer-events: none;
      position: fixed;
      inset: 0;
      background: repeating-linear-gradient(
        0deg,
        transparent,
        transparent 2px,
        var(--scanline) 2px,
        var(--scanline) 4px
      );
      z-index: 100;
    }

    @keyframes flicker {
      0%, 100% { opacity: 1; }
      50% { opacity: 0.98; }
    }
    .crt-flicker { animation: flicker 0.15s infinite; }

    @media (prefers-reduced-motion: reduce) {
      .crt-flicker { animation: none; }
    }

    .sr-only {
      position: absolute;
      width: 1px;
      height: 1px;
      padding: 0;
      margin: -1px;
      overflow: hidden;
      clip: rect(0, 0, 0, 0);
      white-space: nowrap;
      border: 0;
    }

    .page {
      max-width: 56rem;
      margin: 0 auto;
      padding: 3rem 2rem;
      color: var(--terminal-green);
    }

    h1.title {
      font-size: 2.25rem;
      font-weight: 700;
      margin: 0.5rem 0 0 0;
      color: var(--terminal-green);
      text-shadow: 0 0 5px var(--terminal-green), 0 0 10px var(--terminal-green);
    }

    .section-header {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      margin: 2.5rem 0 1.5rem 0;
    }
    .section-header span {
      font-weight: 700;
      font-size: 1.25rem;
      letter-spacing: 0.12em;
      color: var(--terminal-green);
      text-shadow: 0 0 5px var(--secondary-foreground), 0 0 10px var(--secondary-foreground);
    }

    .service {
      display: flex;
      align-items: center;
      gap: 0.6rem;
      margin-bottom: 0.75rem;
    }
    a {
      color: inherit;
      text-decoration: underline;
      text-decoration-thickness: 0.08em;
      text-underline-offset: 0.18em;
    }
    a:hover { color: var(--foreground); }
    a:focus-visible,
    button:focus-visible {
      outline: 2px solid var(--terminal-cyan);
      outline-offset: 3px;
    }
    .breadcrumb {
      display: flex;
      flex-wrap: wrap;
      gap: 0.5rem;
      margin-bottom: 1rem;
      color: var(--muted-foreground);
    }
    .breadcrumb a { color: var(--terminal-cyan); }
    .breadcrumb .current { color: var(--foreground); }
    .service .dot {
      width: 0.55rem;
      height: 0.55rem;
      border-radius: 50%;
      text-shadow: 0 0 5px currentColor, 0 0 10px currentColor;
    }
    .service .name { font-weight: 700; color: var(--foreground); }
    .service .name a { color: var(--foreground); }
    .service-state {
      color: var(--muted-foreground);
      font-size: 0.82rem;
    }

    .state-active { color: var(--terminal-green); }
    .state-failed { color: var(--terminal-red); }
    .state-inactive { color: var(--muted-foreground); }
    .state-other { color: var(--terminal-amber); }

    .dot.state-active { background: var(--terminal-green); color: var(--terminal-green); }
    .dot.state-failed { background: var(--terminal-red); color: var(--terminal-red); }
    .dot.state-inactive { background: var(--muted-foreground); color: var(--muted-foreground); }
    .dot.state-other { background: var(--terminal-amber); color: var(--terminal-amber); }

    .bg-active { background: rgba(74, 222, 128, 0.04); }
    .bg-failed { background: rgba(239, 68, 68, 0.05); border-color: rgba(239, 68, 68, 0.35); }
    .bg-inactive { background: rgba(255, 255, 255, 0.02); }
    .bg-other { background: rgba(212, 160, 23, 0.05); border-color: rgba(212, 160, 23, 0.35); }

    .prompt-body {
      display: flex;
      flex-direction: column;
      gap: 1rem;
      margin-top: 0.45rem;
    }
    .prompt .sigil { color: var(--terminal-cyan); }
    .prompt .cmd { color: var(--muted-foreground); }

    .output {
      display: flex;
      align-items: center;
      gap: 0.75rem;
      min-width: 0;
      margin-top: 0.25rem;
    }
    .output-label {
      flex: 0 0 5rem;
    }
    .output-percent {
      flex: 0 0 3rem;
      text-align: right;
    }
    .bright { color: var(--foreground); }
    .dim { color: var(--muted-foreground); }

    .resource-stack {
      display: grid;
      gap: 1rem;
    }
    .resource-panel {
      display: block;
      padding: 1rem 1.1rem;
      border: 1px solid var(--border);
      border-radius: 6px;
      background: rgba(0, 0, 0, 0.18);
    }
    .resource-heading {
      display: flex;
      justify-content: space-between;
      align-items: center;
      gap: 1rem;
      color: var(--terminal-green);
      font-size: 1rem;
      font-weight: 700;
      letter-spacing: 0.12em;
      text-transform: uppercase;
      text-shadow: 0 0 5px var(--secondary-foreground), 0 0 10px var(--secondary-foreground);
    }
    .resource-heading h3 {
      margin: 0;
      font: inherit;
      letter-spacing: inherit;
    }
    .resource-heading .stamp {
      color: var(--muted-foreground);
      font-size: 0.78rem;
      font-weight: 400;
      text-shadow: none;
    }
    .resource-actions {
      display: flex;
      align-items: center;
      gap: 0.6rem;
    }
    .live-toggle {
      display: none;
      appearance: none;
      border: 1px solid var(--border);
      border-radius: 4px;
      padding: 0.15rem 0.45rem;
      background: rgba(0, 0, 0, 0.2);
      color: var(--terminal-cyan);
      font: inherit;
      font-size: 0.72rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
      cursor: pointer;
    }
    live-resource-card:defined .live-toggle {
      display: inline-flex;
    }
    .live-toggle:hover {
      color: var(--foreground);
      border-color: var(--terminal-cyan);
    }
    .live-toggle[aria-pressed="true"] {
      color: var(--terminal-amber);
      border-color: rgba(212, 160, 23, 0.45);
    }
    .resource-grid {
      display: grid;
      grid-template-columns: minmax(0, 1fr) minmax(0, 1.4fr);
      grid-template-areas:
        "hardware usage"
        "probes usage";
      gap: 1rem;
      margin-top: 0.85rem;
    }
    @media (max-width: 720px) {
      .resource-grid {
        grid-template-columns: 1fr;
        grid-template-areas:
          "hardware"
          "usage"
          "probes";
      }
    }
    .hardware-panel { grid-area: hardware; }
    .probes-panel { grid-area: probes; }
    .usage-panel { grid-area: usage; }
    .inventory-eyebrow {
      color: var(--terminal-cyan);
      font-size: 0.78rem;
      letter-spacing: 0.12em;
      text-transform: uppercase;
    }
    .inventory-title {
      margin-top: 0.45rem;
      color: var(--foreground);
      font-weight: 700;
    }
    .inventory-probe {
      color: var(--muted-foreground);
      overflow-wrap: anywhere;
    }
    .resource-label {
      color: var(--terminal-amber);
      font-size: 0.78rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
    }
    .usage-body { margin-top: 0.45rem; }

    .bar {
      --percent: 0;
      flex: 1 1 auto;
      display: flex;
      align-items: center;
      min-width: 8rem;
      white-space: nowrap;
      letter-spacing: 0;
    }
    .bar .track-edge { color: var(--muted-foreground); }
    .bar .filled,
    .bar .empty {
      display: block;
      height: 1em;
      min-width: 0;
      background: repeating-linear-gradient(
        90deg,
        currentColor 0,
        currentColor 0.6ch,
        transparent 0.6ch,
        transparent 1ch
      );
    }
    .bar .filled {
      flex: 0 0 calc(var(--percent) * 1%);
      color: var(--terminal-green);
      text-shadow: 0 0 5px var(--secondary-foreground), 0 0 10px var(--secondary-foreground);
    }
    .bar .empty {
      flex: 1 1 auto;
      color: var(--border);
    }

    table.df { border-collapse: collapse; width: 100%; }
    table.df td { padding: 0.35rem 0.75rem 0.35rem 0; white-space: nowrap; }
    table.df td.num { text-align: right; }
    table.df th {
      text-align: left;
      padding: 0 0.75rem 0.35rem 0;
      letter-spacing: 0.05em;
      color: var(--muted-foreground);
      font-weight: 400;
    }
    table.df th.num { text-align: right; }
    .df-wrap { margin-top: 0.5rem; }

    .commit {
      display: flex;
      align-items: baseline;
      gap: 1.5rem;
      padding: 0.6rem 0;
      border-bottom: 1px solid var(--border);
    }
    .commit .sha { font-weight: 700; min-width: 5rem; color: var(--terminal-amber); }
    .commit .msg { color: var(--foreground); }
    .commits-wrap { padding-left: 1.25rem; margin-top: 0.5rem; }

    .footer { text-align: center; margin: 4rem 0 2rem 0; color: var(--muted-foreground); }
    .footer .name { font-weight: 700; color: var(--terminal-green); }

    .error { padding: 0.5rem 0; color: var(--terminal-red); }

    .unit-panel {
      padding: 1.25rem 1.5rem;
      border: 1px solid var(--border);
      border-radius: 6px;
      background: rgba(255, 255, 255, 0.02);
    }
    .unit-summary {
      display: flex;
      align-items: flex-start;
      justify-content: space-between;
      gap: 1rem;
      flex-wrap: wrap;
      margin-bottom: 1rem;
    }
    .unit-heading {
      display: flex;
      align-items: center;
      gap: 0.6rem;
      font-weight: 700;
      color: var(--foreground);
    }
    .unit-description { color: var(--muted-foreground); margin-top: 0.4rem; }
    .unit-grid {
      display: grid;
      grid-template-columns: repeat(auto-fit, minmax(13rem, 1fr));
      gap: 0.75rem 1.25rem;
    }
    .unit-kv .key {
      display: block;
      color: var(--terminal-cyan);
      font-size: 0.8rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
    }
    .unit-kv .val {
      display: block;
      color: var(--foreground);
      overflow-wrap: anywhere;
    }
    systemd-log-stream {
      display: block;
      height: min(34rem, 70vh);
      overflow: auto;
      padding: 1rem 1.25rem;
      border: 1px solid var(--border);
      border-radius: 6px;
      background: rgba(0, 0, 0, 0.28);
    }
    systemd-log-stream:focus-visible {
      outline: 2px solid var(--terminal-cyan);
      outline-offset: 3px;
    }
    .log-line {
      white-space: pre-wrap;
      overflow-wrap: anywhere;
      color: var(--secondary-foreground);
    }
    .log-line::before {
      content: "> ";
      color: var(--terminal-cyan);
    }
  |}
;;

(* The only client-side JavaScript on the page: custom elements subscribe to
   Server-Sent Events streams and swap pushed HTML fragments into small data
   targets. Rendering stays on the server (no duplicated markup or styling in
   JS); the server decides when to push and the client just listens.

   Usage: <live-resource-card src="/events/system/cpu">...</live-resource-card>
   The initial children are server-rendered, so each card is fully populated
   before any JS runs and degrades gracefully if JS is off.

   EventSource is opened in [connectedCallback] and closed in
   [disconnectedCallback], so the connection never outlives the element. Each
   card also owns a pause/resume button; pausing closes only that card's stream,
   which stops its server-side producer loop once the pipe closes. *)
let app_js =
  {|"use strict";
customElements.define("live-resource-card", class extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute("src");
    if (!src) return;
    this.src = src;
    this.target = this.querySelector("[data-live-resource-target]");
    if (!this.target) return;
    this.toggle = this.querySelector("[data-live-toggle]");
    this.paused = false;
    this.open();
    if (this.toggle) {
      this.toggle.addEventListener("click", () => {
        this.paused = !this.paused;
        this.renderToggle();
        if (this.paused) this.close();
        else this.open();
      });
      this.renderToggle();
    }
  }
  open() {
    this.close();
    this.es = new EventSource(this.src);
    this.es.onmessage = (e) => {
      if (!this.paused) this.target.innerHTML = e.data;
    };
    // On error the browser retries automatically; keep the current content.
  }
  close() {
    if (this.es) {
      this.es.close();
      this.es = null;
    }
  }
  renderToggle() {
    if (!this.toggle) return;
    const label = this.toggle.dataset.liveLabel || "resource";
    this.toggle.setAttribute("aria-pressed", String(this.paused));
    this.toggle.setAttribute("aria-label", this.paused ? `Resume ${label} updates` : `Pause ${label} updates`);
    this.toggle.textContent = this.paused ? "Paused" : "Live";
    this.toggle.title = this.paused ? "Resume live updates" : "Pause live updates";
  }
  disconnectedCallback() {
    this.close();
  }
});

customElements.define("live-footer", class extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute("src");
    if (!src) return;
    this.es = new EventSource(src);
    this.es.onmessage = (e) => { this.innerHTML = e.data; };
  }
  disconnectedCallback() {
    if (this.es) this.es.close();
  }
});

customElements.define("systemd-unit-info", class extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute("src");
    if (!src) return;
    this.es = new EventSource(src);
    this.es.onmessage = (e) => { this.innerHTML = e.data; };
  }
  disconnectedCallback() {
    if (this.es) this.es.close();
  }
});

customElements.define("systemd-log-stream", class extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute("src");
    if (!src) return;
    this.lines = this.querySelector(".log-lines") || this;
    this.es = new EventSource(src);
    this.es.onmessage = (e) => {
      const shouldStick = this.scrollTop + this.clientHeight >= this.scrollHeight - 24;
      const placeholder = this.lines.querySelector("[data-log-placeholder]");
      if (placeholder) placeholder.remove();
      const template = document.createElement("template");
      template.innerHTML = e.data;
      this.lines.append(template.content);
      while (this.lines.childElementCount > 500) {
        this.lines.firstElementChild.remove();
      }
      if (shouldStick) this.scrollTop = this.scrollHeight;
    };
  }
  disconnectedCallback() {
    if (this.es) this.es.close();
  }
});
|}
;;

(* Encode an HTML fragment as the body of a single SSE "message" event. Each
   line of the payload needs its own "data:" prefix, and a blank line
   terminates the event. The browser rejoins the data lines with "\n", which is
   why we split on newlines here. *)
let sse_event html =
  let data_lines =
    String.split_lines html |> List.map ~f:(fun line -> "data: " ^ line)
  in
  String.concat ~sep:"\n" data_lines ^ "\n\n"
;;

let sse_headers =
  Cohttp.Header.of_list
    [ "content-type", "text/event-stream"
    ; "cache-control", "no-cache"
    ; "connection", "keep-alive"
    ]
;;

let stream_sse ?(delay = Time_float.Span.of_sec 1.) render =
  let reader, writer = Pipe.create () in
  don't_wait_for
    (let rec loop () =
       if Pipe.is_closed writer
       then return ()
       else (
         let%bind html = render () in
         let%bind () = Pipe.write_if_open writer (sse_event html) in
         let%bind () = Clock.after delay in
         loop ())
     in
     let%map () = loop () in
     Pipe.close writer);
  Server.respond_with_pipe ~headers:sse_headers reader
;;

let js_response ~status body =
  let headers =
    Cohttp.Header.of_list
      [ "content-type", "application/javascript; charset=utf-8"
      ; "cache-control", static_cache_control
      ]
  in
  Server.respond_string ~status ~headers body
;;

let css_response ~status body =
  let headers =
    Cohttp.Header.of_list
      [ "content-type", "text/css; charset=utf-8"
      ; "cache-control", static_cache_control
      ]
  in
  Server.respond_string ~status ~headers body
;;

let page_shell ~title ~main =
  sprintf
    {|<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>%s</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;700&display=swap" rel="stylesheet">
  <link rel="stylesheet" href="%s">
</head>
<body class="crt-flicker">
  <main class="page">%s</main>
  <div class="crt-overlay"></div>
  <script src="%s" defer></script>
</body>
</html>|}
    (escape title)
    (asset_path "/style.css")
    main
    (asset_path "/app.js")
;;

(* Section header: uppercase glowing title, matching the SPA's section dividers. *)
let section_header title =
  sprintf {|<h2 class="section-header"><span>%s</span></h2>|} (escape title)
;;

type hardware_item =
  { slot : string
  ; title : string
  ; probes : string list
  }

let cpu_hardware =
  { slot = "cpu0"
  ; title = "Intel Xeon X5690 @ 3.47 GHz, 6 cores / 12 threads"
  ; probes =
      [ "lscpu | sed -n 's/^Model name:[[:space:]]*//p; s/^CPU(s):[[:space:]]*//p; s/^Thread(s) per core:[[:space:]]*//p'"
      ; "awk '/^cpu/ { print }' /proc/stat && sleep 0.2 && awk '/^cpu/ { print }' /proc/stat"
      ; "grep -E '^(model name|processor)' /proc/cpuinfo"
      ]
  }
;;

let memory_hardware =
  { slot = "dimm2-4"
  ; title = "48 GB DDR3 ECC 1333MHz SDRAM"
  ; probes =
      [ "sudo dmidecode --type memory | sed -n '/Memory Device/,/^$/p' | grep -E 'Size:|Type:|Speed:|Locator:|Part Number:'"
      ; "free -h"
      ; "grep -E '^(MemTotal|MemAvailable):' /proc/meminfo"
      ]
  }
;;

let storage_hardware =
  { slot = "nvme0n1"
  ; title = "NVMe: Samsung SSD 970 EVO 500GB"
  ; probes =
      [ "lsblk -o NAME,MODEL,SIZE,TYPE,MOUNTPOINTS && nvme list"
      ; "df -h -x tmpfs -x devtmpfs -x squashfs -x overlay -x efivarfs"
      ]
  }
;;

(* A shell prompt line: a cyan "$" followed by the dimmed command text. *)
let prompt_line cmd =
  sprintf
    {|<div class="prompt"><span class="sigil">$ </span><span class="cmd">%s</span></div>|}
    (escape cmd)
;;

let prompt_body prompts =
  sprintf {|<div class="prompt-body">%s</div>|} (String.concat prompts)
;;

let render_hardware { slot; title; probes = _ } =
  sprintf
    {|<div class="hardware-panel">
      <div class="inventory-eyebrow">%s</div>
      <div class="inventory-title">%s</div>
    </div>|}
    (escape slot)
    (escape title)
;;

let render_probes { slot = _; title = _; probes } =
  let probe_lines =
    probes
    |> List.map ~f:prompt_line
    |> prompt_body
  in
  sprintf
    {|<div class="probes-panel">
      <div class="inventory-probe"><span class="resource-label">probes</span>%s</div>
    </div>|}
    probe_lines
;;

let resource_panel ~heading ?stamp ?src hardware ~usage =
  let tag, src_attr, toggle_html =
    match src with
    | Some src ->
      ( "live-resource-card"
      , sprintf {| src="%s"|} (escape src)
      , sprintf
          {|<button type="button" class="live-toggle" data-live-toggle data-live-label="%s" aria-label="Pause %s updates" aria-pressed="false">Live</button>|}
          (escape heading)
          (escape heading)
      )
    | None -> "section", "", ""
  in
  let stamp_html =
    Option.value_map
      stamp
      ~default:""
      ~f:(fun stamp -> sprintf {|<span class="stamp">%s</span>|} (escape stamp))
  in
  sprintf
    {|<%s class="resource-panel"%s>
      <div class="resource-heading"><h3>%s</h3><span class="resource-actions">%s%s</span></div>
      <div class="resource-grid">%s</div>
    </%s>|}
    tag
    src_attr
    (escape heading)
    stamp_html
    toggle_html
    (String.concat
       [ render_hardware hardware
       ; sprintf
           {|<div class="usage-panel"><div class="resource-label">usage</div><div class="usage-body" data-live-resource-target>%s</div></div>|}
           usage
       ; render_probes hardware
       ])
    tag
;;

let error_block msg = sprintf {|<div class="error">Error: %s</div>|} (escape msg)

(* A CSS-sized progress bar: the filled and empty regions are flex children, so
   the bar expands to whatever horizontal space the usage row has available. *)
let progress_bar ~percent =
  let percent = Int.max 0 (Int.min 100 percent) in
  sprintf
    {|<span class="bar" style="--percent:%d" aria-hidden="true"><span class="track-edge">[ </span><span class="filled"></span><span class="empty"></span><span class="track-edge"> ]</span></span>|}
    percent
;;

(* Map an active-state to the css suffix used to theme a service card, its
   status dot, and its badge. *)
let state_class = function
  | "active" -> "active"
  | "failed" -> "failed"
  | "inactive" -> "inactive"
  | _ -> "other"
;;

let service_path unit = "/services/" ^ Uri.pct_encode unit

let event_path kind unit =
  sprintf "/events/services/%s/%s" (Uri.pct_encode unit) kind
;;

let render_service
  { Systemd.name
  ; description = _
  ; load_state = _
  ; active_state
  ; sub_state = _
  ; unit_file_state = _
  ; main_pid = _
  ; active_since = _
  ; _
  }
  =
  let sc = state_class active_state in
  sprintf
    {|<div class="service"><span class="dot state-%s" aria-hidden="true"></span><span class="name"><a href="%s">%s</a></span><span class="service-state state-%s">%s</span></div>|}
    sc
    (escape (service_path name))
    (escape name)
    sc
    (escape active_state)
;;

let render_result result ~f =
  match result with
  | Ok value -> f value
  | Error msg -> error_block msg
;;

let render_services result =
  render_result result ~f:(fun services -> String.concat (List.map services ~f:render_service))
;;

let unit_kv key value =
  if String.is_empty value
  then ""
  else
    sprintf
      {|<div class="unit-kv"><span class="key">%s</span><span class="val">%s</span></div>|}
      (escape key)
      (escape value)
;;

let render_unit_info
  { Systemd.name
  ; description
  ; load_state
  ; active_state
  ; sub_state
  ; unit_file_state
  ; main_pid
  ; active_since
  ; fragment_path
  ; drop_in_paths
  ; exec_main_status
  ; restart
  }
  =
  let sc = state_class active_state in
  let pid = if String.( = ) main_pid "0" then "none" else main_pid in
  let state_label = sprintf "%s (%s)" active_state sub_state in
  sprintf
    {|<div class="unit-panel bg-%s">
      <div class="unit-summary">
        <div>
          <div class="unit-heading"><span class="dot state-%s" aria-hidden="true"></span><span>%s</span></div>
          <div class="unit-description">%s</div>
        </div>
        <span class="badge state-%s">%s</span>
      </div>
      <div class="unit-grid">%s</div>
    </div>|}
    sc
    sc
    (escape name)
    (escape description)
    sc
    (escape state_label)
    (String.concat
       [ unit_kv "Load state" load_state
       ; unit_kv "Unit file state" unit_file_state
       ; unit_kv "Main PID" pid
       ; unit_kv "Active since" active_since
       ; unit_kv "Restart" restart
       ; unit_kv "Exec status" exec_main_status
       ; unit_kv "Fragment path" fragment_path
       ; unit_kv "Drop-ins" drop_in_paths
       ])
;;

let render_unit_info_result result = render_result result ~f:render_unit_info
;;

let render_log_line line = sprintf {|<div class="log-line">%s</div>|} (escape line)

let render_disk_row { System.mount; size; used; avail; use_percent } =
  sprintf
    {|<tr><td class="dim">  %s</td><td class="num bright">%s</td><td class="num bright">%s</td><td class="num bright">%s</td><td class="num bright">%s%%</td></tr>|}
    (escape mount)
    (escape size)
    (escape used)
    (escape avail)
    (Int.to_string use_percent)
;;

(* A labeled progress-bar row: a fixed-width label, an ASCII bar, and the
   percentage. Used for the aggregate CPU, each CPU core, and memory so they
   share the same "graphics". *)
let labeled_bar ~label ~percent =
  sprintf
    {|<div class="output"><span class="sr-only">%s usage %d percent</span><span class="bright output-label" aria-hidden="true">%s</span>%s<span class="bright output-percent" aria-hidden="true">%d%%</span></div>|}
    (escape label)
    percent
    (escape label)
    (progress_bar ~percent)
    percent
;;

let render_cpu_usage ~cpu_percent ~cpu_per_core =
  let per_core_bars =
    String.concat
      (List.mapi cpu_per_core ~f:(fun i percent ->
         labeled_bar ~label:(sprintf "cpu%d" i) ~percent))
  in
  String.concat [ labeled_bar ~label:"CPU" ~percent:cpu_percent; per_core_bars ]
;;

let render_memory_usage { System.total; used; free; use_percent = mem_use_percent } =
  String.concat
    [ labeled_bar ~label:"MEM" ~percent:mem_use_percent
    ; sprintf
        {|<div class="output"><span class="dim">%s used / %s total / %s free</span></div>|}
        (escape used)
        (escape total)
        (escape free)
    ]
;;

let render_storage_usage disks =
  let df_header =
    {|<caption class="sr-only">Storage usage by mount point</caption><tr><th>MOUNT</th><th class="num">SIZE</th><th class="num">USED</th><th class="num">AVAIL</th><th class="num">USE%</th></tr>|}
  in
  let rows = String.concat (List.map disks ~f:render_disk_row) in
  sprintf {|<div class="df-wrap"><table class="df">%s%s</table></div>|} df_header rows
;;

let render_system = function
  | Error msg -> error_block msg
  | Ok system_info ->
    let { System.cpu_percent; cpu_per_core; memory; disks; _ } = system_info in
    String.concat
      [ {|<div class="resource-stack">|}
      ; resource_panel
          ~heading:"CPU"
          ~src:"/events/system/cpu"
          cpu_hardware
          ~usage:(render_cpu_usage ~cpu_percent ~cpu_per_core)
      ; resource_panel
          ~heading:"MEMORY"
          ~src:"/events/system/memory"
          memory_hardware
          ~usage:(render_memory_usage memory)
      ; resource_panel
          ~heading:"STORAGE"
          ~src:"/events/system/storage"
          storage_hardware
          ~usage:(render_storage_usage disks)
      ; {|</div>|}
      ]
;;

(* The system section's inner HTML. Each resource card contains a smaller live
   target so SSE updates replace only the changing usage data, not the static
   card shell. *)
let system_section system_info =
  String.concat [ section_header "SYSTEM RESOURCES"; render_system system_info ]
;;

let render_commits = function
  | Error msg -> error_block msg
  | Ok commits ->
    let row { Git.sha; message } =
      sprintf
        {|<div class="commit"><span class="sha">%s</span><span class="msg">%s</span></div>|}
        (escape (String.prefix sha 7))
        (escape message)
    in
    let rows = String.concat (List.map commits ~f:row) in
    String.concat
      [ prompt_body [ prompt_line "git log --oneline -5" ]
      ; sprintf {|<div class="commits-wrap">%s</div>|} rows
      ]
;;

let footer_fragment ?uptime () =
  let status =
    match uptime with
    | Some uptime -> sprintf "%s :: %s" (utc_now ()) uptime
    | None -> utc_now ()
  in
  sprintf
    {|<footer class="footer"><span class="dim">[ </span><span class="name">%s</span><span class="dim"> ]</span></footer>|}
    (escape status)
;;

let live_footer ?uptime () =
  sprintf
    {|<live-footer src="/events/footer">%s</live-footer>|}
    (footer_fragment ?uptime ())
;;

let handle_index (git : Git.t) (systemd : Systemd.t) (system : System.t) =
  (* Each section degrades to an inline error block if its source fails, so a
     single failing data source never takes down the whole page. *)
  let%bind (services, system_info), commits =
    Deferred.both
      (Deferred.both (systemd.services ()) (system.info ()))
      (git.recent_commits ())
  in
  let uptime =
    match system_info with
    | Ok { System.uptime; _ } -> Some uptime
    | Error _ -> None
  in
  let main =
    String.concat
      [ {|<h1 class="title">cheesegrater</h1>|}
      ; section_header "SERVICES"
      ; render_services services
      (* System resources update live over per-card SSE streams. The initial
         card contents are server-rendered, so the dashboard is populated before
         JS runs and each card can be paused independently. *)
      ; system_section system_info
      ; section_header "RECENT COMMITS"
      ; render_commits commits
      ; live_footer ?uptime ()
      ]
  in
  html_response ~status:`OK (page_shell ~title:"cheesegrater" ~main)
;;

let handle_service_page (systemd : Systemd.t) ~unit =
  let%bind service = systemd.service ~unit in
  match service with
  | Error msg ->
    html_response
      ~status:`Not_found
      (page_shell ~title:"Service not found | cheesegrater" ~main:(error_block msg))
  | Ok service ->
    let main =
      String.concat
        [ sprintf
            {|<nav class="breadcrumb" aria-label="Breadcrumb"><a href="/">cheesegrater</a><span aria-hidden="true">/</span><span class="current" aria-current="page">%s</span></nav>|}
            (escape service.name)
        ; sprintf {|<h1 class="title">%s</h1>|} (escape service.name)
        ; section_header "UNIT STATUS"
        ; sprintf
            {|<systemd-unit-info src="%s" aria-live="polite">%s</systemd-unit-info>|}
            (escape (event_path "status" service.name))
            (render_unit_info service)
        ; section_header "JOURNAL"
        ; prompt_body [ prompt_line (sprintf "journalctl -u %s -n 100 -f -o short-iso" service.name) ]
        ; sprintf
            {|<systemd-log-stream src="%s" role="log" aria-label="Journal output" tabindex="0"><div class="log-lines"><div class="dim" data-log-placeholder>connecting to journal...</div></div></systemd-log-stream>|}
            (escape (event_path "logs" service.name))
        ; live_footer ()
        ]
    in
    html_response
      ~status:`OK
      (page_shell ~title:(sprintf "%s | cheesegrater" service.name) ~main)
;;

let read_system_resource_usage (system : System.t) ~kind =
  match kind with
  | "cpu" ->
    let%map cpu_percent, cpu_per_core = system.cpu_usage () in
    render_cpu_usage ~cpu_percent ~cpu_per_core
  | "memory" ->
    let%map memory = system.memory () in
    render_result memory ~f:render_memory_usage
  | "storage" ->
    let%map disks = system.disks () in
    render_result disks ~f:render_storage_usage
  | _ -> return (error_block "unknown system resource")
;;

(* Server-Sent Events stream for one system resource's usage data. Every second
   we read the data source, render only the requested resource's changing data,
   and push it as one SSE message. The browser swaps it into that card's
   data-live-resource-target, leaving the static card shell untouched.

   The response body is a [Pipe] fed by a background loop. [Pipe.write_if_open]
   resolves only once the chunk is flushed, which paces the loop to the client:
   a slow or paused consumer applies backpressure rather than buffering without
   bound. When the client disconnects the pipe closes, [is_closed] becomes true,
   and the loop exits, ending the per-connection work. *)
let handle_events_system_resource (system : System.t) ~kind =
  stream_sse (fun () -> read_system_resource_usage system ~kind)
;;

let handle_events_footer (system : System.t) =
  stream_sse (fun () ->
    let%map uptime = system.uptime () in
    footer_fragment ~uptime ())
;;

let handle_events_service_status (systemd : Systemd.t) ~unit =
  stream_sse ~delay:(Time_float.Span.of_sec 2.) (fun () ->
    let%map service = systemd.service ~unit in
    render_unit_info_result service)
;;

let handle_events_service_logs (systemd : Systemd.t) ~unit =
  match%bind systemd.logs ~unit with
  | Error msg ->
    json_response
      ~status:`Not_found
      (Yojson.Safe.to_string (`Assoc [ "error", `String msg ]))
  | Ok logs ->
    let reader, writer = Pipe.create () in
    don't_wait_for
      (let rec loop () =
         if Pipe.is_closed writer
         then return ()
         else (
           match%bind Pipe.read logs with
           | `Eof -> return ()
           | `Ok line ->
             let%bind () = Pipe.write_if_open writer (sse_event (render_log_line line)) in
             loop ())
       in
       let%bind () = loop () in
       Pipe.close writer;
       return ());
    don't_wait_for
      (let%map () = Pipe.closed writer in
       Pipe.close_read logs);
    Server.respond_with_pipe ~headers:sse_headers reader
;;

let path_segments_after ~prefix path =
  match String.chop_prefix path ~prefix with
  | None -> None
  | Some "" -> None
  | Some rest -> Some (String.split rest ~on:'/')
;;

let parse_service_path path =
  match path_segments_after ~prefix:"/services/" path with
  | Some [ unit ] -> Some (Uri.pct_decode unit)
  | _ -> None
;;

let parse_service_event_path path =
  match path_segments_after ~prefix:"/events/services/" path with
  | Some [ unit; kind ] -> Some (Uri.pct_decode unit, kind)
  | _ -> None
;;

let parse_system_resource_event_path path =
  match String.chop_prefix path ~prefix:"/events/system/" with
  | None -> None
  | Some kind when List.mem [ "cpu"; "memory"; "storage" ] kind ~equal:String.equal ->
    Some kind
  | Some _ -> None
;;

let handler git systemd system ~body:_ _sock req =
  let path = Uri.path (Request.uri req) in
  match Request.meth req, path with
  | `GET, "/" -> handle_index git systemd system
  | `GET, "/style.css" -> css_response ~status:`OK style
  | `GET, "/app.js" -> js_response ~status:`OK app_js
  | `GET, "/events/footer" -> handle_events_footer system
  | `GET, "/health" -> json_response ~status:`OK {|{"status":"ok"}|}
  | `GET, "/version" ->
    json_response ~status:`OK (Printf.sprintf {|{"version":"%s"}|} version)
  | `GET, path ->
    (match
       ( parse_system_resource_event_path path
       , parse_service_path path
       , parse_service_event_path path )
     with
     | Some kind, _, _ -> handle_events_system_resource system ~kind
     | _, Some unit, _ -> handle_service_page systemd ~unit
     | _, _, Some (unit, "status") -> handle_events_service_status systemd ~unit
     | _, _, Some (unit, "logs") -> handle_events_service_logs systemd ~unit
     | _ -> json_response ~status:`Not_found {|{"error":"not found"}|})
  | _ -> json_response ~status:`Not_found {|{"error":"not found"}|}
;;

let use_fake_data_source () =
  Sys.getenv "AFFINEUR_DATA_SOURCE" |> Option.exists ~f:(String.equal "fake")
;;

let create_git_source () =
  if use_fake_data_source ()
  then (
    printf "data source: fake\n%!";
    Git_fake.create ())
  else (
    let repo_path = Sys.getenv "REPO_PATH" |> Option.value ~default:"/etc/nixos" in
    printf "data source: git (%s)\n%!" repo_path;
    Git_real.create ~repo_path)
;;

let create_systemd_source () =
  if use_fake_data_source () then Systemd_fake.create () else Systemd_real.create ()
;;

let create_system_source () =
  if use_fake_data_source () then System_fake.create () else System_real.create ()
;;

let is_expected_client_disconnect exn =
  Exn.to_string exn |> String.is_substring ~substring:"writer fd unexpectedly closed"
;;

let () =
  let port =
    Sys.getenv "PORT" |> Option.map ~f:Int.of_string |> Option.value ~default:8080
  in
  let git = create_git_source () in
  let systemd = create_systemd_source () in
  let system = create_system_source () in
  (* Log per-connection errors instead of raising: a browser aborting a request
     mid-response closes the socket and surfaces as a writer exception; with
     [`Raise] that single broken connection would take down the whole server.
     SSE endpoints reconnect routinely, so suppress the expected closed-writer
     exception while preserving logs for unexpected handler failures. *)
  let on_handler_error =
    `Call
      (fun _addr exn ->
        if not (is_expected_client_disconnect exn)
        then eprintf "[affineur] connection error: %s\n%!" (Exn.to_string exn))
  in
  let _server =
    Server.create
      ~on_handler_error
      (Tcp.Where_to_listen.of_port port)
      (handler git systemd system)
  in
  printf "affineur listening on port %d\n%!" port;
  never_returns (Scheduler.go ())
;;
