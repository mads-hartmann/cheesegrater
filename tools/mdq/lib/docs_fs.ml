open! Core
open! Async

let index_file = "index.md"

(* Turn the configured folder path into the one [Docs.root] mdq serves. *)
let root_of_path path : Docs.root =
  let fs_path = Filename_unix.realpath path in
  let name = Filename.basename fs_path in
  { Docs.name; fs_path }

(* Split a URL path into clean segments, dropping empties and rejecting any
   traversal attempt. Returns [None] if a [.] or [..] segment is present. *)
let segments_of_path path =
  let raw =
    String.split path ~on:'/'
    |> List.filter ~f:(fun s -> not (String.is_empty s))
  in
  if List.exists raw ~f:(fun s -> String.( = ) s "." || String.( = ) s "..")
  then None
  else Some raw

(* Join URL segments into a normalized absolute URL path. *)
let join_url segments =
  match segments with [] -> "/" | _ -> "/" ^ String.concat ~sep:"/" segments

let strip_md name =
  String.chop_suffix name ~suffix:".md" |> Option.value ~default:name

type page_summary = {
  title : string;
  body : string;
  type_ : string list;
  tags : string list;
}

let title_of_frontmatter ~fallback frontmatter body =
  match Frontmatter.find frontmatter ~key:"title" with
  | Some title when not (String.is_empty (String.strip title)) -> title
  | _ -> Markdown.title ~fallback body

(* Read the display title, searchable body, and first-class metadata for a
   page. Directory listings, browse pages, and the search index all use this so
   every document list presents the same title and metadata. *)
let read_page_summary ~fallback fs_file =
  let%map md = Reader.file_contents fs_file in
  let frontmatter, body = Frontmatter.split md in
  let title = title_of_frontmatter ~fallback frontmatter body in
  let type_ = Frontmatter.items frontmatter ~key:"type" in
  let tags = Frontmatter.items frontmatter ~key:"tags" in
  { title; body; type_; tags }

let render_page ~fallback fs_file =
  let%map md = Reader.file_contents fs_file in
  let frontmatter, body = Frontmatter.split md in
  let title = title_of_frontmatter ~fallback frontmatter body in
  Docs.Page { title; frontmatter; html = Markdown.to_html body }

(* List a directory: subdirectories first, then markdown files (excluding the
   index, which is served as the directory itself), both sorted by name. *)
let render_listing ~rel_segments ~title fs_dir =
  let%bind names = Sys.ls_dir fs_dir in
  let names = List.sort names ~compare:String.compare in
  let%map entries =
    Deferred.List.filter_map names ~how:`Sequential ~f:(fun name ->
        let child = Filename.concat fs_dir name in
        match%bind Sys.is_directory child with
        | `Yes ->
            return
              (Some
                 {
                   Docs.name;
                   path = join_url (rel_segments @ [ name ]);
                   kind = Docs.Dir;
                   type_ = [];
                   tags = [];
                   excerpt = None;
                 })
        | `No | `Unknown ->
            if
              String.( = ) name index_file
              || not (String.is_suffix name ~suffix:".md")
            then return None
            else
              let stem = strip_md name in
              let%map summary = read_page_summary ~fallback:stem child in
              Some
                {
                  Docs.name = summary.title;
                  path = join_url (rel_segments @ [ stem ]);
                  kind = Docs.Page;
                  type_ = summary.type_;
                  tags = summary.tags;
                  excerpt = None;
                })
  in
  Docs.Listing { title; entries }

(* Resolve URL segments within a root to page or listing content.

   Mirrors a static server's index heuristic:
   - a directory with [index.md] renders that file;
   - a directory without one renders a listing;
   - a bare path [foo] renders the file [foo.md].
*)
let resolve_in_root ~(root : Docs.root) ~rel_segments =
  let fs_target =
    List.fold rel_segments ~init:root.Docs.fs_path ~f:Filename.concat
  in
  match%bind Sys.is_directory fs_target with
  | `Yes -> (
      let index = Filename.concat fs_target index_file in
      match%bind Sys.file_exists index with
      | `Yes ->
          let fallback =
            if List.is_empty rel_segments then root.Docs.name
            else List.last_exn rel_segments
          in
          render_page ~fallback index
      | `No | `Unknown ->
          let title =
            if List.is_empty rel_segments then root.Docs.name
            else List.last_exn rel_segments
          in
          render_listing ~rel_segments ~title fs_target)
  | `No | `Unknown -> (
      (* Accept both the clean URL [foo] and an explicit [foo.md]. The latter is
       what relative links inside a rendered document point at, so honoring it
       keeps in-page navigation working. *)
      let md_file =
        if String.is_suffix fs_target ~suffix:".md" then fs_target
        else fs_target ^ ".md"
      in
      match%bind Sys.file_exists md_file with
      | `Yes ->
          let fallback =
            List.last rel_segments |> Option.value ~default:root.Docs.name
          in
          render_page ~fallback md_file
      | `No | `Unknown -> return Docs.Not_found)

(* Walk a root's tree and yield an [entry] for every markdown page (index
   files included), carrying its frontmatter type/tags. Directories are
   traversed but not themselves emitted — the query view lists pages, not
   folders. Used to build the tag/type browse pages. *)
let walk_pages (root : Docs.root) =
  let rec go ~fs_dir ~rel_segments =
    match%bind Sys.is_directory fs_dir with
    | `No | `Unknown -> return []
    | `Yes ->
        let%bind names = Sys.ls_dir fs_dir in
        let names = List.sort names ~compare:String.compare in
        let%map nested =
          Deferred.List.map names ~how:`Sequential ~f:(fun name ->
              let child = Filename.concat fs_dir name in
              match%bind Sys.is_directory child with
              | `Yes -> go ~fs_dir:child ~rel_segments:(rel_segments @ [ name ])
              | `No | `Unknown ->
                  if not (String.is_suffix name ~suffix:".md") then return []
                  else
                    let page_segments =
                      if String.( = ) name index_file then rel_segments
                      else rel_segments @ [ strip_md name ]
                    in
                    let fallback =
                      match List.last page_segments with
                      | Some s -> s
                      | None -> root.Docs.name
                    in
                    let%map summary = read_page_summary ~fallback child in
                    (* [index.md] represents its directory, so its clean URL is the
                 directory path; other files drop the [.md] suffix. *)
                    [
                      {
                        Docs.name = summary.title;
                        path = join_url page_segments;
                        kind = Docs.Page;
                        type_ = summary.type_;
                        tags = summary.tags;
                        excerpt = None;
                      };
                    ])
        in
        List.concat nested
  in
  go ~fs_dir:root.Docs.fs_path ~rel_segments:[]

(* Collect every page in the root whose frontmatter field [key] contains
   [value] (case-insensitively), and present them as a listing. *)
let query_pages (root : Docs.root) ~key ~value =
  let wanted = String.lowercase (String.strip value) in
  let%map entries = walk_pages root in
  let entries =
    List.filter entries ~f:(fun (entry : Docs.entry) ->
        let field =
          match key with
          | "tags" -> entry.Docs.tags
          | "type" -> entry.Docs.type_
          | _ -> []
        in
        List.exists field ~f:(fun item ->
            String.equal (String.lowercase (String.strip item)) wanted))
  in
  let title = sprintf "%s: %s" key value in
  Docs.Listing { title; entries }

let stats_of_entries entries =
  let tags =
    entries
    |> List.concat_map ~f:(fun (entry : Docs.entry) -> entry.tags)
    |> List.filter_map ~f:(fun tag ->
        let tag = String.lowercase (String.strip tag) in
        if String.is_empty tag then None else Some tag)
    |> String.Set.of_list
  in
  { Docs.note_count = List.length entries; tag_count = Set.length tags }

let compute_stats root =
  let%map entries = walk_pages root in
  stats_of_entries entries

type search_mode = Title | Full_text

type indexed_page = {
  title : string;
  path : string;
  body : string;
  type_ : string list;
  tags : string list;
  lower_title : string;
  lower_path : string;
  lower_body : string;
}

let normalize s = String.lowercase (String.strip s)

let search_terms query =
  String.split (normalize query) ~on:' '
  |> List.filter ~f:(fun term -> not (String.is_empty term))

let parse_search_query query =
  let query = String.strip query in
  let lower = String.lowercase query in
  if String.is_prefix lower ~prefix:"title:" then
    let query =
      String.sub query ~pos:6 ~len:(String.length query - 6) |> String.strip
    in
    (Title, query)
  else (Full_text, query)

let contains haystack needle =
  (not (String.is_empty needle))
  && Option.is_some (String.substr_index haystack ~pattern:needle)

let collapse_whitespace s =
  String.split_on_chars s ~on:[ ' '; '\n'; '\r'; '\t' ]
  |> List.filter ~f:(fun part -> not (String.is_empty part))
  |> String.concat ~sep:" "

let excerpt ~terms body =
  let text = collapse_whitespace body in
  if String.is_empty text then None
  else
    let lower = String.lowercase text in
    let first_match =
      List.find_map terms ~f:(fun term ->
          Option.map (String.substr_index lower ~pattern:term) ~f:Fn.id)
    in
    let start =
      match first_match with Some idx -> Int.max 0 (idx - 72) | None -> 0
    in
    let finish = Int.min (String.length text) (start + 180) in
    let snippet = String.sub text ~pos:start ~len:(finish - start) in
    let prefix = if start > 0 then "... " else "" in
    let suffix = if finish < String.length text then " ..." else "" in
    Some (prefix ^ snippet ^ suffix)

let score_page mode query terms page =
  let whole_query = normalize query in
  let title_score =
    if contains page.lower_title whole_query then
      if String.equal page.lower_title whole_query then 80 else 32
    else 0
  in
  let term_score =
    List.sum
      (module Int)
      terms
      ~f:(fun term ->
        let title = if contains page.lower_title term then 12 else 0 in
        let path = if contains page.lower_path term then 4 else 0 in
        let body =
          match mode with
          | Title -> 0
          | Full_text -> if contains page.lower_body term then 1 else 0
        in
        title + path + body)
  in
  title_score + term_score

let page_matches mode terms page =
  match mode with
  | Title -> List.for_all terms ~f:(contains page.lower_title)
  | Full_text ->
      List.for_all terms ~f:(fun term ->
          contains page.lower_title term
          || contains page.lower_body term
          || contains page.lower_path term)

let build_search_index (root : Docs.root) =
  let rec go ~fs_dir ~rel_segments =
    match%bind Sys.is_directory fs_dir with
    | `No | `Unknown -> return []
    | `Yes ->
        let%bind names = Sys.ls_dir fs_dir in
        let names = List.sort names ~compare:String.compare in
        let%map nested =
          Deferred.List.map names ~how:`Sequential ~f:(fun name ->
              let child = Filename.concat fs_dir name in
              match%bind Sys.is_directory child with
              | `Yes -> go ~fs_dir:child ~rel_segments:(rel_segments @ [ name ])
              | `No | `Unknown ->
                  if not (String.is_suffix name ~suffix:".md") then return []
                  else
                    let page_segments =
                      if String.( = ) name index_file then rel_segments
                      else rel_segments @ [ strip_md name ]
                    in
                    let fallback =
                      match List.last page_segments with
                      | Some s -> s
                      | None -> root.Docs.name
                    in
                    let path = join_url page_segments in
                    let%map summary = read_page_summary ~fallback child in
                    [
                      {
                        title = summary.title;
                        path;
                        body = summary.body;
                        type_ = summary.type_;
                        tags = summary.tags;
                        lower_title = String.lowercase summary.title;
                        lower_path = String.lowercase path;
                        lower_body = String.lowercase summary.body;
                      };
                    ])
        in
        List.concat nested
  in
  go ~fs_dir:root.Docs.fs_path ~rel_segments:[]

let search_pages ~load_index ~query =
  let mode, query = parse_search_query query in
  let terms = search_terms query in
  match terms with
  | [] -> return (Docs.Listing { title = "Search"; entries = [] })
  | _ ->
      let%map pages = load_index () in
      let entries =
        pages
        |> List.filter ~f:(page_matches mode terms)
        |> List.map ~f:(fun page ->
            let score = score_page mode query terms page in
            let entry =
              {
                Docs.name = page.title;
                path = page.path;
                kind = Docs.Page;
                type_ = page.type_;
                tags = page.tags;
                excerpt = excerpt ~terms page.body;
              }
            in
            (score, entry))
        |> List.sort ~compare:(fun (left_score, left) (right_score, right) ->
            match Int.compare right_score left_score with
            | 0 -> String.compare left.Docs.name right.Docs.name
            | order -> order)
        |> List.map ~f:snd
      in
      Docs.Listing { title = sprintf "Search: %s" query; entries }

let create ~path : Docs.t =
  let root = root_of_path path in
  let search_index = ref None in
  let stats_cache = ref None in
  let load_index () =
    match !search_index with
    | Some index -> index
    | None ->
        let index = build_search_index root in
        search_index := Some index;
        index
  in
  let load_stats () =
    match !stats_cache with
    | Some stats -> stats
    | None ->
        let computed = compute_stats root in
        stats_cache := Some computed;
        computed
  in
  let resolve url_path =
    match segments_of_path url_path with
    | None -> return Docs.Not_found
    | Some segments -> resolve_in_root ~root ~rel_segments:segments
  in
  let query ~key ~value = query_pages root ~key ~value in
  let search ~query = search_pages ~load_index ~query in
  { Docs.root = (fun () -> root); resolve; query; search; stats = load_stats }
