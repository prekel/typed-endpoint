open! Base
open Typed_endpoint
module Http = Typed_endpoint_testing
module E = Make (Http)
open E

let compile_routes ?prefix routes =
  compile [ Group.make_with_context ?prefix ~context:(Context.return ()) routes ]
;;

let unwrap = function
  | Ok value -> value
  | Error _ -> failwith "Unexpected error"
;;

let echo () =
  let scalar = Parameter.string () in
  get
  / "echo"
  /: arg_with_encoder ~to_string:Fn.id "id" scalar
  /? arg_with_encoder ~to_string:Fn.id "q" scalar
  /! query_arg_with_encoder ~to_values:Fn.id "tag" (Query.repeated scalar)
  /! query_arg_with_encoder ~to_values:Fn.id "csv" (Query.csv scalar)
;;

let%expect_test "a generated href dispatches to the declared route and round-trips values"
  =
  let prefix = [ "v1" ] in
  let route =
    echo ()
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun id q tags csv ok () () ->
    assert (String.equal id "a/b%?#é");
    assert (Option.equal String.equal q (Some "+&="));
    assert (List.equal String.equal tags [ "a,b"; "c+d" ]);
    assert (List.equal String.equal csv [ "d e"; "f/g" ]);
    respond ok "matched"
  in
  let href =
    Href.of_uri ~prefix (echo ()) "a/b%?#é" (Some "+&=") [ "a,b"; "c+d" ] [ "d e"; "f/g" ]
    |> unwrap
  in
  Stdlib.print_endline href;
  [%expect
    {| /v1/echo/a%2Fb%25%3F%23%C3%A9?q=%2B%26%3D&tag=a%2Cb&tag=c%2Bd&csv=d%20e,f%2Fg |}];
  let app = compile_routes ~prefix [ route ] |> unwrap |> Compiled.app in
  let response = Http.Client.call app `GET href in
  assert (Http.Response.status response = 200);
  assert (String.equal (Http.Response.body response) "matched")
;;

let%test_unit "href rejects unrepresentable values and omits absent optional queries" =
  let href = Href.of_uri (echo ()) in
  assert (String.equal (href "id" None [ "a" ] [ "b" ] |> unwrap) "/echo/id?tag=a&csv=b");
  assert (
    match href ".." None [ "a" ] [ "b" ] with
    | Error (Href.Invalid_path_value "id") -> true
    | _ -> false);
  assert (
    match href "id" None [] [ "b" ] with
    | Error (Href.Invalid_query_collection "tag") -> true
    | _ -> false);
  assert (
    match href "id" None [ "a" ] [ "b,c" ] with
    | Error (Href.Invalid_query_collection "csv") -> true
    | _ -> false);
  assert (String.equal (Href.of_uri ~prefix:[ "v1" ] get |> unwrap) "/v1");
  assert (
    match Href.of_uri (get / "%2e.") with
    | Error (Href.Invalid_static_segment "%2e.") -> true
    | _ -> false);
  let uri = get /: arg "id" (Parameter.int ()) in
  assert (
    match Href.of_uri uri 1 with
    | Error (Href.Missing_encoder "id") -> true
    | _ -> false)
;;

module Source = struct
  module Parent = struct
    type t = { value : int [@key "~value"] } [@@deriving to_yojson, jsonschema]
  end

  type t = { parent : Parent.t [@key "parent/id"] } [@@deriving to_yojson, jsonschema]
end

let linked_route operation_id value =
  let link = Openapi.Link.v ~operation_id ~parameters:[ "path.id", value ] () in
  get / "source"
  |> documented
  |> accepts Request.empty
  |> returns
       (case
          `OK
          (Response.json (module Source) |> Response.with_link ~name:"related" link))
  ==> fun ok () () -> respond ok { Source.parent = { value = 7 } }
;;

let destination =
  get / "destination" /: arg "id" (Parameter.int ())
  |> documented ~operation_id:"destination"
  |> accepts Request.empty
  |> returns (case `OK (Response.empty ()))
  ==> fun _id ok () () -> respond ok ()
;;

let%expect_test "OpenAPI links resolve forward references and escape pointer tokens" =
  let compiled =
    compile_routes
      [ linked_route "destination" (Openapi.Link.Response_body [ "parent/id"; "~value" ])
      ; destination
      ]
    |> unwrap
  in
  let document = Compiled.openapi compiled in
  let open Yojson.Safe.Util in
  let response =
    document
    |> member "paths"
    |> member "/source"
    |> member "get"
    |> member "responses"
    |> member "200"
  in
  let response = Contract_test_support.resolve_response_exn document response in
  let links = member "links" response in
  Stdlib.print_endline (Yojson.Safe.to_string links);
  [%expect
    {| {"related":{"operationId":"destination","parameters":{"path.id":"$response.body#/parent~1id/~0value"}}} |}];
  let response = Http.Client.call (Compiled.app compiled) `GET "/source" in
  assert (Http.Response.status response = 200);
  let body = Http.Response.body response in
  assert (String.equal body {|{"parent/id":{"~value":7}}|});
  Contract_test_support.response_exn
    ~document
    ~path:"/source"
    ~meth:"get"
    ~status:200
    ~headers:(Http.Response.headers response)
    ~body
;;

let%test_unit
    "OpenAPI links reject unknown operations and undeclared source path parameters"
  =
  let errors =
    match compile_routes [ linked_route "missing" (Openapi.Link.Request_path "id") ] with
    | Ok _ -> failwith "An invalid link compiled successfully"
    | Error errors -> errors
  in
  assert (List.length errors = 2);
  List.iter errors ~f:(function
    | Compile_error.Invalid_response_link
        { path = "/source"; status = 200; name = "related"; _ } -> ()
    | _ -> failwith "Unexpected compile error")
;;
