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
    match href "/" None [ "a" ] [ "b" ] with
    | Error (Href.Invalid_path_value "id") -> true
    | _ -> false);
  assert (
    match Href.of_uri (get / "%2f") with
    | Error (Href.Invalid_static_segment "%2f") -> true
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

module Created = struct
  module Payload = struct
    type 'a t = { id : 'a [@key "pet/id"] }
    [@@deriving to_yojson, jsonschema { fields = true }]
  end

  type links = { self : string } [@@deriving to_yojson, jsonschema]

  type t =
    { pet : int Payload.t [@key "new~pet"]
    ; links : links [@key "_links"]
    }
  [@@deriving to_yojson, jsonschema { fields = true }]
end

let create_and_fetch ~prefix ~wrong =
  let pet_id = arg_with_encoder ~to_string:Int.to_string "id" (Parameter.int ()) in
  let pet_id_ref = Relation.Param.path pet_id in
  let location = Header.required "Location" (Header.string ()) in
  let get_pet = Operation.v ~operation_id:"getPet" () in
  let id = Json_field.compose (Created.t_field_pet ()) (Created.Payload.t_field_id ()) in
  let self =
    Relation.v
      ~name:"self"
      ~target:get_pet
      [ Relation.parameter ~target:pet_id_ref (Relation.Source.response_body id) ]
    |> Relation.under_header location
  in
  let create =
    post / "pets"
    |> documented
    |> accepts Request.empty
    |> returns
         (case
            `Created
            (Response.json (module Created)
             |> Response.with_header location
             |> Response.with_relation self)
          <|> case `Internal_server_error (Response.empty ()))
    ==> fun created internal_error scope () ->
    let result =
      Relation.build_response
        scope
        ~case:created
        self
        ~values:[ Relation.Param.value pet_id_ref 42 ]
        ~make:(fun href ->
          ( href
          , { Created.pet =
                { id =
                    (if wrong then
                       17
                     else
                       42)
                }
            ; links = { self = href }
            } ))
    in
    match result with
    | Ok payload -> respond created payload
    | Error (Relation.Response_mismatch _) -> respond internal_error ()
    | Error _ -> failwith "Unexpected link error"
  in
  let target =
    get / "pets" /: pet_id
    |> documented ~operation:get_pet
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun id ok _scope () -> respond ok (Int.to_string id)
  in
  compile [ Group.make_with_context ~prefix ~context:Relation.context [ create; target ] ]
  |> unwrap
;;

let%expect_test "a created resource supplies the same ID to the runtime and OpenAPI links"
  =
  let compiled = create_and_fetch ~prefix:[ "v1" ] ~wrong:false in
  let app = Compiled.app compiled in
  let response = Http.Client.call app `POST "/v1/pets" in
  assert (Http.Response.status response = 201);
  let json = Http.Response.json response |> unwrap in
  let open Yojson.Safe.Util in
  let href = json |> member "_links" |> member "self" |> to_string in
  assert (
    String.equal
      (List.Assoc.find_exn
         (Http.Response.headers response)
         "Location"
         ~equal:String.Caseless.equal)
      href);
  let body_id = json |> member "new~pet" |> member "pet/id" |> to_int in
  let followed = Http.Client.call app `GET href in
  assert (Http.Response.status followed = 200);
  assert (String.equal (Http.Response.body followed) (Int.to_string body_id));
  let document = Compiled.openapi compiled in
  let created =
    document
    |> member "paths"
    |> member "/v1/pets"
    |> member "post"
    |> member "responses"
    |> member "201"
  in
  let link =
    Contract_test_support.resolve_response_exn document created
    |> member "links"
    |> member "self"
  in
  Stdlib.print_endline (Yojson.Safe.to_string link);
  [%expect
    {| {"operationId":"getPet","parameters":{"path.id":"$response.body#/new~0pet/pet~1id"}} |}];
  let target_operation =
    document
    |> member "paths"
    |> member "/v1/pets/{id}"
    |> member "get"
    |> member "operationId"
  in
  assert (Yojson.Safe.equal target_operation (member "operationId" link));
  Stdlib.print_endline href;
  [%expect {| /v1/pets/42 |}]
;;

let%test_unit "a constructor that changes the ID fails before sending Created" =
  let app = create_and_fetch ~prefix:[] ~wrong:true |> Compiled.app in
  assert (Http.Client.call app `POST "/pets" |> Http.Response.status = 500)
;;

let%test_unit
    "mutual links use app-local prefixes and preserve query values across encodings"
  =
  let csv = query_arg "ids" (Query.csv (Parameter.int ())) in
  let repeated = query_arg "id" (Query.repeated (Parameter.int ())) in
  let csv_ref = Relation.Param.query csv in
  let repeated_ref = Relation.Param.query repeated in
  let left = Operation.v ~operation_id:"left" () in
  let right = Operation.v ~operation_id:"right" () in
  let forward =
    Relation.v
      ~name:"forward"
      ~target:right
      [ Relation.parameter ~target:repeated_ref (Relation.Source.request csv_ref) ]
  in
  let back =
    Relation.v
      ~name:"back"
      ~target:left
      [ Relation.parameter ~target:csv_ref (Relation.Source.request repeated_ref) ]
  in
  let left =
    get / "left" /! csv
    |> documented ~operation:left
    |> accepts Request.empty
    |> returns (case `OK (Response.text () |> Response.with_relation forward))
    ==> fun ids ok scope () ->
    assert (List.equal Int.equal ids [ 1; 2 ]);
    respond ok (Relation.href scope ~case:ok forward |> unwrap)
  in
  let right =
    get / "right" /! repeated
    |> documented ~operation:right
    |> accepts Request.empty
    |> returns (case `OK (Response.text () |> Response.with_relation back))
    ==> fun ids ok scope () ->
    assert (List.equal Int.equal ids [ 1; 2 ]);
    respond ok (Relation.href scope ~case:ok back |> unwrap)
  in
  let app prefix =
    compile_exn
      [ Group.make_with_context
          ~prefix:[ prefix ]
          ~context:Relation.context
          [ left; right ]
      ]
    |> Compiled.app
  in
  let one = app "one" in
  let two = app "two" in
  let check app prefix =
    let start = "/" ^ prefix ^ "/left?ids=1,2" in
    let follow = Http.Client.call app `GET in
    let next = Http.Response.body (follow start) in
    assert (String.equal next ("/" ^ prefix ^ "/right?id=1&id=2"));
    assert (String.equal (Http.Response.body (follow next)) start)
  in
  check one "one";
  check two "two"
;;

module Optional = struct
  type t =
    { omitted : string option [@default None]
    ; nullable : string option
    }
  [@@deriving to_yojson, jsonschema { fields = true }]
end

let%test_unit
    "relations distinguish omitted fields, JSON null, and invalid response cases"
  =
  let query = arg "q" (Parameter.string ()) in
  let target = Operation.v ~operation_id:"target" () in
  let q = Relation.Param.optional_query query in
  let location = Header.optional "X-Source" (Header.string ()) in
  let relate name field =
    Relation.v
      ~name
      ~target
      [ Relation.parameter ~target:q (Relation.Source.response_body field) ]
    |> Relation.under_header location
  in
  let omit = relate "omit" (Optional.t_field_omitted ()) in
  let null = relate "nullable" (Optional.t_field_nullable ()) in
  let header =
    Relation.v
      ~name:"header"
      ~target
      [ Relation.parameter ~target:q (Relation.Source.response_header location) ]
    |> Relation.under_header location
  in
  let spec = Response.json (module Optional) |> Response.with_header location in
  let from =
    get / "source"
    |> documented
    |> accepts Request.empty
    |> returns
         (case
            `OK
            (spec
             |> Response.with_relation omit
             |> Response.with_relation null
             |> Response.with_relation header)
          <|> case `Created spec)
    ==> fun ok other scope () ->
    let response = Some "a b", { Optional.omitted = None; nullable = None } in
    assert (String.equal (Relation.href scope ~case:ok ~response omit |> unwrap) "/target");
    assert (
      match Relation.href scope ~case:ok ~response null with
      | Error (Relation.Invalid_source _) -> true
      | _ -> false);
    assert (
      String.equal
        (Relation.href scope ~case:ok ~response header |> unwrap)
        "/target?q=a%20b");
    assert (
      match Relation.href scope ~case:other ~response omit with
      | Error Relation.Foreign_case -> true
      | _ -> false);
    respond ok response
  in
  let destination =
    get / "target" /? query
    |> documented ~operation:target
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun _ ok _scope () -> respond ok ()
  in
  let app =
    compile_exn
      [ Group.make_with_context ~context:Relation.context [ from; destination ] ]
    |> Compiled.app
  in
  assert (Http.Client.call app `GET "/source" |> Http.Response.status = 200)
;;

module String_value = struct
  type t = string [@@deriving to_yojson, jsonschema]
end

let%test_unit "response cases stay distinct across applications of Make to one backend" =
  let module A = Make (Http) in
  let module B = Make (Http) in
  let operation = Operation.v ~operation_id:"target" () in
  let escaped = ref None in
  let relation = A.Relation.v ~name:"next" ~target:operation [] in
  let source =
    let open A in
    get / "source"
    |> documented
    |> accepts Request.empty
    |> returns (case `Created (Response.text () |> Response.with_relation relation))
    ==> fun created _ () ->
    escaped := Some created;
    respond created "created"
  in
  let other =
    let open B in
    get / "other"
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun _ scope () ->
    let foreign = Option.value_exn !escaped in
    assert (
      match Relation.href scope ~case:foreign relation with
      | Error Relation.Foreign_case -> true
      | _ -> false);
    respond foreign "wrong case"
  in
  let target =
    get / "target"
    |> documented ~operation
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun ok _ () -> respond ok ()
  in
  let app =
    compile_exn
      [ Group.make_with_context ~context:Relation.context [ source; other; target ] ]
    |> Compiled.app
  in
  assert (Http.Client.call app `GET "/source" |> Http.Response.status = 201);
  match Http.Client.call app `GET "/other" with
  | exception Runtime_error (Undeclared_response_case { status = 201; _ }) -> ()
  | _ -> failwith "Foreign case escaped the runtime membership check"
;;

let%test_unit "literal links reject route shadowing and preserve ordinary dollar signs" =
  let id = arg "id" (Parameter.string ()) in
  let operation = Operation.v ~operation_id:"pet" () in
  let relation name value =
    Relation.v
      ~name
      ~target:operation
      [ Relation.parameter
          ~target:(Relation.Param.path id)
          (Relation.Source.literal (module String_value) value)
      ]
  in
  let slash = relation "slash" "/" in
  let source shadow safe =
    get / "source"
    |> documented
    |> accepts Request.empty
    |> returns
         (case
            `OK
            (Response.text ()
             |> Response.with_relation shadow
             |> Response.with_relation slash
             |> Response.with_relation safe))
    ==> fun ok scope () ->
    assert (
      match Relation.href scope ~case:ok shadow with
      | Error (Relation.Shadowed _) -> true
      | _ -> false);
    assert (
      match Relation.href scope ~case:ok slash with
      | Error (Relation.Invalid_href (Href.Invalid_path_value "id")) -> true
      | _ -> false);
    respond ok (Relation.href scope ~case:ok safe |> unwrap)
  in
  let pet =
    get / "pets" /: id
    |> documented ~operation
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun id ok _ () -> respond ok id
  in
  let fixed meth =
    meth / "pets" / "new"
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun ok _ () -> respond ok ()
  in
  let compile source =
    compile
      [ Group.make_with_context
          ~context:Relation.context
          [ source; fixed post; pet; fixed get ]
      ]
  in
  let shadow = relation "shadow" "new" in
  let app =
    compile (source shadow (relation "safe" "price$5")) |> unwrap |> Compiled.app
  in
  let href = Http.Client.call app `GET "/source" |> Http.Response.body in
  assert (String.equal href "/pets/price%245");
  assert (Http.Client.call app `GET href |> Http.Response.body |> String.equal "price$5");
  assert (
    match compile (source shadow (relation "unsafe" "$response.body#/id")) with
    | Error [ Compile_error.Invalid_response_link { name = "unsafe"; _ } ] -> true
    | _ -> false)
;;

let%test_unit "compile checks declaration identity and required target bindings" =
  let id = arg "id" (Parameter.int ()) in
  let other_id = arg "id" (Parameter.int ()) in
  let target = Operation.v ~operation_id:"read" () in
  let destination =
    get / "read" /: id
    |> documented ~operation:target
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun _ ok () () -> respond ok ()
  in
  let from bindings target =
    let relation = Relation.v ~name:"next" ~target bindings in
    get / "source" /: id
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.empty () |> Response.with_relation relation))
    ==> fun _ ok () () -> respond ok ()
  in
  let compile bindings target = compile_routes [ from bindings target; destination ] in
  let id = Relation.Param.path id in
  let other_id = Relation.Param.path other_id in
  let fails result expected =
    match result with
    | Ok _ -> failwith "An invalid relation compiled"
    | Error errors ->
      assert (
        List.exists errors ~f:(function
          | Compile_error.Invalid_response_link { reason; _ } ->
            String.is_substring reason ~substring:expected
          | _ -> false))
  in
  fails (compile [] target) "missing required binding";
  fails
    (compile [ Relation.parameter ~target:id (Relation.Source.request other_id) ] target)
    "foreign source parameter";
  fails
    (compile [ Relation.parameter ~target:other_id (Relation.Source.request id) ] target)
    "foreign target parameter";
  fails
    (compile
       [ Relation.parameter ~target:id (Relation.Source.request id) ]
       (Operation.v ~operation_id:"read" ()))
    "target operation declaration is missing"
;;
