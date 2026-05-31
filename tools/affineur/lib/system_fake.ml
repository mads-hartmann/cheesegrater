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

let create () : System.t =
  let info () =
    return
      (Ok
         { System.uptime = "up 14 days, 7 hours, 23 minutes"
         ; cpu_percent = walk cpu
         ; cpu_per_core = List.map per_core ~f:walk
         ; cpu_model = "Intel(R) Xeon(R) CPU X5690 @ 3.47GHz"
         ; cpu_cores = 12
         ; memory =
             { System.total = "48Gi"; used = "9.4Gi"; free = "38Gi"; use_percent = 20 }
         ; disks =
             [ { System.mount = "/"
               ; size = "457.8G"
               ; used = "22.62G"
               ; avail = "435.18G"
               ; use_percent = 5
               }
             ]
         })
  in
  { System.info }
;;
