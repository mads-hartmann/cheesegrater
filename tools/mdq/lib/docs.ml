open! Core
open! Async

(* The folder of markdown passed on the command line.

   [name] is the display name (the folder's basename).
   [fs_path] is the absolute path to the folder on disk. *)
type root = { name : string; fs_path : string }
type entry_kind = Dir | Page

(* An item shown in a directory listing. [path] is the URL the SPA navigates
   to, not the on-disk path. [type_] and [tags] are the page's frontmatter
   metadata, shown alongside the title and used for browsing; both are empty
   for directories and for pages without that frontmatter. *)
type entry = {
  name : string;
  path : string;
  kind : entry_kind;
  type_ : string list;
  tags : string list;
  excerpt : string option;
}

type stats = { note_count : int; tag_count : int }

(* The result of resolving a URL path against the configured root. *)
type content =
  | Page of { title : string; frontmatter : Frontmatter.t; html : string }
  | Listing of { title : string; entries : entry list }
  | Not_found

type t = {
  root : unit -> root;
  resolve : string -> content Deferred.t;
  (* List every page whose frontmatter field [key] contains [value] (e.g.
       [key:"tags" value:"intro"]), within the root. Returns a listing whose
       entries carry the matching pages' own type/tags metadata. *)
  query : key:string -> value:string -> content Deferred.t;
  search : query:string -> content Deferred.t;
  stats : unit -> stats Deferred.t;
}
