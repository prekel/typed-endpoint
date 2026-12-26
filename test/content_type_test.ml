open! Base
open Typed_endpoint
module B = Typed_endpoint_testing
module E = Make (B)
open E

let member = Yojson.Safe.Util.member
let print json = Stdlib.print_endline (Yojson.Safe.to_string json)
let bytes = "\000\255\r\n"

let echo_binary ~content_type =
  post / "echo"
  |> documented
  |> accepts (Request.binary ~content_type ())
  |> returns (case `OK (Response.binary ~content_type ()))
  ==> fun ok () body ->
  match Request_body.read body with
  | Ok value -> respond ok value
  | Error error -> Request_body.reject error
;;

let%expect_test "custom binary content types agree on the wire and in OpenAPI" =
  let route = echo_binary ~content_type:"Application/Zip" in
  let compiled =
    compile_exn [ Group.make_with_context ~context:(Context.return ()) [ route ] ]
  in
  let send content_type =
    B.Client.call
      (Compiled.app compiled)
      ~headers:[ "content-type", content_type ]
      ~body:bytes
      `POST
      "/echo"
  in
  let wire = send "APPLICATION/ZIP; version=1" in
  assert (B.Response.status wire = 200);
  assert (String.equal (B.Response.body wire) bytes);
  assert (
    Option.equal
      String.equal
      (B.Response.header wire "content-type")
      (Some "application/zip"));
  assert (B.Response.status (send "application/octet-stream") = 415);
  let operation =
    Compiled.openapi compiled |> member "paths" |> member "/echo" |> member "post"
  in
  operation |> member "requestBody" |> member "content" |> print;
  [%expect {| {"application/zip":{"schema":{"type":"string","format":"binary"}}} |}];
  operation |> member "responses" |> member "200" |> member "content" |> print;
  [%expect {| {"application/zip":{"schema":{"type":"string","format":"binary"}}} |}]
;;

let%test_unit "binary declarations require concrete media types without parameters" =
  List.iter
    [ "zip"; "/zip"; "application/"; "application/*"; "a/b/c"; "a/b; p=1"; "a/b\r\nx: 1" ]
    ~f:(fun content_type ->
      let route = echo_binary ~content_type in
      match
        compile [ Group.make_with_context ~context:(Context.return ()) [ route ] ]
      with
      | Ok _ -> assert false
      | Error errors ->
        List.iter [ None; Some 200 ] ~f:(fun status ->
          assert (
            List.exists errors ~f:(function
              | Compile_error.Invalid_content_type { status = actual; _ } ->
                Option.equal Int.equal actual status
              | _ -> false))))
;;

module Payload = struct
  type t = { message : string } [@@deriving yojson, jsonschema]

  let t_jsonschema = Json_schema.with_openapi ~schema_name:"Payload" t_jsonschema
end

let guard response = Guard.v ~status:`Bad_request ~response ~check:(fun _ -> Ok ()) ()

let binary_error content_type =
  get / "merged"
  |> documented
  |> accepts Request.empty
  |> returns (case `Bad_request (Response.binary ~content_type ()))
  ==> fun bad_request () () -> respond bad_request bytes
;;

let%test_unit "binary responses cannot shadow another schema for the same media type" =
  List.iter
    [ "application/json", guard (Response.json (module Payload))
    ; "text/html", guard (Response.text ~content_type:"text/html" ())
    ]
    ~f:(fun (content_type, context) ->
      let group = Group.make_with_context ~context [ binary_error content_type ] in
      match compile [ group ] with
      | Error [ Compile_error.Invalid_content_type { status = Some 400; _ } ] -> ()
      | _ -> assert false)
;;

let%expect_test "merged binary responses have one schema per media type" =
  let route = binary_error "application/zip" in
  let context =
    Context.map2
      (guard (Response.binary ()))
      (guard (Response.binary ~content_type:"application/zip" ()))
      ~f:(fun () () -> ())
  in
  let compiled = compile_exn [ Group.make_with_context ~context [ route ] ] in
  Compiled.openapi compiled
  |> member "paths"
  |> member "/merged"
  |> member "get"
  |> member "responses"
  |> member "400"
  |> member "content"
  |> print;
  [%expect
    {| {"application/octet-stream":{"schema":{"type":"string","format":"binary"}},"application/zip":{"schema":{"type":"string","format":"binary"}}} |}]
;;

let%expect_test "custom text types keep the text schema and UTF-8 response charset" =
  let route =
    post / "render"
    |> documented
    |> accepts (Request.text ~content_type:"text/markdown" ())
    |> returns (case `OK (Response.text ~content_type:"text/html" ()))
    ==> fun ok () body ->
    match Request_body.read body with
    | Ok value -> respond ok ("<p>" ^ value ^ "</p>")
    | Error error -> Request_body.reject error
  in
  let compiled =
    compile_exn [ Group.make_with_context ~context:(Context.return ()) [ route ] ]
  in
  let send content_type =
    B.Client.call
      (Compiled.app compiled)
      ~headers:[ "content-type", content_type ]
      ~body:"hello"
      `POST
      "/render"
  in
  let wire = send "text/markdown; charset=utf-8" in
  assert (B.Response.status wire = 200);
  assert (String.equal (B.Response.body wire) "<p>hello</p>");
  assert (
    Option.equal
      String.equal
      (B.Response.header wire "content-type")
      (Some "text/html; charset=utf-8"));
  assert (B.Response.status (send "text/plain") = 415);
  let operation =
    Compiled.openapi compiled |> member "paths" |> member "/render" |> member "post"
  in
  operation |> member "requestBody" |> member "content" |> print;
  [%expect {| {"text/markdown":{"schema":{"type":"string"}}} |}];
  operation |> member "responses" |> member "200" |> member "content" |> print;
  [%expect {| {"text/html":{"schema":{"type":"string"}}} |}]
;;

let json_error content_type =
  post / "check"
  |> documented
  |> accepts (Request.json (module Payload))
  |> returns (case `Bad_request (Response.json ~content_type (module Payload)))
  ==> fun bad_request () body ->
  match Request_body.read body with
  | Ok value -> respond bad_request value
  | Error error -> Request_body.reject error
;;

let%expect_test "explicit JSON and decode errors keep schemas per media type" =
  let route = json_error "application/problem+json" in
  let compiled =
    compile_exn [ Group.make_with_context ~context:(Context.return ()) [ route ] ]
  in
  let document = Compiled.openapi compiled in
  document
  |> member "paths"
  |> member "/check"
  |> member "post"
  |> member "responses"
  |> member "400"
  |> member "content"
  |> print;
  [%expect
    {| {"application/json":{"schema":{"$ref":"#/components/schemas/TypedEndpointDecodeError"}},"application/problem+json":{"schema":{"$ref":"#/components/schemas/Payload"}}} |}];
  List.iter
    [ {|{"message":"invalid"}|}, "application/problem+json"; "{", "application/json" ]
    ~f:(fun (body, content_type) ->
      let wire =
        B.Client.call
          (Compiled.app compiled)
          ~headers:[ "content-type", "application/json" ]
          ~body
          `POST
          "/check"
      in
      assert (B.Response.status wire = 400);
      assert (
        Option.equal
          String.equal
          (B.Response.header wire "content-type")
          (Some content_type));
      Contract_test_support.response_exn
        ~document
        ~path:"/check"
        ~meth:"post"
        ~status:400
        ~headers:(B.Response.headers wire)
        ~body:(B.Response.body wire))
;;

let%test_unit "JSON responses require a concrete JSON media type" =
  List.iter [ "application/zip"; "application/*+json"; "text/plain" ] ~f:(fun name ->
    let route = json_error name in
    let group = Group.make_with_context ~context:(Context.return ()) [ route ] in
    match compile [ group ] with
    | Error [ Compile_error.Invalid_content_type { status = Some 400; _ } ] -> ()
    | _ -> assert false)
;;

let%test_unit "overlapping schemas for the same JSON media type accept the wire body" =
  let module Guard_payload = struct
    include Payload

    let t_jsonschema = Json_schema.with_openapi ~schema_name:"GuardPayload" t_jsonschema
  end
  in
  let content_type = "application/problem+json" in
  let context = guard (Response.json ~content_type (module Guard_payload)) in
  let compiled =
    compile_exn [ Group.make_with_context ~context [ json_error content_type ] ]
  in
  let wire =
    B.Client.call
      (Compiled.app compiled)
      ~headers:[ "content-type", "application/json" ]
      ~body:{|{"message":"invalid"}|}
      `POST
      "/check"
  in
  assert (B.Response.status wire = 400);
  Contract_test_support.response_exn
    ~document:(Compiled.openapi compiled)
    ~path:"/check"
    ~meth:"post"
    ~status:400
    ~headers:(B.Response.headers wire)
    ~body:(B.Response.body wire)
;;
