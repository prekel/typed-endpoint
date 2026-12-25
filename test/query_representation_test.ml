open! Base
open Typed_endpoint
module B = Typed_endpoint_testing
module E = Make (B)
open E

let group routes = Group.make_with_context ~context:(Context.return ()) routes
let keys = [ "red"; "blue" ]

let color_schema =
  Json_schema.dictionary ~values:(Json_schema.string ())
  |> Json_schema.with_dictionary_constraints
       ~property_names:(Json_schema.string ~enum:keys ())
;;

let colors encoding =
  Query.object_ ~encoding ~schema:color_schema ~of_fields:(fun fields -> Ok fields) ()
;;

let palette path encoding =
  get / path /? query_arg "palette" (colors encoding)
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.text ()))
  ==> fun fields ok () () ->
  respond
    ok
    (match fields with
     | None -> "absent"
     | Some fields ->
       List.map fields ~f:(fun (k, v) -> k ^ "=" ^ v) |> String.concat ~sep:"|")
;;

module Names = struct
  type t = string list [@@deriving yojson, jsonschema]
end

let names =
  get / "names" /! json_arg "selected" (module Names)
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.text ()))
  ==> fun names ok () () -> respond ok (String.concat names ~sep:"|")
;;

let compiled =
  compile_exn
    [ group
        [ palette "pairs" `Form
        ; palette "members" (`Exploded keys)
        ; palette "nested" (`Deep_object keys)
        ; names
        ]
    ]
;;

let call target = B.Client.call (Compiled.app compiled) `GET target

let%test_unit "query object styles decode scalar fields and distinguish absence" =
  List.iter
    [ "/pairs?palette=red,light,blue,dark"
    ; "/members?blue=dark&red=light"
    ; "/nested?palette%5Bred%5D=light&palette%5Bblue%5D=dark"
    ]
    ~f:(fun target ->
      let response = call target in
      assert (B.Response.status response = 200);
      assert (String.equal (B.Response.body response) "red=light|blue=dark"));
  assert (String.equal (B.Response.body (call "/nested?red=x")) "absent");
  assert (String.equal (B.Response.body (call "/members?blue=")) "blue=");
  assert (String.equal (B.Response.body (call "/members?red=a%2Cb")) "red=a,b")
;;

let%test_unit "object parameters reject duplicate fields and odd pair counts" =
  List.iter
    [ "/pairs?palette=red,light,blue"
    ; "/pairs?palette=red,a,red,b"
    ; "/pairs?palette=red,a&palette=blue,b"
    ; "/members?red=x&red=y"
    ; "/nested?palette%5Bred%5D=x&palette%5Bred%5D=y"
    ]
    ~f:(fun target -> assert (B.Response.status (call target) = 400))
;;

let%test_unit "a JSON query array occupies one occurrence and decodes once" =
  let response = call "/names?selected=%5B%22A%2CB%22%2C%22C%22%5D" in
  assert (String.equal (B.Response.body response) "A,B|C");
  List.iter
    [ "/names"
    ; "/names?selected=%5B"
    ; "/names?selected=1"
    ; "/names?selected=[]&selected=[]"
    ]
    ~f:(fun target -> assert (B.Response.status (call target) = 400))
;;

let parameter doc endpoint =
  Yojson.Safe.Util.(
    doc
    |> member "paths"
    |> member endpoint
    |> member "get"
    |> member "parameters"
    |> index 0)
;;

let%test_unit "JSON query content excludes schema and style in each export" =
  List.iter [ Openapi.Spec_version.V3_0_3; V3_1_0; V3_2_1 ] ~f:(fun spec_version ->
    let compiled = compile_exn [ group [ names ] ] in
    match Compiled.export_openapi ~spec_version compiled with
    | Error _ -> assert false
    | Ok doc ->
      let p = parameter doc "/names" in
      let open Yojson.Safe.Util in
      List.iter [ "schema"; "style"; "explode" ] ~f:(fun key ->
        assert (Yojson.Safe.equal (member key p) `Null));
      assert (
        not
          (Yojson.Safe.equal
             (p |> member "content" |> member "application/json" |> member "schema")
             `Null)))
;;

let%test_unit "object styles are documented using schema and explode" =
  let doc = Compiled.openapi compiled in
  List.iter
    [ "/pairs", "form", false; "/members", "form", true; "/nested", "deepObject", true ]
    ~f:(fun (path, style, explode) ->
      let p = parameter doc path in
      let open Yojson.Safe.Util in
      assert (String.equal (p |> member "style" |> to_string) style);
      assert (Bool.equal (p |> member "explode" |> to_bool) explode);
      assert (Yojson.Safe.equal (member "schema" p) (Json_schema.to_yojson color_schema)))
;;

let%test_unit "compile detects ambiguous wire keys across query arguments" =
  List.iter
    [ `Exploded keys, "blue"; `Deep_object keys, "palette[blue]" ]
    ~f:(fun (encoding, key) ->
      let route =
        get
        / "overlap"
        /! query_arg "palette" (colors encoding)
        /? arg key (Parameter.string ())
        |> documented
        |> accepts Request.empty
        |> returns (case `OK (Response.empty ()))
        ==> fun _ _ ok () () -> respond ok ()
      in
      match compile [ group [ route ] ] with
      | Ok _ -> assert false
      | Error errors ->
        assert (
          List.exists errors ~f:(function
            | Compile_error.Duplicate_parameter { kind = `Query; _ } -> true
            | _ -> false)))
;;

let%test_unit "relations render the destination's object encoding" =
  let source = query_arg "palette" (colors `Form) in
  let target = query_arg "paint" (colors (`Deep_object keys)) in
  let operation = Operation.v ~operation_id:"paint" () in
  let relation =
    Relation.v
      ~name:"paint"
      ~target:operation
      [ Relation.parameter
          ~target:(Relation.Param.query target)
          (Relation.Source.request (Relation.Param.query source))
      ]
  in
  let start =
    get / "start" /! source
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.text () |> Response.with_relation relation))
    ==> fun _ ok scope () ->
    match Relation.href scope ~case:ok relation with
    | Error _ -> assert false
    | Ok href -> respond ok href
  in
  let finish =
    get / "finish" /! target
    |> documented ~operation
    |> accepts Request.empty
    |> returns (case `OK (Response.text ()))
    ==> fun fields ok _ () ->
    respond ok (List.Assoc.find_exn fields "red" ~equal:String.equal)
  in
  let app =
    compile_exn [ Group.make_with_context ~context:Relation.context [ start; finish ] ]
    |> Compiled.app
  in
  let href = B.Client.call app `GET "/start?palette=red,a%26b" |> B.Response.body in
  assert (String.equal href "/finish?paint%5Bred%5D=a%26b");
  assert (String.equal (B.Client.call app `GET href |> B.Response.body) "a&b")
;;

let%test_unit "Href encodes JSON arrays as single path and query values" =
  let uri () =
    get / "compare" /: json_arg "first" (module Names) /! json_arg "second" (module Names)
  in
  let route =
    uri ()
    |> documented
    |> accepts Request.empty
    |> returns (case `OK (Response.empty ()))
    ==> fun first second ok () () ->
    assert (List.equal String.equal first [ "a,b"; "c" ]);
    assert (List.equal String.equal second [ "x&y"; "+" ]);
    respond ok ()
  in
  let href =
    Href.of_uri (uri ()) [ "a,b"; "c" ] [ "x&y"; "+" ] |> Result.ok |> Option.value_exn
  in
  let app = compile_exn [ group [ route ] ] |> Compiled.app in
  assert (B.Response.status (B.Client.call app `GET href) = 200)
;;
