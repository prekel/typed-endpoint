open! Base

type req = Dream.request
type resp = Dream.response
type 'a io = 'a Lwt.t

module Io = struct
  type 'a t = 'a io

  include Base.Monad.Make (struct
      type nonrec 'a t = 'a io

      let return = Lwt.return
      let bind value ~f = Lwt.bind value f
      let map = `Custom (fun value ~f -> Lwt.map f value)
    end)
end

type segment =
  | Literal of string
  | Capture of string
  | Wildcard

type route =
  { meth : Typed_endpoint.Method.t
  ; path : segment list
  ; handler : Dream.handler
  }

type app_builder = route list

let empty = []
let combine = List.append

let parse_segment segment =
  if String.is_prefix segment ~prefix:":" then
    Capture segment
  else if String.equal segment "**" then
    Wildcard
  else
    Literal (Dream.from_percent_encoded segment)
;;

let native_segment = function
  | Capture segment -> segment
  | Wildcard -> "**"
  | Literal value ->
    (* Dispatch has already checked the exact literal. Dream has no syntax
       for these literals, so reserve a name outside the typed capture grammar
       when binding the real parameters for Dream.param. *)
    if
      String.mem value '/'
      || String.is_prefix value ~prefix:":"
      || String.is_prefix value ~prefix:"*"
    then
      ":@literal"
    else
      value
;;

let route meth path handler =
  let rec parse = function
    | [] -> []
    | [ "" ] -> [ Literal "" ]
    | "" :: rest -> parse rest
    | segment :: rest -> parse_segment segment :: parse rest
  in
  let path = parse (String.split path ~on:'/') in
  let pattern = "/" ^ String.concat ~sep:"/" (List.map path ~f:native_segment) in
  [ { meth; path; handler = Dream.router [ Dream.any pattern handler ] } ]
;;

let param = Dream.param
let query = Dream.queries

let header request name =
  if String.Caseless.equal name "accept" then (
    match
      Dream.headers request name
    with
    | [] -> None
    | values -> Some (String.concat ~sep:"," values))
  else
    Dream.header request name
;;

let method_to_string : Typed_endpoint.Method.t -> string = function
  | `GET -> "GET"
  | `POST -> "POST"
  | `HEAD -> "HEAD"
  | `DELETE -> "DELETE"
  | `PATCH -> "PATCH"
  | `PUT -> "PUT"
  | `OPTIONS -> "OPTIONS"
  | `TRACE -> "TRACE"
  | `CONNECT -> "CONNECT"
  | `Other method_ -> method_
;;

let body_to_string ~max_bytes request =
  let stream = Dream.body_stream request in
  let buffer = Buffer.create (Int.min max_bytes 4096) in
  let rec read size =
    let open Io.Let_syntax in
    let%bind chunk = Dream.read stream in
    match chunk with
    | None -> return (Ok (Buffer.contents buffer))
    | Some chunk ->
      let size = size + String.length chunk in
      if size > max_bytes then
        return (Error `Too_large)
      else (
        Buffer.add_string buffer chunk;
        read size)
  in
  read 0
;;

let respond ?status ~headers ~body () =
  let code = Option.map status ~f:Typed_endpoint.Status.code in
  Dream.respond ~headers ?code body
;;

let respond_empty ?status () = respond ?status ~headers:[] ~body:"" ()

let respond_string ?status body =
  respond ?status ~headers:[ "content-type", "text/plain; charset=utf-8" ] ~body ()
;;

let respond_html ?status body =
  respond ?status ~headers:[ "content-type", "text/html; charset=utf-8" ] ~body ()
;;

let respond_json ?status ?(pretty = false) json =
  respond
    ?status
    ~headers:[ "content-type", "application/json" ]
    ~body:
      (if pretty then
         Yojson.Safe.pretty_to_string json
       else
         Yojson.Safe.to_string json)
    ()
;;

let rec matches_path pattern path =
  match pattern, path with
  | [], [] | [ Wildcard ], _ :: _ -> true
  | Literal literal :: pattern, value :: path ->
    String.equal literal value && matches_path pattern path
  | Capture _ :: pattern, value :: path ->
    (not (String.is_empty value)) && matches_path pattern path
  | _ -> false
;;

let router routes request =
  (* Dream 1.0.0~alpha8 keeps the remaining path here when mounted below a prefix. *)
  let path = (Dream.path [@alert "-deprecated"]) request in
  let meth = Dream.method_to_string (Dream.method_ request) in
  let rec dispatch allowed = function
    | [] when List.is_empty allowed -> Dream.empty `Not_Found
    | [] ->
      let allow =
        List.dedup_and_sort allowed ~compare:String.compare |> String.concat ~sep:", "
      in
      Dream.respond
        ~code:405
        ~headers:[ "allow", allow; "content-type", "text/plain; charset=utf-8" ]
        "Method not allowed"
    | route :: rest ->
      if matches_path route.path path then (
        let candidate = method_to_string route.meth in
        if String.equal candidate meth then
          route.handler request
        else
          dispatch (candidate :: allowed) rest)
      else
        dispatch allowed rest
  in
  dispatch [] routes
;;
