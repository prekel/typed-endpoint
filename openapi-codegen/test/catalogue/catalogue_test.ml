open! Base
module B = Typed_endpoint_testing
module S = Catalogue_api.Server.Make (B)
module E = S.Endpoint
module D = Catalogue_api.Dto
module O = Catalogue_api.Operations
module L = Catalogue_api.App_types.Label
module V = Catalogue_api.Support.Validation

let calls = ref 0

let compile ?(count = 1L) ?(label = "Lab") ?(bad = "invalid") () =
  let add_label () (request : O.Add_label.Request.t) =
    Int.incr calls;
    let label : L.t = request.body.label in
    O.Add_label.Response.Status_201 label
  in
  let get_v1_by_slug () (_ : O.Get_v1_by_slug.Request.t) =
    Int.incr calls;
    O.Get_v1_by_slug.Response.Status_200 { header_count = count; body = L.Label label }
  in
  S.Inventory.groups
    ~context:(E.Context.return ())
    ~decode_errors:{ add_label_400 = (fun _ -> bad) }
    { add_label; get_v1_by_slug }
  |> E.compile_exn ~max_body_bytes:128
;;

let post ?(mime = "application/json") api body =
  B.Client.call (E.Compiled.app api) `POST "/v1" ~body ~headers:[ "Content-Type", mime ]
;;

let%test_unit "metadata, stable IDs and exhaustive typed dispatch" =
  let method_ = function
    | O.Pack O.Add_label -> `POST
    | O.Pack O.Get_v1_by_slug -> `GET
  in
  assert (
    List.equal
      String.equal
      (List.map O.all ~f:O.operation_id)
      [ "addLabel"; "get_v1_by_slug" ]);
  List.iter O.all ~f:(fun op -> assert (Poly.equal (method_ op) (O.metadata op).method_));
  assert (Option.is_none (O.of_operation_id "add_label"));
  let meta = O.of_operation_id "get_v1_by_slug" |> Option.value_exn |> O.metadata in
  assert (Option.is_none meta.declared_operation_id);
  assert (String.equal meta.path_template "/v1/{slug}");
  assert (String.equal meta.group "Inventory");
  assert (Poly.equal meta.extensions.audit (Some false));
  assert (Int64.equal meta.extensions.level Int64.max_value);
  assert (Option.is_none O.Add_label.metadata.extensions.audit);
  assert (Poly.equal O.Add_label.metadata.decode_error_statuses [ 400; 413; 415 ]);
  assert (Poly.equal O.Add_label.metadata.response_statuses [ 201; 400 ]);
  let doc = E.Compiled.openapi (compile ()) in
  let open Yojson.Safe.Util in
  assert (
    String.equal
      (doc
       |> member "paths"
       |> member "/v1/{slug}"
       |> member "get"
       |> member "operationId"
       |> to_string)
      meta.operation_id);
  let label = doc |> member "components" |> member "schemas" |> member "Label" in
  assert (member "minLength" label |> to_int = 2)
;;

let%test_unit "a bad body fails before external decoding and handler invocation" =
  let api = compile () in
  L.reads := 0;
  L.writes := 0;
  calls := 0;
  let invalid =
    [ {|{"label":"L"}|}
    ; {|{"label":"wrong"}|}
    ; {|{"label":"L123456"}|}
    ; {|{"label":"Lab","alias":null}|}
    ; {|{"label":"Lab","priority":8}|}
    ; {|{"label":"Lab","priority":6}|}
    ; {|{"label":"Lab","priority":10}|}
    ; {|{"label":"Lab","priority":1}|}
    ; {|{"label":"Lab","priority":-2}|}
    ]
  in
  List.iter invalid ~f:(fun input ->
    let r = post api input in
    assert (B.Response.status r = 400);
    assert (String.equal (B.Response.body r) {|"invalid"|}));
  assert (B.Response.status (post ~mime:"text/plain" api "{}") = 415);
  assert (B.Response.status (post api (String.make 129 'a')) = 413);
  assert (!L.reads = 0 && !calls = 0);
  let r = post api {|{"label":"Lé","alias":null,"priority":8}|} in
  assert (B.Response.status r = 201);
  assert (!L.reads = 1 && !L.writes = 1 && !calls = 1)
;;

let%test_unit "typed validation carries operation and schema context" =
  let body : D.Entry.t = { label = L.Label "L"; alias = Absent; priority = None } in
  match O.Add_label.Request.validate { body } with
  | Ok () -> assert false
  | Error errors ->
    let e = List.hd_exn errors in
    assert (Poly.equal e.operation_id (Some "addLabel"));
    assert (Poly.equal e.direction (Some `Request));
    assert (Poly.equal e.location (Some "body"));
    assert (String.equal e.source "catalogue.json");
    assert (String.equal e.instance_pointer "/label");
    assert (String.equal e.keyword "minLength");
    assert (String.equal e.schema_pointer "#/components/schemas/Label/minLength")
;;

let%test_unit "URLs preserve repeats and CSV, input validation checks whole collections" =
  let module Get = O.Get_v1_by_slug in
  let url : Get.Url.t =
    { path_slug = "a b"; query_ids = Some [ 2L; 3L ]; query_tags = Some [ "a,b"; "c&d" ] }
  in
  let href = Get.href url |> Result.ok |> Option.value_exn in
  assert (String.equal href "/v1/a%20b?ids=2,3&tags=a%2Cb&tags=c%26d");
  assert (Result.is_error (Get.href { url with query_tags = Some [] }));
  List.iter [ ""; "."; ".."; "/"; "x" ] ~f:(fun path_slug ->
    assert (Result.is_error (Get.href { url with path_slug })));
  let app = E.Compiled.app (compile ()) in
  let call ?headers path = B.Client.call app ?headers `GET path |> B.Response.status in
  assert (call href = 200);
  calls := 0;
  List.iter
    [ "/v1/a"; "/v1/abc?ids=1,2"; "/v1/abc?tags=x"; "/v1/abc?tags=x&tags=x" ]
    ~f:(fun target -> assert (call target = 400));
  assert (call ~headers:[ "X-Test", "bad" ] href = 400);
  assert (!calls = 0)
;;

let%test_unit "enforced responses validate headers, actual JSON and decode mappers" =
  let invalid status location call =
    match call () with
    | _ -> assert false
    | exception V.Invalid_response (_, code, errors) ->
      assert (code = status);
      let e = List.hd_exn errors in
      assert (Poly.equal e.status (Some status));
      assert (Poly.equal e.location (Some location))
  in
  let get api () = B.Client.call (E.Compiled.app api) `GET "/v1/abc" in
  L.writes := 0;
  invalid 200 "header:Count" (get (compile ~count:(-1L) ()));
  assert (!L.writes = 0);
  invalid 200 "body" (get (compile ~label:"x" ()));
  assert (!L.writes = 1);
  invalid 400 "body" (fun () -> post (compile ~bad:"" ()) "{}")
;;

let%test_unit "JSON equality, escaped pointers, exact integers and bounded errors" =
  let check schema json =
    V.check
      ~source:"test"
      ~pointer:"#"
      (Yojson.Safe.from_string schema)
      (Yojson.Safe.from_string json)
  in
  let failed s j = Result.is_error (check s j) in
  assert (failed {|{"uniqueItems":true}|} {|[{"a":1,"b":0},{"b":0,"a":1.0}]|});
  assert (failed {|{"minimum":9223372036854775807}|} "9223372036854775806");
  assert (failed {|{"propertyNames":{"maxLength":1}}|} {|{"ab":null}|});
  assert (not (failed {|{"maxLength":1}|} {|"😀"|}));
  let errors =
    check {|{"properties":{"a/b~":{"const":2}}}|} {|{"a/b~":1}|}
    |> Result.error
    |> Option.value_exn
  in
  assert (String.equal (List.hd_exn errors).instance_pointer "/a~1b~0");
  let errors =
    V.check
      ~source:"test"
      ~pointer:"#"
      (Yojson.Safe.from_string {|{"items":{"type":"string"}}|})
      (`List (List.init 100 ~f:(fun i -> `Int i)))
    |> Result.error
    |> Option.value_exn
  in
  assert (List.length errors = 33);
  assert (String.equal (List.last_exn errors).keyword "truncated")
;;

let%test_unit "standalone targets and manual validation" =
  let module M = Dto_only.Dto.Label in
  assert (Result.is_error (M.validate "x"));
  assert (Poly.equal (M.input.decode (`String "x")) (Ok "x"));
  assert (Poly.equal ((M.output "x" 200 "body").encode "x") (`String "x"));
  assert (List.length Operations_only.Operations.all = 1);
  assert (
    Result.is_error
      (Operations_only.Operations.Add_label.Response.validate (Status_201 "x")))
;;
