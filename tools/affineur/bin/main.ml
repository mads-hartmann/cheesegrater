open Core
open Async
open Cohttp_async
open Affineur_lib

let version = Version.version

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
  (match String.lsplit2 s ~on:'.' with
   | Some (head, _) -> head
   | None -> s)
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
      --muted-foreground: oklch(0.55 0.08 142);
      --border: oklch(0.25 0.05 142);
      --terminal-green: oklch(0.75 0.2 142);
      --terminal-amber: oklch(0.7 0.18 80);
      --terminal-red: oklch(0.6 0.2 25);
      --terminal-cyan: oklch(0.7 0.12 200);
      --scanline: rgba(0, 0, 0, 0.1);
    }

    * { box-sizing: border-box; }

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
      text-decoration: none;
    }
    a:hover { color: var(--foreground); }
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

    .prompt { margin-top: 1.25rem; }
    .prompt .sigil { color: var(--terminal-cyan); }
    .prompt .cmd { color: var(--muted-foreground); }

    .output { padding-left: 1.25rem; margin-top: 0.25rem; }
    .bright { color: var(--foreground); }
    .dim { color: var(--muted-foreground); }

    .resource-stack {
      display: grid;
      gap: 1rem;
    }
    .resource-panel {
      padding: 1rem 1.1rem;
      border: 1px solid var(--border);
      border-radius: 6px;
      background:
        linear-gradient(180deg, rgba(112, 255, 166, 0.035), rgba(255, 255, 255, 0.012)),
        rgba(0, 0, 0, 0.18);
    }
    .resource-heading {
      display: flex;
      justify-content: space-between;
      gap: 1rem;
      color: var(--terminal-green);
      font-size: 1rem;
      font-weight: 700;
      letter-spacing: 0.12em;
      text-transform: uppercase;
      text-shadow: 0 0 5px var(--secondary-foreground), 0 0 10px var(--secondary-foreground);
    }
    .resource-heading .stamp {
      color: var(--muted-foreground);
      font-size: 0.78rem;
      font-weight: 400;
      text-shadow: none;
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
      margin-top: 0.85rem;
      padding-top: 0.65rem;
      border-top: 1px solid var(--border);
      color: var(--muted-foreground);
      overflow-wrap: anywhere;
    }
    .inventory-probe .label {
      color: var(--terminal-amber);
      font-size: 0.78rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
    }
    .inventory-probe code {
      display: block;
      margin-top: 0.25rem;
      color: var(--foreground);
      font-family: inherit;
      white-space: normal;
    }
    .usage-title {
      color: var(--terminal-amber);
      font-size: 0.78rem;
      letter-spacing: 0.08em;
      text-transform: uppercase;
    }
    .usage-body { margin-top: 0.45rem; }

    .bar { white-space: pre; letter-spacing: -1px; }
    .bar .track-edge { color: var(--muted-foreground); }
    .bar .filled { color: var(--terminal-green); text-shadow: 0 0 5px var(--secondary-foreground), 0 0 10px var(--secondary-foreground); }
    .bar .empty { color: var(--border); }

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
    .df-wrap { padding-left: 1.25rem; margin-top: 0.5rem; }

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

(* The only client-side JavaScript on the page: a custom element that subscribes
   to a Server-Sent Events stream and swaps each pushed HTML fragment into place.
   Rendering stays on the server (no duplicated markup or styling in JS); the
   server decides when to push and the client just listens.

   Usage: <live-system src="/events/system">...</live-system>
   The initial children are the server-rendered fragment, so the section is
   fully populated before any JS runs and degrades gracefully if JS is off.

   EventSource is opened in [connectedCallback] and closed in
   [disconnectedCallback], so the connection never outlives the element. It also
   reconnects automatically on transient network errors, and the last pushed
   content stays in place until the next message arrives. *)
let app_js =
  {|"use strict";
customElements.define("live-system", class extends HTMLElement {
  connectedCallback() {
    const src = this.getAttribute("src");
    if (!src) return;
    this.es = new EventSource(src);
    this.es.onmessage = (e) => { this.innerHTML = e.data; };
    // On error the browser retries automatically; keep the current content.
  }
  disconnectedCallback() {
    if (this.es) this.es.close();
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

let js_response ~status body =
  let headers =
    Cohttp.Header.of_list [ "content-type", "application/javascript; charset=utf-8" ]
  in
  Server.respond_string ~status ~headers body
;;

let page_shell ~main =
  sprintf
    {|<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>cheesegrater</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;700&display=swap" rel="stylesheet">
  <style>%s</style>
</head>
<body class="crt-flicker">
  <div class="page">%s</div>
  <div class="crt-overlay"></div>
  <script src="/app.js" defer></script>
</body>
</html>|}
    style
    main
;;

(* Section header: uppercase glowing title, matching the SPA's section dividers. *)
let section_header title =
  sprintf {|<div class="section-header"><span>%s</span></div>|} (escape title)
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
    |> String.concat
  in
  sprintf
    {|<div class="probes-panel">
      <div class="inventory-probe"><span class="label">probes</span>%s</div>
    </div>|}
    probe_lines
;;

let resource_panel ~heading ?stamp hardware ~usage =
  sprintf
    {|<section class="resource-panel">
      <div class="resource-heading"><span>%s</span>%s</div>
      <div class="resource-grid">%s</div>
    </section>|}
    (escape heading)
    (match stamp with
     | Some stamp -> sprintf {|<span class="stamp">%s</span>|} (escape stamp)
     | None -> "")
    (String.concat
       [ render_hardware hardware
       ; sprintf
           {|<div class="usage-panel"><div class="usage-title">usage</div><div class="usage-body">%s</div></div>|}
           usage
       ; render_probes hardware
       ])
;;

let error_block msg = sprintf {|<div class="error">Error: %s</div>|} (escape msg)

(* An ASCII-style progress bar: [ filled empty ]. Mirrors the SPA's
   [progress_bar]: at least one filled block once percent > 0, clamped 0..100. *)
let progress_bar ~percent ~width_chars =
  let percent = Int.max 0 (Int.min 100 percent) in
  let filled = percent * width_chars / 100 in
  let filled = Int.max (if percent > 0 then 1 else 0) filled in
  let empty = width_chars - filled in
  sprintf
    {|<span class="bar"><span class="track-edge">[ </span><span class="filled">%s</span><span class="empty">%s</span><span class="track-edge"> ]</span></span>|}
    (String.make filled '#')
    (String.make empty '#')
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
    {|<div class="service"><span class="dot state-%s"></span><span class="name"><a href="%s">%s</a></span></div>|}
    sc
    (escape (service_path name))
    (escape name)
;;

let render_services = function
  | Error msg -> error_block msg
  | Ok services -> String.concat (List.map services ~f:render_service)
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
          <div class="unit-heading"><span class="dot state-%s"></span><span>%s</span></div>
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

let render_unit_info_result = function
  | Error msg -> error_block msg
  | Ok service -> render_unit_info service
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
    {|<div class="output"><span class="bright" style="display:inline-block;width:5rem">%s</span>%s<span class="bright" style="margin-left:1rem">%d%%</span></div>|}
    (escape label)
    (progress_bar ~percent ~width_chars:28)
    percent
;;

let render_system = function
  | Error msg -> error_block msg
  | Ok { System.uptime = _
       ; cpu_percent
       ; cpu_per_core
       ; cpu_model = _
       ; cpu_cores = _
       ; memory
       ; disks
       } ->
    let df_header =
      {|<tr><th>MOUNT</th><th class="num">SIZE</th><th class="num">USED</th><th class="num">AVAIL</th><th class="num">USE%</th></tr>|}
    in
    let rows = String.concat (List.map disks ~f:render_disk_row) in
    let per_core_bars =
      String.concat
        (List.mapi cpu_per_core ~f:(fun i percent ->
           labeled_bar ~label:(sprintf "cpu%d" i) ~percent))
    in
    let { System.total; used; free; use_percent = mem_use_percent } = memory in
    String.concat
      [ {|<div class="resource-stack">|}
      ; resource_panel
          ~heading:"CPU"
          cpu_hardware
          ~usage:
            (String.concat
               [ labeled_bar ~label:"CPU" ~percent:cpu_percent
               ; per_core_bars
               ])
      ; resource_panel
          ~heading:"MEMORY"
          memory_hardware
          ~usage:
            (String.concat
               [ labeled_bar ~label:"MEM" ~percent:mem_use_percent
               ; sprintf
                   {|<div class="output"><span class="dim">%s used / %s total / %s free</span></div>|}
                   (escape used)
                   (escape total)
                   (escape free)
               ])
      ; resource_panel
          ~heading:"STORAGE"
          storage_hardware
          ~usage:
            (sprintf {|<div class="df-wrap"><table class="df">%s%s</table></div>|} df_header rows)
      ; {|</div>|}
      ]
;;

(* The system section's inner HTML, rendered on its own so it can be returned
   both inside the full page and from the [/partials/system] endpoint that the
   client polls. *)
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
      [ prompt_line "git log --oneline -5"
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
    {|<div class="footer"><span class="dim">[ </span><span class="name">%s</span><span class="dim"> ]</span></div>|}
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
  let%bind services = systemd.services () in
  let%bind system_info = system.info () in
  let%bind commits = git.recent_commits () in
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
      (* System resources update live over SSE: the <live-system> element
         subscribes to /events/system and swaps in each pushed fragment. The
         initial children are the server-rendered section, so it is populated
         before any JS runs. *)
      ; sprintf
          {|<live-system src="/events/system">%s</live-system>|}
          (system_section system_info)
      ; section_header "RECENT COMMITS"
      ; render_commits commits
      ; live_footer ?uptime ()
      ]
  in
  html_response ~status:`OK (page_shell ~main)
;;

let handle_service_page (systemd : Systemd.t) ~unit =
  let%bind service = systemd.service ~unit in
  match service with
  | Error msg -> html_response ~status:`Not_found (page_shell ~main:(error_block msg))
  | Ok service ->
    let main =
      String.concat
        [ sprintf
            {|<nav class="breadcrumb"><a href="/">cheesegrater</a><span>/</span><span class="current">%s</span></nav>|}
            (escape service.name)
        ; sprintf {|<h1 class="title">%s</h1>|} (escape service.name)
        ; section_header "UNIT STATUS"
        ; sprintf
            {|<systemd-unit-info src="%s">%s</systemd-unit-info>|}
            (escape (event_path "status" service.name))
            (render_unit_info service)
        ; section_header "JOURNAL"
        ; prompt_line (sprintf "journalctl -u %s -n 100 -f -o short-iso" service.name)
        ; sprintf
            {|<systemd-log-stream src="%s"><div class="log-lines"><div class="dim" data-log-placeholder>connecting to journal...</div></div></systemd-log-stream>|}
            (escape (event_path "logs" service.name))
        ; live_footer ()
        ]
    in
    html_response ~status:`OK (page_shell ~main)
;;

let sse_headers =
  Cohttp.Header.of_list
    [ "content-type", "text/event-stream"
    ; "cache-control", "no-cache"
    ; "connection", "keep-alive"
    ]
;;

(* Server-Sent Events stream of the system section. Every second we read the
   data source, render the section, and push it as one SSE message. The browser
   swaps it into the <live-system> element.

   The response body is a [Pipe] fed by a background loop. [Pipe.write_if_open]
   resolves only once the chunk is flushed, which paces the loop to the client:
   a slow or paused consumer applies backpressure rather than buffering without
   bound. When the client disconnects the pipe closes, [is_closed] becomes true,
   and the loop exits, ending the per-connection work. *)
let handle_events_system (system : System.t) =
  let reader, writer = Pipe.create () in
  (* Producer loop: runs detached from the response so the headers are sent
     immediately and frames stream as they are produced. *)
  don't_wait_for
    (let rec loop () =
       if Pipe.is_closed writer
       then return ()
       else (
         let%bind system_info = system.info () in
         let frame = sse_event (system_section system_info) in
         let%bind () = Pipe.write_if_open writer frame in
         let%bind () = Clock.after (Time_float.Span.of_sec 1.) in
         loop ())
     in
     let%map () = loop () in
     Pipe.close writer);
  Server.respond_with_pipe ~headers:sse_headers reader
;;

let handle_events_footer (system : System.t) =
  let reader, writer = Pipe.create () in
  don't_wait_for
    (let rec loop () =
       if Pipe.is_closed writer
       then return ()
       else (
         let%bind system_info = system.info () in
         let uptime =
           match system_info with
           | Ok { System.uptime; _ } -> Some uptime
           | Error _ -> None
         in
         let frame = sse_event (footer_fragment ?uptime ()) in
         let%bind () = Pipe.write_if_open writer frame in
         let%bind () = Clock.after (Time_float.Span.of_sec 1.) in
         loop ())
     in
     let%map () = loop () in
     Pipe.close writer);
  Server.respond_with_pipe ~headers:sse_headers reader
;;

let handle_events_service_status (systemd : Systemd.t) ~unit =
  let reader, writer = Pipe.create () in
  don't_wait_for
    (let rec loop () =
       if Pipe.is_closed writer
       then return ()
       else (
         let%bind service = systemd.service ~unit in
         let frame = sse_event (render_unit_info_result service) in
         let%bind () = Pipe.write_if_open writer frame in
         let%bind () = Clock.after (Time_float.Span.of_sec 2.) in
         loop ())
     in
     let%map () = loop () in
     Pipe.close writer);
  Server.respond_with_pipe ~headers:sse_headers reader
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

let parse_service_path path =
  match String.chop_prefix path ~prefix:"/services/" with
  | None -> None
  | Some "" -> None
  | Some rest ->
    (match String.split rest ~on:'/' with
     | [ unit ] -> Some (Uri.pct_decode unit)
     | _ -> None)
;;

let parse_service_event_path path =
  match String.chop_prefix path ~prefix:"/events/services/" with
  | None -> None
  | Some rest ->
    (match String.split rest ~on:'/' with
     | [ unit; kind ] -> Some (Uri.pct_decode unit, kind)
     | _ -> None)
;;

let handler git systemd system ~body:_ _sock req =
  let path = Uri.path (Request.uri req) in
  match Request.meth req, path with
  | `GET, "/" -> handle_index git systemd system
  | `GET, "/app.js" -> js_response ~status:`OK app_js
  | `GET, "/events/system" -> handle_events_system system
  | `GET, "/events/footer" -> handle_events_footer system
  | `GET, path when Option.is_some (parse_service_path path) ->
    let unit = Option.value_exn (parse_service_path path) in
    handle_service_page systemd ~unit
  | `GET, path when Option.is_some (parse_service_event_path path) ->
    (match Option.value_exn (parse_service_event_path path) with
     | unit, "status" -> handle_events_service_status systemd ~unit
     | unit, "logs" -> handle_events_service_logs systemd ~unit
     | _ -> json_response ~status:`Not_found {|{"error":"not found"}|})
  | `GET, "/health" -> json_response ~status:`OK {|{"status":"ok"}|}
  | `GET, "/version" ->
    json_response ~status:`OK (Printf.sprintf {|{"version":"%s"}|} version)
  | _ -> json_response ~status:`Not_found {|{"error":"not found"}|}
;;

let create_git_source () =
  match Sys.getenv "AFFINEUR_DATA_SOURCE" with
  | Some "fake" ->
    printf "data source: fake\n%!";
    Git_fake.create ()
  | _ ->
    let repo_path = Sys.getenv "REPO_PATH" |> Option.value ~default:"/etc/nixos" in
    printf "data source: git (%s)\n%!" repo_path;
    Git_real.create ~repo_path
;;

let create_systemd_source () =
  match Sys.getenv "AFFINEUR_DATA_SOURCE" with
  | Some "fake" -> Systemd_fake.create ()
  | _ -> Systemd_real.create ()
;;

let create_system_source () =
  match Sys.getenv "AFFINEUR_DATA_SOURCE" with
  | Some "fake" -> System_fake.create ()
  | _ -> System_real.create ()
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
     [`Raise] that single broken connection would take down the whole server. *)
  let on_handler_error =
    `Call
      (fun _addr exn -> eprintf "[affineur] connection error: %s\n%!" (Exn.to_string exn))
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
