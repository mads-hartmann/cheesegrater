open! Core
open! Async

(* CPU readings wander between calls so the live-refreshing dashboard visibly
   updates during local development. A random walk (rather than a fresh random
   value each time) keeps successive readings close, mimicking real CPU load
   instead of jumping erratically. Each per-core value walks independently. *)
let walk ref_cell =
  let delta = Random.int 11 - 5 in
  ref_cell := Int.max 1 (Int.min 99 (!ref_cell + delta));
  !ref_cell
;;

let cpu = ref 23
let per_core = List.map [ 12; 47; 8; 63; 31; 5; 88; 19; 26; 44; 17; 39 ] ~f:ref

let uptime () = return "up 14 days, 7 hours, 23 minutes"
let cpu_usage () = return (walk cpu, List.map per_core ~f:walk)

let memory () =
  return (Ok { System.total = "48Gi"; used = "9.4Gi"; free = "38Gi"; use_percent = 20 })
;;

let disks () =
  return
    (Ok
       [ { System.mount = "/"
         ; size = "457.8G"
         ; used = "22.62G"
         ; avail = "435.18G"
         ; use_percent = 5
         }
       ])
;;

let create () : System.t =
  let info () =
    let%bind uptime = uptime () in
    let%bind cpu_percent, cpu_per_core = cpu_usage () in
    let%bind memory_result = memory () in
    let%map disks_result = disks () in
    match memory_result, disks_result with
    | Error msg, _ -> Error msg
    | _, Error msg -> Error msg
    | Ok memory, Ok disks ->
      Ok
        { System.uptime
        ; cpu_percent
        ; cpu_per_core
        ; cpu_model = "Intel(R) Xeon(R) CPU X5690 @ 3.47GHz"
        ; cpu_cores = 12
        ; memory
        ; disks
        }
  in
  { System.info; uptime; cpu_usage; memory; disks }
;;
