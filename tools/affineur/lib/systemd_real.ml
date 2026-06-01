open! Core
open! Async

(* Properties we ask [systemctl show] to report. Keep in sync with the fields
   parsed in [parse_show] below. *)
let properties =
  [ "Id"
  ; "Description"
  ; "LoadState"
  ; "ActiveState"
  ; "SubState"
  ; "UnitFileState"
  ; "MainPID"
  ; "ActiveEnterTimestamp"
  ; "FragmentPath"
  ; "DropInPaths"
  ; "ExecMainStatus"
  ; "Restart"
  ]
;;

(* [systemctl show] prints one [Key=Value] pair per line. Parse them into a
   string map so we can look up the properties we care about. *)
let parse_show output =
  String.split_lines output
  |> List.filter_map ~f:(fun line ->
    match String.lsplit2 line ~on:'=' with
    | Some (key, value) -> Some (key, value)
    | None -> None)
  |> String.Map.of_alist_reduce ~f:(fun _ v -> v)
;;

let service_of_map ~fallback_name map =
  let get key ~default =
    Map.find map key
    |> Option.bind ~f:(function
      | "" -> None
      | value -> Some value)
    |> Option.value ~default
  in
  let name = get "Id" ~default:fallback_name in
  { Systemd.name
  ; description = get "Description" ~default:name
  ; load_state = get "LoadState" ~default:"unknown"
  ; active_state = get "ActiveState" ~default:"unknown"
  ; sub_state = get "SubState" ~default:"unknown"
  ; unit_file_state = get "UnitFileState" ~default:"unknown"
  ; main_pid = get "MainPID" ~default:"0"
  ; active_since = get "ActiveEnterTimestamp" ~default:""
  ; fragment_path = get "FragmentPath" ~default:""
  ; drop_in_paths = get "DropInPaths" ~default:""
  ; exec_main_status = get "ExecMainStatus" ~default:""
  ; restart = get "Restart" ~default:""
  }
;;

let show_unit ~systemctl unit =
  let%map result =
    Process.run
      ~prog:systemctl
      ~args:
        ([ "show"; unit; "--no-pager" ]
         @ List.map properties ~f:(fun p -> "--property=" ^ p))
      ()
  in
  match result with
  | Error err -> Error (Error.to_string_hum err)
  | Ok output -> Ok (service_of_map ~fallback_name:unit (parse_show output))
;;

let stream_logs ~journalctl unit =
  let reader, writer = Pipe.create () in
  let%map result =
    Process.create
      ~prog:journalctl
      ~args:[ "-u"; unit; "-n"; "100"; "-f"; "--no-pager"; "-o"; "short-iso" ]
      ()
  in
  match result with
  | Error err ->
    Pipe.close writer;
    Error (Error.to_string_hum err)
  | Ok process ->
    let stdout = Process.stdout process in
    let stderr = Process.stderr process in
    don't_wait_for
      (let rec pump () =
         if Pipe.is_closed writer
         then return ()
         else (
           match%bind Reader.read_line stdout with
           | `Eof -> return ()
           | `Ok line ->
             let%bind () = Pipe.write_if_open writer line in
             pump ())
       in
       let%bind () = pump () in
       Pipe.close writer;
       return ());
    don't_wait_for (let%map _ = Reader.contents stderr in ());
    don't_wait_for
      (let%map _ = Pipe.closed writer in
       Process.send_signal process Signal.term);
    don't_wait_for
      (let%map _ = Process.wait process in
       Pipe.close writer);
    Ok reader
;;

let create
  ?(systemctl = "systemctl")
  ?(journalctl = "journalctl")
  ?(units = Systemd.deployed_units)
  ()
  : Systemd.t
  =
  let allowed_units = String.Set.of_list units in
  let ensure_allowed unit =
    if Set.mem allowed_units unit
    then Ok ()
    else Error (sprintf "unknown or unsupported unit: %s" unit)
  in
  let service ~unit =
    match ensure_allowed unit with
    | Error _ as err -> return err
    | Ok () -> show_unit ~systemctl unit
  in
  let services () =
    let%map results = Deferred.List.map ~how:`Parallel units ~f:(show_unit ~systemctl) in
    match Result.all results with
    | Ok services -> Ok services
    | Error msg -> Error msg
  in
  let logs ~unit =
    match ensure_allowed unit with
    | Error _ as err -> return err
    | Ok () -> stream_logs ~journalctl unit
  in
  { Systemd.services; service; logs }
;;
