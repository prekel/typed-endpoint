open! Base
open Typed_endpoint
module B = Typed_endpoint_testing
module Wire = B.Response
module E = Make (B)
open E

let member = Yojson.Safe.Util.member
let print json = Stdlib.print_endline (Yojson.Safe.to_string json)
let group ?(context = Context.return ()) routes = Group.make_with_context ~context routes
let build route = compile_exn [ group [ route ] ]

let check_header r name expected =
  assert (Option.equal String.equal (Wire.header r name) (Some expected))
;;

module Pet = struct
  type t = { name : string } [@@deriving yojson, jsonschema { fields = true }]

  let t_jsonschema = Json_schema.with_openapi ~schema_name:"Pet" t_jsonschema
end

module Xml = struct
  type t = Pet.t

  let content_type = "Application/XML"
  let schema = Json_schema.with_openapi ~schema_name:"PetXml" Pet.t_jsonschema
  let encode (pet : t) = "<pet>" ^ pet.name ^ "</pet>"

  let decode = function
    | "<pet>Milo</pet>" -> Ok { Pet.name = "Milo" }
    | _ -> Error "private parser diagnostics"
  ;;
end

let input = Request.one_of (Decoder.json (module Pet)) [ Decoder.custom (module Xml) ]
let json = Encoder.json (module Pet)
let csv = Encoder.text ~content_type:"text/csv" ~encode:(fun (p : Pet.t) -> p.name) ()
let output = Response.negotiate ~description:"Pet" ~default:json [ csv ]

let echo request response =
  post / "pets" |> documented |> accepts request |> returns (case `OK response)
  ==> fun ok () body ->
  match Request_body.read body with
  | Ok pet -> respond ok pet
  | Error error -> Request_body.reject error
;;

let pets = build (echo input output)

let send
      ?(headers = [])
      ?(content_type = "application/json")
      ?(body = {|{"name":"Milo"}|})
      compiled
  =
  B.Client.call
    (Compiled.app compiled)
    ~headers:(("Content-Type", content_type) :: headers)
    ~body
    `POST
    "/pets"
;;

let%test_unit "Accept weights, specificity, quoting and local server order" =
  let call accept = send ~headers:[ "Accept", accept ] pets in
  let check accept status content_type body =
    let r = call accept in
    if Wire.status r <> status || not (String.equal (Wire.body r) body) then
      failwith ("Unexpected negotiation result for " ^ accept ^ ": " ^ Wire.body r);
    check_header r "vary" "Accept";
    check_header r "content-type" content_type
  in
  List.iter
    [ "*/*"
    ; "text/csv, application/json"
    ; "text/*;q=1, text/csv;q=0.2, application/json;q=0.8"
    ; "text/csv;q=0.1, application/json;q=0.101"
    ; "text/csv;q=0.9, application/json;Q=1.000"
    ; "text/csv;charset=utf-8;q=0, text/csv, application/json;q=0.01"
    ; "application/json;q=1., application/json;q=0, text/csv"
    ]
    ~f:(fun a -> check a 200 "application/json" {|{"name":"Milo"}|});
  List.iter
    [ "text/*"
    ; "application/json;q=0, */*;q=1"
    ; "text/csv;charset=UTF-8"
    ; {|TEXT/CSV ; CHARSET="ut\f-8"|}
    ; ", ,text/csv, "
    ; "application/json;q=.1, text/csv"
    ; "application/json;q=1.001, text/csv"
    ; "application/json;q=1;q=0, text/csv"
    ; "application/json;q=0.9999, text/csv;q=0.001"
    ; {|application/json;value="x\",application/json,foo;bar",text/csv|}
    ; "application/json;q=0, application/json, text/csv"
    ]
    ~f:(fun a -> check a 200 "text/csv; charset=utf-8" "Milo");
  List.iter
    [ ""
    ; " , "
    ; "*/*;q=0"
    ; "application/*+json"
    ; "image/png"
    ; "text/csv;charset=iso-8859-1"
    ; "application/json;charset=utf-8"
    ; "application/json;q=1.1"
    ; "application/json;q=0.1234"
    ; "*/csv"
    ; {|text/csv;charset="utf-8|}
    ; "text/csv;q=1;q=1"
    ; "text/csv;q=-1"
    ]
    ~f:(fun a ->
      check a 406 "application/json" {|{"available":["application/json","text/csv"]}|});
  let r = send pets in
  check_header r "vary" "Accept";
  check_header r "content-type" "application/json"
;;

let responses document =
  document |> member "paths" |> member "/pets" |> member "post" |> member "responses"
;;

let%expect_test "independent request schemas and negotiated response contracts" =
  let doc = Compiled.openapi pets in
  doc
  |> member "paths"
  |> member "/pets"
  |> member "post"
  |> member "requestBody"
  |> member "content"
  |> print;
  [%expect
    {| {"application/json":{"schema":{"$ref":"#/components/schemas/Pet"}},"application/xml":{"schema":{"$ref":"#/components/schemas/PetXml"}}} |}];
  let response status =
    responses doc |> member status |> Contract_test_support.resolve_response_exn doc
  in
  response "200" |> print;
  [%expect
    {| {"description":"Pet","headers":{"Vary":{"required":true,"description":"Response varies by Accept","schema":{"type":"string","enum":["Accept"]}}},"content":{"application/json":{"schema":{"$ref":"#/components/schemas/Pet"}},"text/csv":{"schema":{"type":"string"}}}} |}];
  response "406" |> print;
  [%expect
    {| {"description":"Not Acceptable","headers":{"Vary":{"required":true,"description":"Response varies by Accept","schema":{"type":"string","enum":["Accept"]}}},"content":{"application/json":{"schema":{"$ref":"#/components/schemas/TypedEndpointNotAcceptable"}}}} |}]
;;

let%test_unit "wire responses validate against all exported contracts" =
  let from_xml =
    send ~content_type:"APPLICATION/XML; charset=utf-8" ~body:"<pet>Milo</pet>" pets
  in
  assert (String.equal (Wire.body from_xml) {|{"name":"Milo"}|});
  let wires =
    [ from_xml
    ; send ~headers:[ "accept", "text/csv" ] pets
    ; send ~headers:[ "accept", "image/png" ] pets
    ; send ~content_type:"text/plain" pets
    ; send ~content_type:"application/xml" pets
    ]
  in
  List.iter
    Openapi.Spec_version.[ V3_0_3; V3_1_0; V3_2_1 ]
    ~f:(fun spec_version ->
      let document =
        match Compiled.export_openapi ~spec_version pets with
        | Ok doc -> doc
        | Error _ -> failwith "Failed to export negotiation contract"
      in
      List.iter wires ~f:(fun r ->
        Contract_test_support.response_exn
          ~document
          ~path:"/pets"
          ~meth:"post"
          ~status:(Wire.status r)
          ~headers:(Wire.headers r)
          ~body:(Wire.body r)))
;;

let%test_unit
    "custom JSON preserves original bytes and bypasses Yojson in both directions"
  =
  let module Raw = struct
    type t = string

    let content_type = "application/json"
    let schema = Json_schema.string ()
    let decode bytes = Ok bytes
    let encode = Fn.id
  end
  in
  let compiled =
    build (echo (Request.custom (module Raw)) (Response.custom (module Raw)))
  in
  let body = {|  "\u0061"  |} in
  let r = send ~headers:[ "accept", "*/*;q=0" ] ~body compiled in
  assert (String.equal (Wire.body r) body);
  check_header r "content-type" "application/json";
  assert (Option.is_none (Wire.header r "vary"));
  assert (Poly.equal (responses (Compiled.openapi compiled) |> member "406") `Null)
;;

let%test_unit "Decoder.map combines unrelated types while preserving both wire schemas" =
  let module Number = struct
    type t = int

    let content_type = "application/x-number"
    let schema = Json_schema.integer ()
    let decode s = Result.of_option (Int.of_string_opt s) ~error:"invalid number"
  end
  in
  let request =
    Request.one_of
      (Decoder.map (Decoder.json (module Pet)) ~f:(fun p -> `Pet p))
      [ Decoder.map (Decoder.custom (module Number)) ~f:(fun n -> `Number n) ]
  in
  let response =
    Response.negotiate
      ~default:
        (Encoder.binary
           ~encode:(function
             | `Pet (p : Pet.t) -> p.name
             | `Number n -> Int.to_string n)
           ())
      []
  in
  let compiled = build (echo request response) in
  assert (String.equal (Wire.body (send compiled)) "Milo");
  assert (
    String.equal
      (Wire.body (send ~content_type:Number.content_type ~body:"3" compiled))
      "3");
  assert (Wire.status (send ~headers:[ "accept", "text/*" ] compiled) = 406);
  let content =
    Compiled.openapi compiled
    |> member "paths"
    |> member "/pets"
    |> member "post"
    |> member "requestBody"
    |> member "content"
  in
  assert (
    Poly.equal
      (content |> member Number.content_type |> member "schema" |> member "type")
      (`String "integer"));
  assert (
    Poly.equal
      (content |> member "application/json" |> member "schema" |> member "$ref")
      (`String "#/components/schemas/Pet"))
;;

let%test_unit "negotiation precedes even the first partial application of a handler" =
  let calls = ref 0 in
  let route =
    get / "pets" /: arg "id" (Parameter.int ()) /! arg "name" (Parameter.string ())
    |> header (Header.required "X-Revision" (Header.int ()))
    |> documented
    |> accepts Request.empty
    |> returns (case `OK output)
    ==> fun id ->
    Int.incr calls;
    fun name revision ok () () ->
      respond ok { Pet.name = Printf.sprintf "%d-%s-%d" id name revision }
  in
  let app = Compiled.app (build route) in
  let call accept revision =
    B.Client.call
      app
      ~headers:[ "Accept", accept; "X-Revision", revision ]
      `GET
      "/pets/7?name=Milo"
  in
  assert (Wire.status (call "image/png" "2") = 406);
  assert (!calls = 0);
  assert (Wire.status (call "image/png" "bad") = 400);
  assert (!calls = 0);
  let accepted = call "text/csv" "2" in
  assert (Wire.status accepted = 200);
  assert (String.equal (Wire.body accepted) "7-Milo-2");
  assert (!calls = 1)
;;

let%test_unit "guard, parameters and Accept precede lazy, bounded decoding" =
  let reads = ref 0
  and handlers = ref 0
  and parses = ref 0
  and writes = ref 0 in
  let module Counting = struct
    include B

    let body_to_string ~max_bytes req =
      Int.incr reads;
      B.body_to_string ~max_bytes req
    ;;
  end
  in
  let module Codec = struct
    include Xml

    let decode raw =
      Int.incr parses;
      Xml.decode raw
    ;;

    let encode value =
      Int.incr writes;
      Xml.encode value
    ;;
  end
  in
  let module Api = Make (Counting) in
  let open Api in
  let guard =
    Guard.v
      ~status:`Forbidden
      ~response:(Response.text ())
      ~check:(fun req ->
        if Option.is_some (B.header req "deny") then
          Error "denied"
        else
          Ok ())
      ()
  in
  let route =
    post / "pets" /! arg "id" (Parameter.int ())
    |> documented
    |> accepts
         (Request.one_of
            ~max_body_bytes:32
            (Decoder.json (module Pet))
            [ Decoder.custom (module Codec) ])
    |> returns
         (case
            `OK
            (Response.negotiate ~default:json [ Encoder.custom (module Codec) ]
             |> Response.with_header (Header.required "X-Id" (Header.int ())))
          <|> case `Not_found (Response.text ()))
    ==> fun id ok missing () body ->
    Int.incr handlers;
    if id = 0 then
      respond missing "missing"
    else (
      let result = Request_body.read body in
      assert (phys_equal result (Request_body.read body));
      match result with
      | Error e -> Request_body.reject e
      | Ok pet -> respond ok (id, pet))
  in
  let compiled =
    compile_exn ~max_body_bytes:16 [ Group.make_with_context ~context:guard [ route ] ]
  in
  let call ?(extra = []) ?(id = "1") ?(body = "<pet>Milo</pet>") accept status =
    let r =
      B.Client.call
        (Compiled.app compiled)
        ~headers:(("Accept", accept) :: extra)
        ~body
        `POST
        ("/pets?id=" ^ id)
    in
    assert (Wire.status r = status);
    check_header r "vary" "Accept";
    Wire.body r
  in
  let xml = [ "content-type", "application/xml" ] in
  let bad = "image/png" in
  assert (String.equal (call ~extra:[ "deny", "true" ] ~id:"bad" bad 403) "denied");
  ignore (call ~id:"bad" bad 400 : string);
  ignore (call bad 406 : string);
  assert (!handlers = 0 && !reads = 0);
  assert (String.equal (call ~id:"0" "application/xml" 404) "missing");
  ignore (call "*/*" 415 : string);
  assert (!handlers = 2 && !reads = 0);
  ignore (call ~extra:xml ~body:(String.make 17 'x') "*/*" 413 : string);
  assert (!reads = 1 && !parses = 0);
  let code body =
    Yojson.Safe.from_string body |> member "code" |> Yojson.Safe.Util.to_string
  in
  let error = call ~extra:xml ~body:{|{"name":"Milo"}|} "*/*" 400 in
  assert (String.equal (code error) "invalid_body");
  assert (not (String.is_substring error ~substring:"private"));
  assert (!reads = 2 && !parses = 1);
  let error = call ~extra:[ "content-type", "application/json" ] ~body:"{" "*/*" 400 in
  assert (String.equal (code error) "invalid_json");
  assert (String.equal (call ~extra:xml "*/*" 200) {|{"name":"Milo"}|});
  assert (!writes = 0);
  let r =
    B.Client.call
      (Compiled.app compiled)
      ~headers:(("Accept", "application/xml") :: xml)
      ~body:"<pet>Milo</pet>"
      `POST
      "/pets?id=7"
  in
  check_header r "x-id" "7";
  check_header r "content-type" "application/xml";
  check_header r "vary" "Accept";
  assert (String.equal (Wire.body r) "<pet>Milo</pet>");
  assert (!reads = 5 && !parses = 3 && !writes = 1)
;;

let policy response map =
  Decode_error_response.by_status
    ~bad_request:(Decode_error_response.case ~response ~map)
    ~request_entity_too_large:Decode_error_response.default_case
    ~unsupported_media_type:Decode_error_response.default_case
;;

let%test_unit "custom failures use the selected error policy, 406 stays independent" =
  let decode_error =
    policy (Response.text ()) (function
      | Decode_error.Invalid_body _ -> "bad custom payload"
      | _ -> failwith "Unexpected error")
  in
  let compiled = compile_exn ~decode_error [ group [ echo input output ] ] in
  let wire = send ~content_type:"application/xml" compiled in
  assert (Wire.status wire = 400);
  assert (String.equal (Wire.body wire) "bad custom payload");
  check_header wire "vary" "Accept";
  let rejected = send ~headers:[ "accept", "" ] compiled in
  assert (Wire.status rejected = 406);
  check_header rejected "content-type" "application/json"
;;

let expect_error ?(context = Context.return ()) ?decode_error routes predicate =
  match compile ?decode_error [ group ~context routes ] with
  | Ok _ -> failwith "Invalid declaration accepted"
  | Error errors ->
    if not (List.exists errors ~f:predicate) then
      failwith (List.map errors ~f:Compile_error.to_string |> String.concat ~sep:", ")
;;

let invalid_negotiation = function
  | Compile_error.Invalid_negotiation _ -> true
  | _ -> false
;;

let%test_unit "compile rejects duplicate or malformed representations" =
  let xml = Decoder.custom (module Xml) in
  let invalid = function
    | Compile_error.Invalid_content_type _ -> true
    | _ -> false
  in
  expect_error [ echo (Request.one_of xml [ xml ]) output ] invalid;
  let module Other = struct
    include Xml

    let content_type = "APPLICATION/JSON"
  end
  in
  expect_error
    [ echo
        (Request.one_of (Decoder.json (module Pet)) [ Decoder.custom (module Other) ])
        output
    ]
    invalid;
  let invalid_output alternate =
    expect_error [ echo input (Response.negotiate ~default:json [ alternate ]) ] invalid
  in
  invalid_output (Encoder.custom (module Other));
  invalid_output (Encoder.json ~content_type:"text/plain" (module Pet));
  invalid_output (Encoder.binary ~content_type:"application/*" ~encode:Xml.encode ());
  let module Bad = struct
    include Xml

    let content_type = "text/xml; charset=utf-8"
  end
  in
  expect_error [ echo (Request.custom (module Bad)) output ] invalid;
  expect_error [ echo input (Response.custom (module Bad)) ] invalid;
  expect_error
    [ echo (Request.one_of xml [ Decoder.json ~media_types:[] (module Pet) ]) output ]
    (function
      | Compile_error.Invalid_json_media_types _ -> true
      | _ -> false)
;;

let%test_unit "negotiation is restricted to a single successful explicit case" =
  let extra status =
    post / "pets"
    |> documented
    |> accepts input
    |> returns (case `OK output <|> case status (Response.empty ()))
    ==> fun _ other () _ -> respond other ()
  in
  List.iter [ `No_content; `Not_acceptable ] ~f:(fun status ->
    expect_error [ extra status ] invalid_negotiation);
  let error =
    get / "error"
    |> documented
    |> accepts Request.empty
    |> returns (case `Bad_request output)
    ==> fun bad () () -> respond bad { Pet.name = "Milo" }
  in
  expect_error [ error ] invalid_negotiation;
  let guard status response = Guard.v ~status ~response ~check:(fun _ -> Ok ()) () in
  let route = echo input output in
  expect_error
    ~context:(guard `Not_acceptable (Response.empty ()))
    [ route ]
    invalid_negotiation;
  expect_error ~context:(guard `Forbidden output) [ route ] invalid_negotiation;
  expect_error
    ~decode_error:(policy output (fun _ -> { Pet.name = "Milo" }))
    [ echo input (Response.custom (module Xml)) ]
    invalid_negotiation;
  let vary = Header.optional "vArY" (Header.string ()) in
  let context = guard `Forbidden (Response.empty () |> Response.with_header vary) in
  expect_error ~context [ route ] (function
    | Compile_error.Reserved_response_header _ -> true
    | _ -> false)
;;

let%test_unit "body selectors require a fixed Yojson response, even for JSON media types" =
  let module Other = struct
    include Xml

    let content_type = "application/json"
    let encode pet = Pet.to_yojson pet |> Yojson.Safe.to_string
  end
  in
  let id = arg_with_encoder ~to_string:Fn.id "id" (Parameter.string ()) in
  let operation = Operation.v ~operation_id:"byName" () in
  let target =
    get / "target" /: id
    |> documented ~operation
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun _ ok () () -> respond ok ()
  in
  let relation =
    Relation.v
      ~name:"self"
      ~target:operation
      [ Relation.parameter
          ~target:(Relation.Param.path id)
          (Relation.Source.response_body (Pet.t_field_name ()))
      ]
  in
  let link =
    Openapi.Link.v
      ~operation_id:"byName"
      ~parameters:[ "path.id", Openapi.Link.Response_body [ "name" ] ]
      ()
  in
  List.iter
    [ output; Response.custom (module Other) ]
    ~f:(fun response ->
      List.iter
        [ Response.with_relation relation response
        ; Response.with_link ~name:"self" link response
        ]
        ~f:(fun response ->
          expect_error
            [ echo input response; target ]
            (function
              | Compile_error.Invalid_response_link _ -> true
              | _ -> false)))
;;

let%test_unit "fixed responses ignore Accept with either old or multi-format input" =
  List.iter
    [ Request.json (module Pet); input ]
    ~f:(fun request ->
      let compiled = build (echo request (Response.json (module Pet))) in
      let r = send ~headers:[ "Accept", "*/*;q=0" ] compiled in
      assert (Wire.status r = 200);
      assert (String.equal (Wire.body r) {|{"name":"Milo"}|});
      assert (Option.is_none (Wire.header r "vary"));
      let doc = Compiled.openapi compiled in
      let responses = responses doc in
      assert (Poly.equal (member "406" responses) `Null);
      let success =
        member "200" responses |> Contract_test_support.resolve_response_exn doc
      in
      assert (Poly.equal (member "headers" success) `Null))
;;

let%test_unit "alternative codecs cannot reuse an incompatible schema name" =
  let module Other = struct
    type t = string

    let content_type = "text/x-pet"
    let schema = Json_schema.with_openapi ~schema_name:"Pet" (Json_schema.string ())
    let decode = Result.return
  end
  in
  let other =
    Decoder.custom (module Other) |> Decoder.map ~f:(fun name -> { Pet.name })
  in
  let request = Request.one_of (Decoder.json (module Pet)) [ other ] in
  expect_error
    [ echo request output ]
    (function
      | Compile_error.Conflicting_schema "Pet" -> true
      | _ -> false)
;;
