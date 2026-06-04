open Core
open Async
open Cohttp_async
open Mdq_lib

let version = Version.version

let json_response ~status body =
  let headers =
    Cohttp.Header.of_list [ ("content-type", "application/json") ]
  in
  Server.respond_string ~status ~headers body

let html_response ~status body =
  let headers =
    Cohttp.Header.of_list [ ("content-type", "text/html; charset=utf-8") ]
  in
  Server.respond_string ~status ~headers body

let exit_with_error message =
  Out_channel.output_string stderr message;
  Out_channel.newline stderr;
  Out_channel.flush stderr;
  Core_unix.exit_immediately 1

(* Escape text for safe interpolation into HTML element content and double
   quoted attribute values. The page body produced by cmarkit is already
   sanitized HTML and is emitted verbatim; everything we template ourselves
   (titles, entry names, hrefs) goes through this. *)
let escape s =
  String.concat_map s ~f:(function
    | '&' -> "&amp;"
    | '<' -> "&lt;"
    | '>' -> "&gt;"
    | '"' -> "&quot;"
    | '\'' -> "&#39;"
    | c -> String.of_char c)

(* The browse URL for a frontmatter [key]/[value] pair, e.g. clicking the
   [intro] tag goes to [/-/browse?key=tags&value=intro]. The [/-/] prefix is
   reserved so it never collides with a served folder, and both parts are
   percent-encoded for safe use in the query string. *)
let browse_href ~key ~value =
  sprintf "/-/browse?key=%s&value=%s" (Uri.pct_encode key)
    (Uri.pct_encode value)

(* Render a list of frontmatter values as links to their browse pages, e.g. the
   [tags] field becomes a row of clickable tags. [css_class] selects the pill
   styling (["tag"] for tags, ["tag type"] to set the [type] apart). *)
let render_meta_links ~key ~css_class items =
  List.map items ~f:(fun value ->
      sprintf {|<a class="%s" href="%s">%s</a>|} css_class
        (escape (browse_href ~key ~value))
        (escape value))
  |> String.concat ~sep:" "

let style =
  {|
    :root {
      --paper: #f3f4ef;
      --ink: #23221d;
      --muted: #63685f;
      --faint: #858b81;
      --rule: #cbd2c7;
      --link: #125da8;
      --link-dark: #0b4279;
      --green: #3d6f54;
      --amber: #8b5e15;
      --code: #e6eadf;
      --mark: #fff1a8;
      --scrollbar-track: #e6eadf;
      --scrollbar-thumb: #a9b2a6;
      --scrollbar-thumb-hover: #125da8;
    }
    * { box-sizing: border-box; letter-spacing: 0; scrollbar-color: var(--scrollbar-thumb) var(--scrollbar-track); scrollbar-width: thin; }
    *::-webkit-scrollbar { width: 0.7rem; height: 0.7rem; }
    *::-webkit-scrollbar-track { background: var(--scrollbar-track); border-left: 1px solid var(--rule); }
    *::-webkit-scrollbar-thumb { background: var(--scrollbar-thumb); border: 2px solid var(--scrollbar-track); border-radius: 999px; }
    *::-webkit-scrollbar-thumb:hover { background: var(--scrollbar-thumb-hover); }
    *::-webkit-scrollbar-corner { background: var(--scrollbar-track); }
    body {
      margin: 0;
      background:
        linear-gradient(rgba(255,255,255,0.22) 1px, transparent 1px),
        var(--paper);
      background-size: 100% 1.65rem;
      color: var(--ink);
      font-family: ui-serif, Georgia, "Times New Roman", serif;
      line-height: 1.62;
    }
    .main { width: min(100%, 54rem); margin: 0 auto; padding: 1.25rem 1rem 4rem; }
    .site-header { margin: 0 0 1.75rem; padding: 0 0 1rem; }
    .masthead { margin-bottom: 0.8rem; }
    .brand { color: var(--ink); font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 1rem; font-weight: 700; text-decoration: none; }
    .search-form { display: grid; grid-template-columns: 1fr auto; gap: 0.5rem; align-items: stretch; }
    .search-input,
    .search-button {
      border: 1px solid var(--rule);
      border-radius: 3px;
      background: rgba(255,255,255,0.36);
      color: var(--ink);
      font: 0.95rem/1.2 ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    }
    .search-input { min-width: 0; padding: 0.72rem 0.78rem; }
    .search-input:focus { outline: 2px solid rgba(18,93,168,0.22); border-color: var(--link); }
    .search-button { padding: 0 0.9rem; color: var(--link-dark); cursor: pointer; }
    .search-button:hover { border-color: var(--link); background: rgba(255,255,255,0.52); }
    .sr-only { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0,0,0,0); white-space: nowrap; }
    .muted { color: var(--muted); }
    h1, h2, h3 { line-height: 1.22; margin: 1.4rem 0 0.65rem; font-weight: 700; }
    h1 { font-size: 2.2rem; }
    h2 { font-size: 1.45rem; }
    h3 { font-size: 1.12rem; }
    p { margin: 0 0 1rem; }
    a { color: var(--link); text-decoration-thickness: 1px; text-underline-offset: 0.16em; }
    a:hover { color: var(--link-dark); }
    .listing-title { margin-bottom: 0.35rem; }
    .list-count { margin: 0 0 0.8rem; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.82rem; }
    .listing { list-style: none; margin: 1rem 0 0; padding: 0; }
    .entry { padding: 0.9rem 0; }
    .entry-title { color: var(--ink); font-weight: 700; text-decoration: none; }
    .entry-title:hover { color: var(--link-dark); text-decoration: underline; }
    .entry-excerpt { margin: 0.45rem 0 0; color: var(--muted); font-size: 0.93rem; }
    .entry-meta { display: flex; flex-wrap: wrap; gap: 0.35rem; margin-top: 0.5rem; }
    .tag { display: inline-block; padding: 1px 7px; border-radius: 3px; background: rgba(255,255,255,0.28); border: 1px solid var(--rule); color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.72rem; text-decoration: none; line-height: 1.45; }
    .tag:hover { color: var(--link-dark); border-color: var(--link); text-decoration: none; }
    .tag.type { background: rgba(61,111,84,0.12); border-color: rgba(61,111,84,0.32); color: var(--green); }
    table { border-collapse: collapse; width: 100%; }
    th, td { text-align: left; padding: 6px 10px; }
    th { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.82rem; color: var(--muted); }
    pre { background: var(--code); padding: 1rem; border: 1px solid var(--rule); border-radius: 3px; overflow-x: auto; }
    code { font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.92em; }
    pre code { background: none; }
    blockquote { margin: 1rem 0; padding: 0.2rem 0 0.2rem 1rem; border-left: 3px solid var(--rule); color: var(--muted); }
    mark { background: var(--mark); color: var(--ink); }
    .frontmatter { margin: 0 0 1.35rem; padding: 0.65rem 0; font-size: 0.86rem; }
    .frontmatter .fm-row { display: grid; grid-template-columns: 8rem 1fr; gap: 0.5rem; padding: 2px 0; }
    .frontmatter dt { margin: 0; font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-weight: 700; color: var(--muted); }
    .frontmatter dd { margin: 0; }
    .document > :first-child { margin-top: 0; }
    .document ul, .document ol { padding-left: 1.4rem; }
    .document li { margin: 0.15rem 0; }
    .site-footer { margin-top: 2rem; color: var(--muted); font-family: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace; font-size: 0.78rem; }
    @media (max-width: 42rem) {
      .main { padding-top: 0.8rem; }
      .search-form { grid-template-columns: 1fr; }
      .search-button { min-height: 2.65rem; }
      .frontmatter .fm-row { grid-template-columns: 1fr; gap: 0.05rem; }
      h1 { font-size: 1.8rem; }
    }
  |}

let plural count singular =
  if count = 1 then sprintf "1 %s" singular else sprintf "%d %ss" count singular

let render_footer ({ Docs.note_count; tag_count } : Docs.stats) =
  sprintf {|<footer class="site-footer">%s · %s</footer>|}
    (plural note_count "note") (plural tag_count "tag")

let page_shell ~title ~query ~stats ~main =
  sprintf
    {|<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>%s</title>
  <style>%s</style>
</head>
<body>
  <main class="main">
    <header class="site-header">
      <div class="masthead">
        <a class="brand" href="/">mdq_</a>
      </div>
      <form class="search-form" method="get" action="/-/search">
        <label class="sr-only" for="mdq-search">Search Markdown</label>
        <input id="mdq-search" class="search-input" type="search" name="q" value="%s" placeholder="title:upgrade or full text">
        <button class="search-button" type="submit">search</button>
      </form>
    </header>
    %s
    %s
  </main>
</body>
</html>|}
    (escape title) style (escape query) main (render_footer stats)

let page_response (docs : Docs.t) ~status ~title ~query ~main =
  let%bind stats = docs.stats () in
  html_response ~status (page_shell ~title ~query ~stats ~main)

(* Render frontmatter as a definition list shown above the document body.
   Empty frontmatter (the common case) renders nothing, so pages without a
   metadata block look exactly as before. *)
let render_frontmatter (fields : Frontmatter.t) =
  match fields with
  | [] -> ""
  | _ ->
      let rows =
        List.map fields ~f:(fun { Frontmatter.key; value; items } ->
            (* [type] and [tags] become links to their browse pages so a reader can
           jump from a document to everything sharing that metadata. Every
           other field renders as its plain display string. *)
            let rendered =
              match key with
              | "type" -> render_meta_links ~key ~css_class:"tag type" items
              | "tags" -> render_meta_links ~key ~css_class:"tag" items
              | _ -> escape value
            in
            sprintf {|<div class="fm-row"><dt>%s</dt><dd>%s</dd></div>|}
              (escape key) rendered)
        |> String.concat ~sep:"\n"
      in
      sprintf {|<dl class="frontmatter">%s</dl>|} rows

let render_listing ?(show_header = true) ~title entries =
  let items =
    List.map entries ~f:(fun { Docs.name; path; type_; tags; excerpt; _ } ->
        (* Show the page's type and tags next to its title, each linking to its
         browse page. Directories carry no metadata, so this is empty for them. *)
        let type_links =
          render_meta_links ~key:"type" ~css_class:"tag type" type_
        in
        let tag_links = render_meta_links ~key:"tags" ~css_class:"tag" tags in
        let meta =
          match (type_links, tag_links) with
          | "", "" -> ""
          | _ ->
              sprintf {|<span class="entry-meta">%s</span>|}
                (String.concat ~sep:" "
                   (List.filter [ type_links; tag_links ]
                      ~f:(Fn.non String.is_empty)))
        in
        let excerpt =
          Option.value_map excerpt ~default:"" ~f:(fun text ->
              sprintf {|<p class="entry-excerpt">%s</p>|} (escape text))
        in
        sprintf
          {|<li class="entry">
  <a class="entry-title" href="%s">%s</a>
  %s
  %s
</li>|}
          (escape path) (escape name) meta excerpt)
    |> String.concat ~sep:"\n"
  in
  let count = List.length entries in
  let count_label =
    if count = 1 then "1 entry" else sprintf "%d entries" count
  in
  let body =
    match entries with
    | [] -> {|<p class="muted">Empty.</p>|}
    | _ -> sprintf {|<ul class="listing">%s</ul>|} items
  in
  if show_header then
    sprintf {|<h1 class="listing-title">%s</h1><p class="list-count">%s</p>%s|}
      (escape title) (escape count_label) body
  else body

let handle_content (docs : Docs.t) path =
  let%bind content = docs.resolve path in
  match content with
  | Docs.Page { title; frontmatter; html } ->
      (* cmarkit already renders the document's own [<h1>], so emit the body
       verbatim rather than prepending another heading. Any frontmatter is
       shown as a small metadata block above it. *)
      let main =
        render_frontmatter frontmatter
        ^ sprintf {|<article class="document">%s</article>|} html
      in
      page_response docs ~status:`OK ~title ~query:"" ~main
  | Docs.Listing { title; entries } ->
      let show_header = not (String.equal path "/") in
      page_response docs ~status:`OK ~title ~query:""
        ~main:(render_listing ~show_header ~title entries)
  | Docs.Not_found ->
      let main = {|<h1>Not found</h1><p class="muted">No such page.</p>|} in
      page_response docs ~status:`Not_found ~title:"Not found" ~query:"" ~main

(* Browse pages: list every document whose [tags] or [type] frontmatter
   matches the requested value. The [key]/[value] come from the query string
   (e.g. [/-/browse?key=tags&value=intro]). An unknown [key] or a missing
   value yields an empty listing rather than an error. *)
let handle_browse (docs : Docs.t) uri =
  let param name = Uri.get_query_param uri name in
  match (param "key", param "value") with
  | Some key, Some value when not (String.is_empty value) -> (
      let%bind content = docs.query ~key ~value in
      match content with
      | Docs.Listing { title; entries } ->
          let main =
            match entries with
            | [] ->
                sprintf {|<h1>%s</h1><p class="muted">No pages match.</p>|}
                  (escape title)
            | _ -> render_listing ~title entries
          in
          page_response docs ~status:`OK ~title ~query:"" ~main
      | _ ->
          let main = {|<h1>Not found</h1><p class="muted">No such page.</p>|} in
          page_response docs ~status:`Not_found ~title:"Not found" ~query:""
            ~main)
  | _ ->
      let main =
        {|<h1>Browse</h1><p class="muted">Provide a <code>key</code> (tags or type) and a <code>value</code>.</p>|}
      in
      page_response docs ~status:`Bad_request ~title:"Browse" ~query:"" ~main

let handle_search (docs : Docs.t) uri =
  let query =
    Uri.get_query_param uri "q" |> Option.value ~default:"" |> String.strip
  in
  let%bind content = docs.search ~query in
  match content with
  | Docs.Listing { title; entries } ->
      page_response docs ~status:`OK ~title ~query
        ~main:(render_listing ~title entries)
  | _ ->
      let main = {|<h1>Search</h1><p class="muted">Empty.</p>|} in
      page_response docs ~status:`OK ~title:"Search" ~query ~main

let handler docs ~body:_ _sock req =
  let uri = Request.uri req in
  let path = Uri.path uri in
  match (Request.meth req, path) with
  | `GET, "/health" -> json_response ~status:`OK {|{"status":"ok"}|}
  | `GET, "/version" ->
      json_response ~status:`OK (Printf.sprintf {|{"version":"%s"}|} version)
  | `GET, "/-/browse" -> handle_browse docs uri
  | `GET, "/-/search" -> handle_search docs uri
  | `GET, _ -> handle_content docs path
  | _ -> json_response ~status:`Not_found {|{"error":"not found"}|}

let () =
  let port =
    Sys.getenv "PORT"
    |> Option.map ~f:Int.of_string
    |> Option.value ~default:8080
  in
  (* The one folder to serve is passed as the sole positional argument. Fall
     back to DOCS_PATH so the systemd unit can configure it without an argv
     wrapper. DOCS_PATHS is accepted only as a legacy single-value spelling. *)
  let legacy_docs_path s =
    match String.split s ~on:':' |> List.filter ~f:(Fn.non String.is_empty) with
    | [ path ] -> Ok path
    | [] ->
        Error
          "mdq: no folder given. Pass one folder as an argument or via \
           DOCS_PATH."
    | paths ->
        Error
          (sprintf
             "mdq: expected exactly one folder, but DOCS_PATHS contains %d."
             (List.length paths))
  in
  let configured_path =
    match List.tl (Array.to_list (Sys.get_argv ())) with
    | Some [ path ] when not (String.is_empty path) -> Ok path
    | Some (_ :: _ as args) ->
        Error
          (sprintf "mdq: expected exactly one folder argument, got %d."
             (List.length args))
    | _ -> (
        match Sys.getenv "DOCS_PATH" with
        | Some path when not (String.is_empty path) -> Ok path
        | _ -> (
            match Sys.getenv "DOCS_PATHS" with
            | Some s -> legacy_docs_path s
            | None ->
                Error
                  "mdq: no folder given. Pass one folder as an argument or via \
                   DOCS_PATH."))
  in
  let path =
    match configured_path with
    | Ok path -> path
    | Error message -> exit_with_error message
  in
  let docs = Docs_fs.create ~path in
  let { Docs.name; fs_path } = docs.root () in
  printf "serving %s at / (%s)\n%!" name fs_path;
  (* Log per-connection errors instead of raising. A browser aborting a
     request mid-response closes the socket and surfaces as a writer
     exception; with [`Raise] that single broken connection would take down
     the whole server. *)
  let on_handler_error =
    `Call
      (fun _addr exn ->
        eprintf "[mdq] connection error: %s\n%!" (Exn.to_string exn))
  in
  let _server =
    Server.create ~on_handler_error
      (Tcp.Where_to_listen.of_port port)
      (handler docs)
  in
  printf "mdq listening on port %d\n%!" port;
  never_returns (Scheduler.go ())
