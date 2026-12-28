# typed-endpoint

`typed-endpoint` — типизированный DSL для HTTP API на OCaml. Одна декларация
задаёт runtime-маршрут, декодирование входных данных, допустимые ответы и
OpenAPI 3.1.

Проект разделён на независимые пакеты:

- `typed-endpoint` — framework-agnostic ядро;
- `typed-endpoint-ppx` — typed JSON Schema deriver с wire-аннотациями Yojson;
- `typed-endpoint-openapi` — генерация DTO и сервера из OpenAPI 3.0.3/3.1.2/3.2.1, общие типы для нескольких контрактов и [пакетная генерация](doc/openapi_first.md#пакет-независимых-контрактов).
- `typed-endpoint-mapper` и `typed-endpoint-mapper-ppx` — [deriving для рукописных DTO и внешние преобразования для generated DTO](doc/mapping.md);
- `typed-endpoint-testing` — прямой in-memory backend для тестов без сервера;
- `typed-endpoint-opium` — интеграция с Opium >= 0.17.1 и < 0.19.0;
- `typed-endpoint-cohttp-lwt` — нативная интеграция с Cohttp/Lwt без зависимости от Unix;
- `typed-endpoint-dream` — интеграция с Dream 1.0.0~alpha8, 1.0.1 и 2.0.0;
- `typed-endpoint-eio` — direct-style интеграция с cohttp-eio 6.3.

Deriver `typed-endpoint-ppx` перенесён и адаптирован на основе
[ahrefs/ppx_deriving_jsonschema](https://github.com/ahrefs/ppx_deriving_jsonschema).

`jsonschema` требует в той же группе объявления типов хотя бы один дерайвер
`ppx_deriving_yojson`: `yojson`, `to_yojson` или `of_yojson`. Порядок дерайверов
не важен. Для самостоятельной схемы или собственного codec явно укажите
`no_yojson = true`:

```ocaml
type t = { value : int } [@@deriving yojson, jsonschema]
type schema_only = string [@@deriving jsonschema { no_yojson = true }]
```

При миграции добавьте codec-дерайвер либо замените одиночный `jsonschema` на
`jsonschema { no_yojson = true }`. Написанные вручную функции `to_yojson` и
`of_yojson` не заменяют дерайвер для этой проверки. `no_yojson` по умолчанию
равен `false`; значение `true` отключает только требование наличия дерайвера,
сохраняя проверки согласованности с присутствующим Yojson-декодером.
Правило одинаково для `.ml` и `.mli`.

С версии 0.6.2 `jsonschema` по умолчанию именует схемы и добавляет имя
модуля файла (`named = true`, `qualified = true`). Например, в `catalog.ml`
достаточно обычного объявления DTO.

```ocaml
type status = Pending | Running | Done
[@@deriving yojson, jsonschema]

type item = { id : int; status : status }
[@@deriving yojson, jsonschema]
```

`Json_schema.schema_name item_jsonschema` возвращает `Some "CatalogItem"`.
В `Json_schema.to_yojson item_jsonschema` поле `status` содержит
`{"$ref":"#/$defs/CatalogStatus"}`. Определение `CatalogStatus` находится
в корневом `$defs`. Кодек Yojson по-прежнему передаёт `Pending` как `["Pending"]`.

| Настройки в `catalog.ml` | Имена схем |
| --- | --- |
| `jsonschema` | `CatalogItem`, `CatalogStatus` |
| `jsonschema { qualified = false }` на обоих типах | `Item`, `Status` |
| `jsonschema { named = false }` на обоих типах | Анонимные схемы, поле встроено в запись |

Чтобы сохранить публичное имя при переименовании файла, задайте
`[@@jsonschema.schema_name "OrderState"]` на типе. Правила для вложенных
модулей и конфликтов описаны в [руководстве](doc/quickstart.md#имена-схем).

Ручной схеме можно дать имя без PPX. Например, если кодек перечисления
использует функцию `to_string`, сохраните его строковое представление
и задайте имя для ссылок, OpenAPI и TypeScript одним вызовом.

```ocaml
let t_jsonschema =
  Json_schema.string ~enum:[ "Pending"; "Done" ] ()
  |> Json_schema.contramap ~f:to_string
  |> Json_schema.named "StatusT"
```

`jsonschema` всегда генерирует значение `<type>_jsonschema`, в том числе для
типов с анонимными (`_`) и именованными (`'a`) параметрами. Например,
`type 'a t = { value : 'a } [@@deriving yojson, jsonschema]` даёт
`t_jsonschema : 'a t Json_schema.t` без аргументов схемы. Поле `value`
описывается как произвольный JSON (`true`); `'a list` сохраняет структуру
массива с произвольными элементами. Подстановка `int t` не уточняет схему
`value` до `integer`. Для точной схемы конкретного DTO используйте тип
с конкретными полями или задайте схему вручную. Ручные схемы параметризованных
типов тоже должны экспортировать `<type>_jsonschema` как значение.

PPX-схемы записей, включая inline records вариантов и DTO только с `to_yojson`,
по умолчанию запрещают дополнительные поля (`additionalProperties: false`).
Если вместе с `jsonschema` выводится Yojson-декодер (`yojson` или `of_yojson`),
политика `additionalProperties` берётся из его `strict`, включая значение по
умолчанию Yojson (`true`). Поэтому `yojson { strict = false }` разрешает
дополнительные поля и в схеме. Настройка `jsonschema { strict = ... }`
используется самостоятельно, когда Yojson-декодер не выводится, и по умолчанию
равна `true`. При наличии декодера явные настройки схемы должны совпадать с ним:
противоречащие `strict` и `allow/disallow_extra_fields` отклоняются. Без декодера локальные
`allow/disallow_extra_fields` переопределяют `jsonschema.strict`.

Аннотации `key`, `name`, `default` и `encoding` общие для Yojson и схемы;
поддерживаются также имена `yojson.*` и `deriving.yojson.*`. `default` на поле
или его типе делает поле необязательным. Для `int64` и `nativeint` аннотация
``[@encoding `string]`` задаёт строку в JSON и строковое значение `default`;
``[@encoding `number]`` сохраняет числовое представление.

Аннотации `jsonschema.key`, `jsonschema.name`, `jsonschema.default` и
`jsonschema.option` удалены. Используйте соответственно `[@key ...]`,
`[@name ...]`, `[@default ...]` и `[@default None]`. Числовые ограничения
`jsonschema.minimum`/`maximum` несовместимы со строковым кодированием числа.

`[@jsonschema.*]` задают декларативные ограничения: они не добавляют
runtime-валидацию в Yojson-декодер. Проверки в codec и обработчике остаются
ответственностью приложения. Границы гарантий и тесты описаны в
[проверке соответствия контракту](doc/contract_conformance.md).

Форматы задаются типизированными вариантами:

```ocaml
type t =
  { created_at : string [@jsonschema.format `Date_time]
  ; identifier : string [@jsonschema.format (`Custom "my-format")]
  ; count : int [@jsonschema.attrs { format = `Int32; minimum = 0 }]
  ; amount : float option [@jsonschema.format `Double]
  }
[@@deriving yojson, jsonschema]
```

Категория формата проверяется по JSON-типу; `Custom` принимает непустой
строковый литерал. Старый синтаксис `jsonschema.format "date-time"` удалён.
Повторное указание keyword на одном узле, в том числе через `jsonschema.attrs`,
считается ошибкой. Аннотации внешнего узла могут переопределять вложенные.
Варианты всегда используют массивы Yojson: `["Empty"]`, `["Value", 1]`.
Настройки `compact_variants`, `polymorphic_variant_tuple` и строковый
`jsonschema.ref` удалены; для custom scalar определяйте `<type>_jsonschema`.
Мосты `ppx_schema`, `to_ppx` и `Unsafe.of_ppx` удалены; внешние JSON-схемы
импортируются через `Json_schema.Unsafe.of_yojson`.

## Ручные JSON Schema

Для параметров, коллекций, словарей и JSON без подходящего DTO-типа используйте
`Json_schema`. Конструкторы возвращают схему напрямую, без суффикса `_exn`;
ошибочная декларация поднимает `Json_schema.Invalid_schema` с причиной ошибки.
Принтер исключения регистрируется при инициализации модуля: `Printexc` и
`Base.Exn` выводят публичное имя исключения и диагностическое сообщение.
Исключения из пользовательского encoder распространяются без обёртки.
Ручной DSL поддерживает больше ограничений, чем PPX-аннотации;
список аннотаций выше этим расширением не меняется.

У строк доступны `pattern`, `min_length`, `max_length`, `content_encoding`,
формат, enum и default. Паттерн задаётся в синтаксисе ECMA-262 и сохраняется
без добавления `^`/`$` или проверки через OCaml regex-движок. `content_encoding`
только описывает представление, например `"base64"`, и не кодирует строку.
У `integer`, `int64` и `number` есть `exclusive_minimum`, `exclusive_maximum`
и положительный `multiple_of`; границы `int64` сохраняются без преобразования
в float. Значение default проверяется по границам, но не по кратности.

Если абстрактный `User_id.t` кодируется строкой через `User_id.to_string`,
связать схему с доменным типом можно так:

```ocaml
let user_id_jsonschema =
  Json_schema.contramap
    (Json_schema.string ~pattern:"^user-[a-z0-9]+$" ())
    ~f:User_id.to_string
```

`contramap` сохраняет схему и OpenAPI-метаданные. Функция представления задаёт
типовую связь и не вызывается при генерации схемы. Реальный codec должен
использовать такое же представление; mapper не создаёт encoder или decoder.

`array` и `list` поддерживают `prefix_items`, `items`, `unique_items`,
`contains`, `min_contains` и `max_contains`. Схема `items` проверяет только
хвост после префикса, а минимальную длину задаёт `min_items`. Для смешанных
JSON-элементов явно приведите схемы к `Yojson.Safe.t` через `as_json`:

```ocaml
let prefixed_json =
  Json_schema.list
    ~prefix_items:
      [ Json_schema.as_json (Json_schema.string ())
      ; Json_schema.as_json (Json_schema.integer ())
      ]
    ~items:(Json_schema.as_json (Json_schema.boolean ()))
    ~min_items:2
    ()
```

`Json_schema.never` вместо `items` запрещает хвост; `Json_schema.any` разрешает
любые JSON-значения. Границы совпадений требуют `contains`; по умолчанию
требуется хотя бы одно совпадение. `min_contains:0` явно разрешает их отсутствие.

`dictionary ~values` сохраняет общий тип значений. Дополнительные ограничения
задаются отдельно:

```ocaml
let counters =
  Json_schema.dictionary ~values:(Json_schema.integer ~minimum:0 ())
  |> Json_schema.with_dictionary_constraints
       ~property_names:(Json_schema.string ~pattern:"^[a-z]+$" ())
       ~pattern_properties:[ "^limited", Json_schema.integer ~maximum:100 () ]
       ~min_properties:1
```

Значения совпавших ключей проверяются и по исходной `values`, и по всем
совпавшим patterns. Доступны также `max_properties`, `dependent_required`
и `dependent_schemas`. Для неоднородных JSON-объектов есть `object_`
с `properties`, `required` и политикой `additional_properties`:
`Allow`, `Deny` или `Schema` для неперечисленных и не совпавших с patterns ключей.
Результат такого конструктора имеет тип `Yojson.Safe.t Json_schema.t`.

`all_of`, `any_of`, `one_of` объединяют непустые списки схем одного
OCaml-представления; для разных типов используйте `as_json`. `not_` возвращает
схему JSON, поскольку дополнение может принимать другие типы. `with_not`
ограничивает исходную схему с сохранением её типа. У `if_then_else` обе ветви
имеют общий тип. Локальные `$defs` без собственного `$id` поднимаются в корень
композиции, конфликты определений поднимают `Invalid_schema`, а отдельные ресурсы с
`$id` сохраняют область ссылок.

`with_enum ~encode` и `with_const ~encode` ограничивают целое значение,
включая массив или объект. Encoder должен совпадать с wire codec приложения.
Исходные ограничения сохраняются; соответствие литерала всей схеме не
проверяется. Не-JSON значения и дубликаты enum отклоняются. Порядок полей
объекта и запись одного числа как `1` или `1.0` не различают enum-значения.

Модификаторы `with_title`, `with_description`, `with_examples ~encode`,
`with_deprecated`, `with_read_only`, `with_write_only` задают JSON Schema
аннотации. `with_openapi` по-прежнему управляет именем компонента, HTTP-описанием
и tags отдельно; его явное описание имеет приоритет. Новые составные схемы
начинаются с пустых OpenAPI-метаданных, а модификаторы сохраняют исходные.

`with_discriminator ~property_name ?mapping` добавляет явную OpenAPI-аннотацию
к `allOf`, `anyOf` или `oneOf`. Объектные ветви, поле-дискриминатор и ссылки
задаёт приложение. Mapping сохраняется буквально, компоненты автоматически
не регистрируются. Существующее массивное представление Yojson variants
этой аннотацией не меняется.

## Экспорт DTO для TypeScript

Для `json-schema-to-typescript@16.0.0` используйте отдельный экспорт:

```ocaml
match Json_schema.to_yojson_for_typescript Payload.t_jsonschema with
| Ok schema -> Stdlib.print_endline (Yojson.Safe.pretty_to_string schema)
| Error message -> Stdlib.failwith message
```

Полученный JSON можно передать `json2ts`. Экспорт переводит кортежи в
`items: [...]`, объединяет локальные определения с учётом `$id` и сохраняет
рекурсию. Поэтому ADT `A | B` превращается в TypeScript `['A'] | ['B']`,
а варианты с payload сохраняют его тип. Обычные `to_yojson` и OpenAPI
продолжают использовать JSON Schema 2020-12.

Для `item_jsonschema` из примера выше передайте результат
`Json_schema.to_yojson_for_typescript` генератору как один документ.
Экспорт записывает имя корня в `title`, а зависимости — в `definitions`.
Из полученного файла можно импортировать оба типа.

```typescript
import type { CatalogItem, CatalogStatus } from './CatalogItem.js';

const status: CatalogStatus = ['Running'];
const item: CatalogItem = { id: 1, status };
```

Для генерации из полного OpenAPI используйте собственный обработчик
`components/schemas`. [Руководство по миграции импортов](doc/contract_conformance.md#typescript-типы-dto)
показывает, как сохранить локальные имена при переходе на общие компоненты.
Неизвестные генератору ограничения
могут не отражаться в TypeScript; runtime-проверки остаются задачей codec.
Неограниченный JSON, параметры `'a` и разрешённые дополнительные поля остаются
`unknown`, а не `any`. Неразрешимые ссылки, относительные `$id`, динамические
и anchor-ссылки, а также неоднозначные `unevaluatedItems` возвращают `Error`.
Внешние документы не загружаются.

Отдельные проверки реального генератора и TypeScript-компилятора:

```sh
npm ci --prefix test/typescript
make test-typescript
```

Версии npm-зависимостей закреплены lockfile. Эти зависимости нужны только
для `test-typescript`; обычный `make test` их не использует.

## Основные гарантии

- типы path/query/header становятся аргументами handler, а body передаётся
  как типизированный `Request_body.t` и читается по требованию;
- handler получает объявленные response capabilities позиционно; каждый из них
  типизирован HTTP-статусом и payload;
- для JSON, текста и бинарных данных `compile_exn ~max_body_bytes` задаёт
  общий лимит на тело каждого запроса. Маршрут может задать более строгий лимит.
  По умолчанию действует 1 МиБ. При чтении проверяется `Content-Type`, а ошибки
  через `Request_body.reject` получают статусы 400/413/415;
- именованные схемы попадают в `components/schemas`, конфликт имён отклоняется;
- компиляция отклоняет неоднозначные route-shape, повторные параметры и
  финальные status-коды вне 200–599; ответы 204/205/304 требуют пустого тела;
- `Guard` одновременно задаёт runtime-проверку и OpenAPI security requirement;
- route-aware interceptors получают типизированный `Route_info` с шаблоном
  пути, tags и security, но без application service locator;
- результат OpenAPI детерминирован.

## Минимальная декларация

```ocaml
open! Base
open Typed_endpoint

module Endpoint = Make (Typed_endpoint_testing)

open Endpoint

let route =
  get / "health"
  |> documented ~operation_id:"health"
  |> accepts Request.empty
  |> returns (case `OK (Response.text ~description:"Health status" ()))
  ==> fun ok () () -> respond ok "ok"

let compiled =
  compile_exn
    [ Group.make_with_context
        ~description:"Service"
        ~context:(Context.return ())
        [ route ]
    ]
```

`Compiled.app compiled` возвращает значение конкретного backend, а
`Compiled.openapi compiled` — тот же контракт в OpenAPI. Промежуточные типы
staged DSL не позволяют добавить path segment после query, переставить request
и responses или забыть одну из стадий. Например, маршрут с path-параметром:

```ocaml
let get_pet =
  get
  / "pet"
  /: arg "petId" (Parameter.int64 ~description:"Pet ID" ())
  |> documented ~operation_id:"getPetById"
  |> accepts Request.empty
  |> returns (case `OK (Response.text ~description:"Pet ID" ()))
  ==> fun pet_id ok () () -> respond ok (Int64.to_string pet_id)
```

`/?` добавляет optional query, `/!` — required query, `header` —
required или optional typed header, функция `case` связывает status с codec,
`<|>` соединяет альтернативные responses, а `respond case value` формирует
типизированный ответ. `==>` завершает маршрут для `Group.make_with_context`.
Handler получает path/query/header-параметры слева направо, затем response
capabilities в порядке `returns`, значение контекста группы и request body.
Если зависимости не нужны, передайте `Context.return ()`. Сырой request можно
получить через `Context.request`. Ошибки декодирования по умолчанию получают
безопасный JSON `{ "code": ..., "message": ... }`, который можно заменить на
уровне endpoint, группы или всей компиляции.

Для query-массивов используйте `/! query_arg` или `/? query_arg` с
`Query.csv`/`Query.repeated`:

```ocaml
let tags = Query.csv ~description:"Pet tags" (Parameter.string ~description:"Tag" ())

let find =
  get / "search" /! query_arg "tags" tags
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.text ~description:"Selected tags" ()))
  ==> fun tags ok () () -> respond ok (String.concat ~sep:"," tags)
```

CSV принимает `?tags=cat,dog`, repeated — `?tags=cat&tags=dog`.
OpenAPI выводит `style: form` и соответствующий `explode`. CSV не экранирует
запятую внутри элемента; для таких значений используйте repeated. `Query.v`
позволяет связать собственный decoder списка элементов с типизированной
схемой. Scalar query-codec с явной array-схемой отклоняется при компиляции.

Для JSON в одном сегменте пути или значении query используйте
`json_arg "selection" (module Selection)`. Для заголовков доступны
`Header.required_json` и `Header.optional_json`. Модуль должен реализовать
`Json_payload.S`. В OpenAPI эти параметры описываются через `content`.

`Query.object_` принимает декодер пар ключ-значение и типизированную схему.
Поддерживаются стили `form` и `deepObject`. Примеры форматов и команда
`typed-endpoint-openapi validate` описаны в [руководстве](doc/openapi_first.md).

Произвольные JSON-метаданные схемы добавляются через
`Json_schema.with_extension`. Например, строковый
query-параметр может документировать язык фильтрации конкретной сущности:

```ocaml
let pet_filter_domain =
  `Assoc
    [ "fields", `Assoc [ "name", `Assoc [ "type", `String "string" ] ]
    ; "operators", `List [ `String "eq"; `String "and" ]
    ]

let filter_schema =
  Json_schema.string ()
  |> Json_schema.with_extension ~name:"x-domain" ~value:pet_filter_domain

let filter_parameter =
  Parameter.v
    ~schema:filter_schema
    ~description:"Pet filter expression"
    ~of_string:(fun value -> Ok value)
    ()
```

При использовании `/! arg "filter" filter_parameter` OpenAPI содержит
`schema: { "type": "string", "x-domain": ... }`. Имя расширения должно
начинаться с `x-`, иметь непустой суффикс и не содержать пробельных символов.
Значение — произвольный JSON с конечными числами; повторное добавление того же
имени заменяет значение. При ошибке `with_extension` поднимает
`Json_schema.Invalid_schema`.
Расширение сохраняет тип и ограничения схемы; его содержимое, включая `$ref`,
передаётся в OpenAPI без интерпретации. Формат `x-domain` и проверку выражения
определяет приложение. PPX-аннотации для расширений не добавляются.

OpenAPI оптимизирован для чтения: именованные DTO переиспользуются через
`components.schemas`, а сами HTTP-ответы остаются внутри операций. Искусственные
response components с хешами не создаются. Анонимные примитивы и стандартные
коллекции остаются inline; элементы коллекций могут ссылаться на DTO.
Явные `schema_name` сохраняются и для scalar/collection codecs.
Компилятор собирает все именованные зависимости, включая транзитивные.
Даже если операция использует только `CatalogItem`, в `components.schemas`
попадёт и `CatalogStatus`. Поле получит ссылку `#/components/schemas/CatalogStatus`.
Одинаковые path-параметры всех операций пути поднимаются в Path Item.
Пустые `parameters` и `required`, пустые operation descriptions и description,
совпадающий с summary, опускаются. `default`, примеры, ограничения и области
ссылок сохраняются. У генератора один читаемый формат без режима Compact.

`description` необязателен у ответов, запросов, security schemes и групп
маршрутов. У `Response.text`, `Response.binary`, `Response.empty`, `Request.text`,
`Request.binary`, `Security.Scheme.*` и `Group.make*` он по умолчанию равен пустой строке.
Обязательное поле `description` в OpenAPI-ответе сохраняется даже для пустой строки.
Описание конкретного JSON-ответа можно переопределить без изменения DTO:

```ocaml
Response.json ~description:"Pet not found" (module Dto.Api_response)
```

Без `~description` используется описание DTO; явно заданная пустая строка
сохраняется. Для автоматических ошибок есть
`Decode_error_response.with_description`: функция от статуса возвращает
`Some text` для override или `None` для исходного описания. Подробнее —
[описания ответов](doc/production.md#описания-ответов).

Для любого объявленного тела запроса последний аргумент
handler — `Request_body.t`. Вызов `Request_body.read` возвращает `Result` в
эффекте backend; `Request_body.reject` применяет настроенный ответ при ошибке.
Тело и `Content-Type` проверяются только при первом чтении.

### Тип содержимого

Задавайте `~content_type` в декларации тела. Она определяет заголовок ответа
и ключ в OpenAPI. Например, для одного маршрута можно объявить HTML-страницу
на `200` и JSON с описанием ошибки на `404`.

```ocaml
|> returns
     (case `OK (Response.text ~content_type:"text/html" ())
      <|> case `Not_found (Response.json ~content_type:"application/problem+json" (module Problem)))
```

`Response.text` по умолчанию использует `text/plain` и добавляет
`charset=utf-8` в заголовок. Для текстового запроса подходит, например,
`Request.text ~content_type:"text/markdown" ()`. У `Response.json` допустимы
`application/json` (по умолчанию) и конкретные типы вида `application/subtype+json`.
Тип задаётся без параметров. Фиксированные ответы игнорируют `Accept`.

`Request.json` по умолчанию принимает только `application/json`. Для vendor
JSON перечислите конкретные типы через
`~media_types:[ "application/json"; "application/vnd.example+json" ]`:
runtime и OpenAPI используют один список и один codec. Суффиксный wildcard
`application/*+json` не поддерживается.

`Response.binary ()` возвращает байты из `string` без изменений. По умолчанию
`Content-Type` равен `application/octet-stream`. Для готового ZIP-архива
укажите `~content_type:"application/zip"`.

```ocaml
let download zip_bytes =
  get / "download"
  |> documented
  |> accepts Request.empty
  |> returns (case `OK (Response.binary ~content_type:"application/zip" ()))
  ==> fun ok () () -> respond ok zip_bytes
```

Для загрузки архива используйте `Request.binary ~content_type:"application/zip" ()`.
В обоих случаях OpenAPI публикует выбранный тип со схемой `type: string`,
`format: binary`. Тело целиком находится в памяти.

### Кодеки приложения и выбор формата

Для JSON в ядре есть Yojson. Для XML, YAML или JSON через Ezjsonm приложение
может передать собственный модуль. Например, пусть `Pet_xml` реализует
`Decoder.S` и `Encoder.S` для `Pet.t` с типом `application/xml`.

```ocaml
let pet_body =
  Request.one_of (Decoder.json (module Pet)) [ Decoder.custom (module Pet_xml) ]
;;

let pet_response =
  Response.negotiate
    ~default:(Encoder.json (module Pet))
    [ Encoder.custom (module Pet_xml) ]
;;
```

Передайте `pet_body` в `accepts`, а `pet_response` в ``case `OK pet_response``.
Обработчик читает и возвращает `Pet.t`. Входной формат определяет
`Content-Type`, выходной выбирается независимо по `Accept`. Для одного
пользовательского формата есть `Request.custom (module Pet_xml)` и
`Response.custom (module Pet_xml)`. Оба работают с исходными байтами.

У операции с `Response.negotiate` должен быть ровно один успешный статус
с телом. Без `Accept` используется `~default`. Если ни один формат не подходит,
ядро возвращает `406` до вызова обработчика. Все ответы операции получают
`Vary: Accept`. Сигнатуры кодеков и правила выбора описаны в
[ADR 0005](doc/adr/0005-response-content-negotiation.md).

### Контекст и подключение маршрутов

Если один guard или набор зависимостей используется несколькими маршрутами,
контекст один раз прикрепляется через `Group.make_with_context`. Его тип
остаётся связан с handler каждого маршрута.

Interceptors передаются в `compile ~interceptors`. Они запускаются после
совпадения маршрута и подходят для tracing, metrics и access log по стабильному
`Route_info.path_template`. Request ID, CORS, compression и transport timeout
остаются framework middleware вокруг `Compiled.app`; авторизация и
request-scoped значения выражаются через `Guard`/`Context`.

Opium использует отдельный шаг mount: `Compiled.app` возвращает immutable
коллекцию typed routes, а `Typed_endpoint_opium.mount routes app` один раз
добавляет маршруты и общий 405/`Allow` middleware в существующее приложение.
Так старые Opium endpoint можно заменять по одному без передачи server lifecycle
библиотеке. Пошаговый процесс с примерами описан в
[руководстве по миграции с Opium](doc/opium_migration.md).

Для сервера без HTTP-фреймворка используйте `typed-endpoint-cohttp-lwt`:
`Typed_endpoint_cohttp_lwt.callback routes` подключается к
`Cohttp_lwt_unix.Server.make`, а handlers и сервисы сохраняют эффект `Lwt.t`.
Запуск, TLS и middleware выбирает приложение. Пример сервера и переход с Opium
описаны в [руководстве Cohttp/Lwt](doc/cohttp_lwt.md).

## Установка из GitHub

Пакеты находятся в одном репозитории и требуют одинаковую версию.
Скрипт ниже устанавливает релиз `v0.6.2`, а если пакеты уже установлены —
обновляет их до этой версии, предварительно заменяя существующие pin.
Для установки всех пакетов нужен switch OCaml 5.1.1 или новее:

```bash
typed_endpoint_packages=(
  typed-endpoint
  typed-endpoint-ppx
  typed-endpoint-testing
  typed-endpoint-opium
  typed-endpoint-cohttp-lwt
  typed-endpoint-dream
  typed-endpoint-eio
  typed-endpoint-openapi
  typed-endpoint-mapper
  typed-endpoint-mapper-ppx
)
for package in "${typed_endpoint_packages[@]}"; do
  opam pin add -yn "$package" 'git+https://github.com/prekel/typed-endpoint.git#v0.6.2'
done
opam install "${typed_endpoint_packages[@]}"
```

Если нужны только некоторые пакеты, оставьте в списке их имена и зависимости
из этого репозитория. Для первого сервера ниже достаточно `typed-endpoint`,
`typed-endpoint-ppx` и `typed-endpoint-opium`; они поддерживают OCaml 4.14.1.
При установке адаптеров с `--with-test` добавьте `typed-endpoint-testing`.

`-n` откладывает установку до общего `opam install`, а `-y`
подтверждает замену существующего pin. Тег указывается после `#` в Git URL.
История версий доступна в [списке изменений](CHANGES.md).

## Первый сервер

Создайте каталог приложения:

```sh
mkdir hello_typed_endpoint
cd hello_typed_endpoint
```

Минимальный `dune-project`:

```lisp
(lang dune 3.14)
(name hello_typed_endpoint)
```

В `dune` добавьте executable:

```lisp
(executable
 (name main)
 (libraries base yojson typed-endpoint typed-endpoint-opium)
 (preprocess
  (pps ppx_let ppx_deriving_yojson typed-endpoint-ppx)))
```

`main.ml` объявляет маршрут и подключает скомпилированные routes к
Opium-приложению:

```ocaml
open! Base
open Typed_endpoint

module Endpoint = Make (Typed_endpoint_opium)
module Io = Endpoint.Io

open Io.Let_syntax
open Endpoint

module Greeting = struct
  type t = { name : string } [@@deriving yojson, jsonschema]
end

let route =
  post / "hello"
  |> documented ~operation_id:"sayHello"
  |> accepts (Request.json (module Greeting))
  |> returns
       (case `OK (Response.text ~description:"Greeting" ())
        <|> case `Unprocessable_entity (Response.text ~description:"Empty name" ()))
  ==> fun ok invalid () body ->
      let%bind result = Request_body.read body in
      match result with
      | Error error -> Request_body.reject error
      | Ok greeting when String.is_empty greeting.name ->
        respond invalid "name is required"
      | Ok greeting -> respond ok ("Hello, " ^ greeting.name)
;;

let routes =
  compile_exn
    [ Group.make_with_context
        ~description:"Hello"
        ~context:(Context.return ())
        [ route ]
    ]
  |> Compiled.app
;;

let () =
  Opium.App.empty
  |> Typed_endpoint_opium.mount routes
  |> Opium.App.port 8080
  |> Opium.App.run_command
;;
```

Запустите сервер:

```sh
dune exec ./main.exe
```

В другом терминале проверьте три варианта ответа:

```sh
curl -i -X POST http://127.0.0.1:8080/hello -H 'Content-Type: application/json' --data '{"name":"Ada"}'
curl -i -X POST http://127.0.0.1:8080/hello -H 'Content-Type: application/json' --data '{"name":""}'
curl -i -X POST http://127.0.0.1:8080/hello -H 'Content-Type: application/json' --data '{'
```

Первый запрос возвращает `200` и `Hello, Ada`, второй — объявленный `422`,
третий — автоматический JSON-ответ `400` для невалидного тела. Текстовые ответы
имеют `Content-Type: text/plain; charset=utf-8`.

Функция `case` статически связывает status и payload с конкретной веткой
handler. Capability другого endpoint может быть сохранена и передана в другой
handler, поэтому перед рендерингом библиотека дополнительно проверяет её
принадлежность объявленным cases и отвергает чужую capability с
`Runtime_error`.

## Petstore

В [examples/petstore](examples/petstore/README.md) находится расширенный пример
на основе Swagger Petstore v3: разделы `pet`, `store` и `user`,
бинарная загрузка изображений, отдельное пагинированное расширение,
HTTP Bearer/API-key guards, DI доменных сервисов, страница выбора Swagger UI, Scalar,
RapiDoc, Redoc и Stoplight Elements на `/docs`, `/openapi.json` и runtime-only
`/health`. Один DSL запускается через testing, Opium, Dream и Eio.

Login принимает обязательные credentials в JSON через `POST /user/login` и
создаёт сессию на один час; `POST /user/logout` отзывает её. Независимый demo
bearer сохранён как административный. Регистрация и чтение профиля публичны;
обновлять и удалять профиль может владелец либо административные credentials.
Создание требует username и password, PUT требует password и заменяет профиль;
смена пароля и удаление отзывают все сессии пользователя. Batch требует
административных credentials и возвращает массив. Ответы пользователя не содержат пароль. Эти и остальные
отличия от исходного Petstore описаны в README примера.

```sh
opam exec -- dune runtest examples/petstore/test
opam exec -- dune exec examples/petstore/servers/opium_server.exe
```

## Совместимость и ограничения

Требуется Dune 3.14 или новее. Собственным реализациям `Backend.S` нужно
поддержать `respond_json ?pretty` с default `false`; существующие вызовы
сохраняют компактное представление. Petstore использует `~pretty:true` только
для `/openapi.json`.

| Пакеты | Минимальный OCaml | Версии HTTP-библиотек |
| --- | --- | --- |
| `typed-endpoint`, `typed-endpoint-ppx`, `typed-endpoint-testing` | 4.14.1 | — |
| `typed-endpoint-opium` | 4.14.1 | Opium >= 0.17.1 и < 0.19.0, Cohttp >= 5.3.1 |
| `typed-endpoint-cohttp-lwt` | 4.14.1 | cohttp-lwt >= 6.3.0; транспорт выбирает приложение |
| `typed-endpoint-dream` | 5.1.1 | Dream 1.0.0~alpha8, 1.0.1 или 2.0.0 |
| `typed-endpoint-eio` | 5.1.1 | cohttp-eio 6.3.0, Eio >= 1.2 |

При переходе на [Dream 1.0.1 или 2.0.0](doc/dream_2.md) учитывайте зависимость
от Caqti 3. Dream 2 по умолчанию ограничивает тело запроса 10 МиБ и может
вернуть пустой ответ `413` до вызова обработчика.

Petstore с Opium также работает на OCaml 4.14.1. Один endpoint может принимать
несколько форматов через `Request.one_of` и выбирать формат ответа через
`Response.negotiate`. Для XML приложение предоставляет свой кодек.
Встроенная обработка `multipart/form-data` и потоковые ответы пока
не поддерживаются. Подробности — в
[руководстве по эксплуатации](doc/production.md).

## Разработка

Для полной локальной проверки в switch OCaml 5.1.1 или новее:

```sh
make deps_all
make check
```

`make check` включает форматирование, сборку, тесты, install targets и
проверку пакетов. Подготовка релиза и проверка OCaml 4.14.1 описаны в
[руководстве по эксплуатации](doc/production.md).

## Документация

- [Быстрый старт и DTO](doc/quickstart.md)
- [Cohttp/Lwt и переход с Opium](doc/cohttp_lwt.md)
- [Архитектура](doc/architecture.md)
- [Эксплуатация и ограничения](doc/production.md)
- [OpenAPI-first и экспорт 3.0.3/3.1.0/3.2.1](doc/openapi_first.md)
- [Покрытие OpenAPI 3.1](doc/openapi_coverage.md)
- [Обзор документации](doc/index.md)
- [История изменений](CHANGES.md)
- [План развития](doc/roadmap.md)
- [Сообщение об уязвимости](SECURITY.md)
