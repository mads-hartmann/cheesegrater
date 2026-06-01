open! Core
open! Async

let create () : Systemd.t =
  let services () =
    return
      (Ok
         [ { Systemd.name = "affineur.service"
           ; description = "affineur HTTP server"
           ; load_state = "loaded"
           ; active_state = "active"
           ; sub_state = "running"
           ; unit_file_state = "enabled"
           ; main_pid = "1234"
           ; active_since = "Thu 2025-05-29 12:00:01 UTC"
           ; fragment_path = "/etc/systemd/system/affineur.service"
           ; drop_in_paths = ""
           ; exec_main_status = "0"
           ; restart = "always"
           }
         ; { name = "mdq.service"
           ; description = "mdq markdown browser"
           ; load_state = "loaded"
           ; active_state = "active"
           ; sub_state = "running"
           ; unit_file_state = "enabled"
           ; main_pid = "5678"
           ; active_since = "Thu 2025-05-29 12:00:02 UTC"
           ; fragment_path = "/etc/systemd/system/mdq.service"
           ; drop_in_paths = ""
           ; exec_main_status = "0"
           ; restart = "always"
           }
         ; { name = "nixos-auto-upgrade.service"
           ; description = "NixOS auto-upgrade from local checkout of main"
           ; load_state = "loaded"
           ; active_state = "failed"
           ; sub_state = "failed"
           ; unit_file_state = "linked"
           ; main_pid = "0"
           ; active_since = ""
           ; fragment_path = "/etc/systemd/system/nixos-auto-upgrade.service"
           ; drop_in_paths = ""
           ; exec_main_status = "1"
           ; restart = "no"
           }
         ])
  in
  let service ~unit =
    let%map services = services () in
    Result.bind services ~f:(fun services ->
      services
      |> List.find ~f:(fun service -> String.( = ) service.name unit)
      |> Option.value_map
           ~default:(Error (sprintf "unknown or unsupported unit: %s" unit))
           ~f:Result.return)
  in
  let logs ~unit =
    let reader, writer = Pipe.create () in
    don't_wait_for
      (let lines =
         [ sprintf "2026-05-31T14:00:00+00:00 cheesegrater %s[1234]: service started" unit
         ; sprintf "2026-05-31T14:00:01+00:00 cheesegrater %s[1234]: health check passed" unit
         ; sprintf "2026-05-31T14:00:02+00:00 cheesegrater %s[1234]: waiting for requests" unit
         ]
       in
       let rec loop i =
         if Pipe.is_closed writer
         then return ()
         else (
           let line = List.nth_exn lines (i % List.length lines) in
           let%bind () = Pipe.write_if_open writer line in
           let%bind () = Clock.after (Time_float.Span.of_sec 1.) in
           loop (i + 1))
       in
       let%map () = loop 0 in
       Pipe.close writer);
    return (Ok reader)
  in
  { Systemd.services; service; logs }
;;
