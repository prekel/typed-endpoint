open! Base
module Diagnostic = Model.Diagnostic
module Config = Model.Config
module Source = Model.Source
module Generated_file = Model.Generated_file
module Selection = Model.Selection

let generate = Generator.generate
let generate_sources = Generator.generate_sources
let validate = Generator.validate
let validate_sources = Generator.validate_sources

let extensions json =
  List.filter (Model.fields json) ~f:(fun (k, _) -> String.is_prefix k ~prefix:"x-")
;;

let extension json ~name = List.Assoc.find (extensions json) name ~equal:String.equal

module Operation = struct
  type t = Model.operation

  let name (t : t) = t.name
  let operation_id (t : t) = t.operation_id
  let meth (t : t) = t.meth
  let path (t : t) = t.path
  let group (t : t) = t.group
  let source (t : t) = t.source
  let pointer (t : t) = t.pointer
  let extensions (t : t) = extensions t.metadata
  let extension (t : t) = extension t.metadata
end

module Schema = struct
  type t = Model.schema_use

  let name (t : t) = t.dto.name
  let identity (t : t) = t.dto.id
  let source (t : t) = t.source_name
  let pointer (t : t) = t.at
  let origin (t : t) = t.origin
  let json (t : t) = t.json
  let resolved (t : t) = t.resolved
  let extensions t = extensions (json t)
  let extension t = extension (json t)
end

module Contract = struct
  type t = Model.contract

  let parse ?selection ?config ?on_warning sources =
    Generator.run ~collect:true ?selection ?config ?on_warning sources
  ;;

  let schemas (t : t) = t.schemas
  let operations (t : t) = t.operations
end

let generate_contract = Generator.generate_contract

module Generator = struct
  module type S = sig
    val generate : Contract.t -> (Generated_file.t list, Diagnostic.t list) Result.t
  end

  let run generators contract =
    let paths = Hash_set.create (module String) in
    let check (file : Generated_file.t) =
      let path = file.path in
      if
        String.exists path ~f:(String.mem "\\:\000")
        || List.exists (String.split path ~on:'/') ~f:(function
          | "" | "." | ".." -> true
          | _ -> false)
      then
        Error
          [ { Diagnostic.path
            ; code = "file"
            ; message = "expected a relative output path"
            }
          ]
      else if Hash_set.strict_add paths path |> Or_error.is_error then
        Error [ { Diagnostic.path; code = "file"; message = "duplicate output path" } ]
      else
        Ok file
    in
    let open Result.Let_syntax in
    let%map files =
      Result.all
        (List.map generators ~f:(fun (module G : S) ->
           let%bind files = G.generate contract in
           Result.all (List.map files ~f:check)))
    in
    List.concat files
  ;;
end

module Server_codegen = struct
  let generate = generate_contract
end
