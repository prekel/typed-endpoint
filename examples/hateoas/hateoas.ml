open! Base
open Typed_endpoint
module Http = Typed_endpoint_testing
module Routes = Make (Http)
open Routes

module Link = struct
  type t = { href : string [@jsonschema.format `Uri_reference] }
  [@@deriving to_yojson, jsonschema]
end

module Project = struct
  module Links = struct
    type t = { tasks : Link.t } [@@deriving to_yojson, jsonschema]
  end

  type t =
    { id : int
    ; links : Links.t [@key "_links"]
    }
  [@@deriving to_yojson, jsonschema]
end

module Tasks = struct
  module Links = struct
    type t = { project : Link.t } [@@deriving to_yojson, jsonschema]
  end

  type t =
    { items : string list
    ; links : Links.t [@key "_links"]
    }
  [@@deriving to_yojson, jsonschema]
end

let prefix = [ "api" ]
let project_id = arg "projectId" (Parameter.int ())
let project_id_ref = Relation.Param.path project_id
let get_project_operation = Operation.v ~operation_id:"getProject" ()
let list_tasks_operation = Operation.v ~operation_id:"listTasks" ()
let project () = get / "projects" /: project_id
let tasks () = project () / "tasks"

let link = function
  | Ok href -> { Link.href }
  | Error _ -> failwith "Invalid project link"
;;

let tasks_link =
  Relation.v
    ~name:"tasks"
    ~target:list_tasks_operation
    [ Relation.parameter ~target:project_id_ref (Relation.Source.request project_id_ref) ]
;;

let project_link =
  Relation.v
    ~name:"project"
    ~target:get_project_operation
    [ Relation.parameter ~target:project_id_ref (Relation.Source.request project_id_ref) ]
;;

let get_project =
  project ()
  |> documented ~operation:get_project_operation
  |> accepts Request.empty
  |> returns
       (case `OK (Response.json (module Project) |> Response.with_relation tasks_link))
  ==> fun id ok scope () ->
  let tasks = Relation.href scope ~case:ok tasks_link |> link in
  respond ok { Project.id; links = { tasks } }
;;

let list_tasks =
  tasks ()
  |> documented ~operation:list_tasks_operation
  |> accepts Request.empty
  |> returns
       (case `OK (Response.json (module Tasks) |> Response.with_relation project_link))
  ==> fun _id ok scope () ->
  let project = Relation.href scope ~case:ok project_link |> link in
  respond ok { Tasks.items = [ "Read the project brief" ]; links = { project } }
;;

let () =
  let compiled =
    compile_exn
      [ Group.make_with_context
          ~prefix
          ~context:Relation.context
          [ get_project; list_tasks ]
      ]
  in
  if Array.exists Stdlib.Sys.argv ~f:(String.equal "--openapi") then
    Stdlib.print_endline (Compiled.openapi compiled |> Yojson.Safe.pretty_to_string)
  else (
    let fetch target =
      let response = Http.Client.call (Compiled.app compiled) `GET target in
      if Http.Response.status response <> 200 then
        failwith ("Could not fetch " ^ target);
      Stdlib.print_endline (Http.Response.body response);
      match Http.Response.json response with
      | Ok json -> json
      | Error error -> failwith error
    in
    let follow relation json =
      let open Yojson.Safe.Util in
      json |> member "_links" |> member relation |> member "href" |> to_string |> fetch
    in
    let project = fetch "/api/projects/7" in
    let tasks = follow "tasks" project in
    let parent = follow "project" tasks in
    assert (Yojson.Safe.equal project parent))
;;
