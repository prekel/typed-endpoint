open! Base
open Typed_endpoint
module B = Typed_endpoint_testing
module E = Make (B)
open E

let member = Yojson.Safe.Util.member
let print json = Stdlib.print_endline (Yojson.Safe.to_string json)
let bytes = "\000\255\r\n"

let download ?description path =
  get / path
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.binary ?description ()))
  ==> fun ok () () -> respond ok bytes
;;

let compiled =
  compile_exn
    [ Group.make_with_context
        ~context:(Context.return ())
        [ download "default"; download ~description:"File contents" "described" ]
    ]
;;

let response document path =
  document
  |> member "paths"
  |> member path
  |> member "get"
  |> member "responses"
  |> member "200"
;;

let%expect_test "binary responses document raw bytes and an optional description" =
  let document = Compiled.openapi compiled in
  response document "/default" |> print;
  [%expect
    {| {"description":"","content":{"application/octet-stream":{"schema":{"type":"string","format":"binary"}}}} |}];
  response document "/described" |> print;
  [%expect
    {| {"description":"File contents","content":{"application/octet-stream":{"schema":{"type":"string","format":"binary"}}}} |}]
;;

let%test_unit "binary response schemas survive every OpenAPI export version" =
  List.iter [ Openapi.Spec_version.V3_0_3; V3_1_0; V3_2_1 ] ~f:(fun spec_version ->
    match Compiled.export_openapi ~spec_version compiled with
    | Error _ -> assert false
    | Ok document ->
      let declaration = response document "/described" in
      assert (
        Yojson.Safe.equal
          (declaration |> member "content" |> member "application/octet-stream")
          (`Assoc
              [ "schema", `Assoc [ "type", `String "string"; "format", `String "binary" ]
              ]));
      let wire = B.Client.call (Compiled.app compiled) `GET "/described" in
      Contract_test_support.response_exn
        ~document
        ~path:"/described"
        ~meth:"get"
        ~status:(B.Response.status wire)
        ~headers:(B.Response.headers wire)
        ~body:(B.Response.body wire))
;;

module Payload = struct
  type t = string [@@deriving yojson, jsonschema]
end

let%expect_test "binary responses survive merging text and JSON implicit responses" =
  let context =
    Guard.v
      ~status:`Bad_request
      ~response:(Response.text ())
      ~check:(fun request ->
        if Option.is_some (B.header request "x-reject") then
          Error "rejected"
        else
          Ok ())
      ()
  in
  let route =
    post / "merged"
    |> documented
    |> accepts (Request.json (module Payload))
    |> returns (case `Bad_request (Response.binary ~description:"Binary error" ()))
    ==> fun bad_request () body ->
    match Request_body.read body with
    | Ok _ -> respond bad_request bytes
    | Error error -> Request_body.reject error
  in
  let compiled = compile_exn [ Group.make_with_context ~context [ route ] ] in
  let document = Compiled.openapi compiled in
  let declaration =
    document
    |> member "paths"
    |> member "/merged"
    |> member "post"
    |> member "responses"
    |> member "400"
  in
  let media_types =
    declaration
    |> member "content"
    |> Yojson.Safe.Util.to_assoc
    |> List.map ~f:(fun (name, _) -> `String name)
  in
  print (`List media_types);
  [%expect {| ["text/plain","application/octet-stream","application/json"] |}];
  List.iter
    [ [ "content-type", "application/json" ], {|"value"|}, "application/octet-stream"
    ; [ "x-reject", "true" ], "", "text/plain; charset=utf-8"
    ; [ "content-type", "application/json" ], "{", "application/json"
    ]
    ~f:(fun (headers, body, content_type) ->
      let wire = B.Client.call (Compiled.app compiled) ~headers ~body `POST "/merged" in
      assert (B.Response.status wire = 400);
      assert (
        Option.equal
          String.equal
          (B.Response.header wire "content-type")
          (Some content_type));
      Contract_test_support.response_exn
        ~document
        ~path:"/merged"
        ~meth:"post"
        ~status:(B.Response.status wire)
        ~headers:(B.Response.headers wire)
        ~body:(B.Response.body wire))
;;

let%test_unit "binary responses are rejected for statuses that forbid a body" =
  List.iter [ `No_content; `Reset_content; `Not_modified ] ~f:(fun status ->
    let route =
      get / "invalid"
      |> documented
      |> accepts Request.empty
      |> returns (case status (Response.binary ()))
      ==> fun invalid () () -> respond invalid bytes
    in
    match compile [ Group.make_with_context ~context:(Context.return ()) [ route ] ] with
    | Ok _ -> assert false
    | Error errors ->
      assert (
        List.exists errors ~f:(function
          | Compile_error.Invalid_no_content_response _ -> true
          | _ -> false)))
;;
