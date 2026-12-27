(** Internal export of DTO schemas for json-schema-to-typescript. *)

open! Base

(** Converts a root schema for json-schema-to-typescript. Bundles local
    resources into [definitions] and lowers tuple keywords at recognized
    schema positions. Returns a diagnostic for unresolved references or
    resource scopes that the conversion cannot preserve. *)
val schema
  :  ?name:string
  -> named:string list
  -> Yojson.Safe.t
  -> (Yojson.Safe.t, string) Result.t
