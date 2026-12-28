open! Base
open Typed_endpoint
module Endpoint = Make (Typed_endpoint_dream)
module Io = Endpoint.Io
open Io.Let_syntax
open Endpoint

module Conformance = Typed_endpoint_testing.Backend_conformance.Make (struct
    module Backend = Typed_endpoint_dream

    let dream_method : Method.t -> Dream.method_ = function
      | `GET -> `GET
      | `POST -> `POST
      | `PUT -> `PUT
      | `DELETE -> `DELETE
      | `PATCH -> `PATCH
      | `HEAD -> `HEAD
      | `CONNECT -> `CONNECT
      | `OPTIONS -> `OPTIONS
      | `TRACE -> `TRACE
      | `Other method_ -> `Method method_
    ;;

    let call app ?(headers = []) ?(body = "") meth target =
      let request = Dream.request ~method_:(dream_method meth) ~target ~headers body in
      Dream.test (Typed_endpoint_dream.router app) request |> Lwt.return
    ;;

    let status response = Dream.status_to_int (Dream.status response)
    let header response name = Dream.header response name
    let body = Dream.body
  end)

module String_param = struct
  type t = string

  let of_string value = Ok value

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi ~description:"String parameter" (Json_schema.string ())
  ;;
end

module Error_payload = struct
  type t = { message : string }

  let t_jsonschema : t Json_schema.t =
    Json_schema.with_openapi
      ~description:"Error"
      (Json_schema.Unsafe.of_yojson
         (`Assoc
             [ "type", `String "object"
             ; "properties", `Assoc [ "message", `Assoc [ "type", `String "string" ] ]
             ]))
  ;;

  let to_yojson error = `Assoc [ "message", `String error.message ]
end

let decode_errors =
  Decode_error_response.json
    ~payload:(module Error_payload)
    ~map:(fun _error -> Error_payload.{ message = "decode error" })
;;

let route =
  post / "items" /: arg "id" (module String_param)
  |> documented
  |> accepts (Request.text ~description:"Body" ())
  |> returns (case `OK (Response.text ~description:"OK" ()))
  ==> fun id ok request body ->
  let%bind result = Request_body.read body in
  match result with
  | Error error -> Request_body.reject error
  | Ok body ->
    let query = Dream.query request "q" |> Option.value ~default:"none" in
    respond ok (String.concat ~sep:":" [ id; query; body ])
;;

let custom =
  Unsafe.route ~meth:(`Other "PROPFIND") ~path:"/custom" ~handler:(fun _request ->
    Dream.respond "custom")
;;

let captured =
  Unsafe.route ~meth:`GET ~path:"/priority/:value" ~handler:(fun request ->
    Dream.respond ("capture:" ^ Dream.param request "value"))
;;

let fixed =
  Unsafe.route ~meth:`GET ~path:"/priority/fixed" ~handler:(fun _request ->
    Dream.respond "static")
;;

let handler =
  compile_exn
    ~decode_error:decode_errors
    [ Group.make_with_context
        ~prefix:[ "v1" ]
        ~context:Context.request
        ~description:"Dream test"
        [ route ]
    ; Group.make
        ~prefix:[ "v1" ]
        ~description:"Runtime routes"
        [ custom; captured; fixed ]
    ]
  |> Compiled.app
  |> Typed_endpoint_dream.router
;;

let () =
  let route =
    get / "%3Aid" / "%2A%2A" / "a%2Fb" /: arg "id" (Parameter.string ())
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun id ok request () ->
    assert (String.equal id (Dream.param request "id"));
    respond ok id
  in
  let handler =
    compile_exn [ Group.make_with_context ~context:Context.request [ route ] ]
    |> Compiled.app
    |> Typed_endpoint_dream.router
  in
  let call target =
    Dream.test ~prefix:"/api" handler (Dream.request ~method_:`GET ~target "")
  in
  let response = call "/api/%3Aid/%2A%2A/a%2Fb/value%252F" in
  assert (Dream.status_to_int (Dream.status response) = 200);
  assert (String.equal (Lwt_main.run (Dream.body response)) "value%2F");
  List.iter
    [ "/api/other/%2A%2A/a%2Fb/1"
    ; "/api/%3Aid/other/a%2Fb/1"
    ; "/api/%3Aid/%2A%2A/a%252Fb/1"
    ; "/api/%3Aid/%2A%2A/a/b/1"
    ]
    ~f:(fun target -> assert (Dream.status_to_int (Dream.status (call target)) = 404))
;;

let () =
  let route =
    Unsafe.route ~meth:`GET ~path:"/:@literal1/%3Aid/:@literal1@" ~handler:(fun request ->
      Dream.respond (Dream.param request "@literal1" ^ Dream.param request "@literal1@"))
  in
  let handler =
    compile_exn [ Group.make [ route ] ] |> Compiled.app |> Typed_endpoint_dream.router
  in
  let response = Dream.test handler (Dream.request ~target:"/a/%3Aid/b" "") in
  assert (String.equal (Lwt_main.run (Dream.body response)) "ab")
;;

let () =
  let nested = Dream.router [ Dream.any "/sub/**" handler ] in
  let request = Dream.request ~target:"/api/sub/v1/priority/fixed" "" in
  let response = Dream.test ~prefix:"/api" nested request in
  assert (String.equal (Lwt_main.run (Dream.body response)) "static")
;;

let () =
  let call handler =
    Dream.test handler (Dream.request ~method_:`HEAD ~target:"/priority/fixed" "")
  in
  let router routes =
    compile_exn [ Group.make routes ] |> Compiled.app |> Typed_endpoint_dream.router
  in
  let response = call (router [ fixed ]) in
  assert (Dream.status_to_int (Dream.status response) = 405);
  assert (Option.equal String.equal (Dream.header response "allow") (Some "GET"));
  let explicit =
    Unsafe.route ~meth:`HEAD ~path:"/priority/fixed" ~handler:(fun _ ->
      Dream.empty `No_Content)
  in
  let response = call (router [ fixed; explicit ]) in
  assert (Dream.status_to_int (Dream.status response) = 204)
;;

let () =
  let request =
    Dream.request
      ~method_:`POST
      ~target:"/v1/items/42?q=hello"
      ~headers:[ "content-type", "text/plain" ]
      "body"
  in
  let response = Dream.test handler request in
  assert (Dream.status_to_int (Dream.status response) = 200);
  assert (
    Option.equal
      String.equal
      (Dream.header response "content-type")
      (Some "text/plain; charset=utf-8"));
  assert (String.equal (Lwt_main.run (Dream.body response)) "42:hello:body");
  let request = Dream.request ~method_:`GET ~target:"/v1/items/42" "" in
  let response = Dream.test handler request in
  assert (Dream.status_to_int (Dream.status response) = 405);
  assert (Option.equal String.equal (Dream.header response "allow") (Some "POST"));
  let request = Dream.request ~method_:`GET ~target:"/v1/priority/fixed" "" in
  let response = Dream.test handler request in
  assert (String.equal (Lwt_main.run (Dream.body response)) "static");
  let request = Dream.request ~method_:(`Method "PROPFIND") ~target:"/v1/custom" "" in
  let response = Dream.test handler request in
  assert (Dream.status_to_int (Dream.status response) = 200);
  assert (String.equal (Lwt_main.run (Dream.body response)) "custom");
  Lwt_main.run (Conformance.run ())
;;
