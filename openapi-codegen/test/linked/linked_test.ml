open! Base
module B = Typed_endpoint_testing
module S = Linked_api.Server.Make (B)
module E = S.Endpoint
module O = Linked_api.Operations
module D = Linked_api.Dto
module G = Typed_endpoint_openapi

let compiled ?interceptors () =
  let store_item () (req : O.Store_item.Request.t) =
    let value : O.Browse.Response_200.t = req.body in
    O.Store_item.Response.Status_201 value
  in
  let browse () (req : O.Browse.Request.t) =
    let title =
      match req.query_limit with
      | None -> "absent"
      | Some None -> "null"
      | Some (Some n) -> Int64.to_string n
    in
    let item =
      D.Item.of_yojson (`Assoc [ "title", `String title ]) |> Result.ok_or_failwith
    in
    O.Browse.Response.Status_200 item
  in
  S.Shelf.groups ~context:(E.Context.return ()) ~decode_errors:() { browse; store_item }
  |> E.compile_exn ?interceptors
;;

let%expect_test "operation ID matches the intercepted route and exported operation" =
  let observed = ref None in
  let intercept ~(route_info : Typed_endpoint.Route_info.t) ~request:_ ~next =
    observed := route_info.operation_id;
    next ()
  in
  let api = compiled ~interceptors:[ intercept ] () in
  let id = O.Store_item.operation_id in
  Stdlib.print_endline id;
  [%expect {| storeItem |}];
  let response =
    B.Client.call
      (E.Compiled.app api)
      ~headers:[ "content-type", "application/json" ]
      ~body:{|{"title":"Story"}|}
      `POST
      "/shelf"
  in
  assert (B.Response.status response = 201);
  assert (Option.equal String.equal !observed (Some id));
  let open Yojson.Safe.Util in
  let operation =
    E.Compiled.openapi api |> member "paths" |> member "/shelf" |> member "post"
  in
  assert (String.equal (member "operationId" operation |> to_string) id)
;;

let%expect_test "nullable scalar query distinguishes absent, null and ordinary values" =
  let app = E.Compiled.app (compiled ()) in
  let call query =
    let response = B.Client.call app `GET ("/shelf" ^ query) in
    Stdlib.Printf.printf "%d %s\n" (B.Response.status response) (B.Response.body response)
  in
  call "";
  [%expect {| 200 {"title":"absent"} |}];
  call "?limit=null";
  [%expect {| 200 {"title":"null"} |}];
  call "?limit=4";
  [%expect {| 200 {"title":"4"} |}];
  call "?limit=bad";
  [%expect
    {| 400 {"code":"invalid_parameter","message":"invalid query parameter limit"} |}]
;;

let%expect_test "reference chains preserve shared types, unions, nulls and closed objects"
  =
  let app = E.Compiled.app (compiled ()) in
  let post body =
    let response =
      B.Client.call
        app
        ~headers:[ "content-type", "application/json" ]
        ~body
        `POST
        "/shelf"
    in
    Stdlib.Printf.printf "%d %s\n" (B.Response.status response) (B.Response.body response)
  in
  post
    {|{"title":"Jazz","medium":{"kind":"album"},"identifier":2,"subtitle":null,"attributes":{"tag-style":"live"},"origin":{"city":"Tokyo","year":1999},"rating":true}|};
  [%expect
    {| 201 {"attributes":{"tag-style":"live"},"identifier":2,"medium":{"kind":"album"},"origin":{"city":"Tokyo","year":1999},"rating":true,"subtitle":null,"title":"Jazz"} |}];
  post {|{"identifier":"abc","rating":3,"title":"Story","subtitle":"Part 1"}|};
  [%expect {| 201 {"identifier":"abc","rating":3,"subtitle":"Part 1","title":"Story"} |}];
  post {|{"title":"Story","edition":{"year":2001,"volume":2}}|};
  [%expect {| 201 {"edition":{"volume":2,"year":2001},"title":"Story"} |}];
  post {|{"title":"Story","edition":{"extra":0}}|};
  [%expect
    {| 400 {"code":"invalid_body","message":"request body does not match the declared schema"} |}];
  post {|{"title":"Jazz","origin":{"other":true}}|};
  [%expect
    {| 400 {"code":"invalid_body","message":"request body does not match the declared schema"} |}];
  post {|{"title":"Jazz","attributes":{"other":"bad"}}|};
  [%expect
    {| 400 {"code":"invalid_body","message":"request body does not match the declared schema"} |}];
  post {|{"title":"Jazz","attributes":{"tag-style":42}}|};
  [%expect
    {| 400 {"code":"invalid_body","message":"request body does not match the declared schema"} |}]
;;

let%expect_test
    "export resolves discriminator targets against emitted schemas and reimports"
  =
  let open Yojson.Safe.Util in
  let doc = E.Compiled.openapi (compiled ()) in
  let props =
    doc |> member "components" |> member "schemas" |> member "Item" |> member "properties"
  in
  let medium = member "medium" props in
  let mapping = medium |> member "discriminator" |> member "mapping" in
  Stdlib.print_endline (member "album" mapping |> to_string);
  [%expect {| #/components/schemas/Item/properties/medium/oneOf/1 |}];
  let related = props |> member "related" |> member "properties" |> member "a /%" in
  Stdlib.print_endline
    (related |> member "discriminator" |> member "mapping" |> member "album" |> to_string);
  [%expect
    {| #/components/schemas/Item/properties/related/properties/a%20~1%25/oneOf/1 |}];
  assert (
    String.equal
      (medium
       |> member "oneOf"
       |> index 1
       |> member "properties"
       |> member "kind"
       |> member "const"
       |> to_string)
      "album");
  let config =
    G.Config.of_yojson
      (Yojson.Safe.from_string {|{"nullable_query":"literal_null","unions":"variants"}|})
    |> Result.ok
    |> Option.value_exn
  in
  match G.generate ~config doc with
  | Ok files -> assert (List.length files = 8)
  | Error es ->
    Stdlib.failwith (String.concat ~sep:"\n" (List.map es ~f:G.Diagnostic.to_string))
;;

let%expect_test "generated links distinguish absent and null; allOf applies on input" =
  let href query_limit = O.Browse.href { query_limit } in
  assert (Poly.equal (href None) (Ok "/shelf"));
  assert (Poly.equal (href (Some None)) (Ok "/shelf?limit=null"));
  assert (Poly.equal (href (Some (Some 5L))) (Ok "/shelf?limit=5"));
  let response =
    B.Client.call
      (E.Compiled.app (compiled ()))
      ~headers:[ "content-type", "application/json" ]
      ~body:{|{"title":""}|}
      `POST
      "/shelf"
  in
  assert (B.Response.status response = 400);
  assert (Result.is_error (D.Title.validate ""));
  assert (Result.is_ok (D.Title.validate "é"))
;;
