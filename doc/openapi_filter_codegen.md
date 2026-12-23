# Генерация JSON-фильтров из OpenAPI для typed-sql

**Рекомендация** — запускать в продуктовом проекте два генератора над одним
OpenAPI-документом. `typed-endpoint-openapi` создаёт HTTP-слой. Продуктовый
генератор читает `x-domain` и создаёт тип фильтра, JSON-кодек и функцию
построения `Typed_sql.Condition.t`. Репозиторий приложения связывает поля API
с типизированными SQL-выражениями.

Для первой версии достаточно существующих API обеих библиотек. Здесь описан
проект продуктового генератора. Формат `x-domain` и модули `Pet_filter*`
предлагаются как соглашения приложения.

## 1. Как проходит запрос

Допустим, клиент хочет найти питомцев с именем Milo в возрасте от трёх лет.
Он отправляет `POST /pets/search` с телом `application/json`.

```json
{
  "filter": {
    "and": [
      { "field": "name", "op": "eq", "value": "Milo" },
      { "field": "age", "op": "gte", "value": 3 }
    ]
  }
}
```

JSON уже задаёт дерево предикатов. Для него достаточно декодера, который
проверяет структуру дерева и допустимые сочетания полей, операций и значений.

| Этап | Ответственность | Результат |
|---|---|---|
| HTTP-адаптер | Декодирует тело по сгенерированной схеме | `Operations.Search_pets.Request.t` |
| Контроллер | Проверяет фильтр через `Pet_filter_json.of_yojson` | `Pet_filter.t` или HTTP 400 |
| Сервис | Применяет правила доступа и вызывает репозиторий | Проверенный фильтр и контекст доступа |
| Репозиторий | Выбирает выражения для полей и добавляет обязательные ограничения | Условие `WHERE` |
| `typed-sql` | Компилирует запрос для выбранного диалекта | SQL и параметры |

Пример запроса с отрицанием и проверкой принадлежности списку выглядит так.

```json
{
  "filter": {
    "or": [
      { "field": "name", "op": "eq", "value": "Milo" },
      { "not": { "field": "age", "op": "in", "value": [2, 3] } }
    ]
  }
}
```

## 2. Контракт OpenAPI

Для обоих запросов достаточно двух полей и трёх предикатов. В этом примере
`x-domain.id` идентифицирует набор правил фильтрации. Это отдельное соглашение
продукта. Настройка `naming.schema_identity` в HTTP-генераторе отвечает за
переиспользование DTO.

### Файл `api.yaml`

```yaml
openapi: 3.0.3
info:
  title: Pets
  version: "1"

paths:
  /pets/search:
    post:
      operationId: searchPets
      requestBody:
        required: true
        content:
          application/json:
            schema:
              type: object
              additionalProperties: false
              required: [filter]
              properties:
                filter:
                  type: object
                  additionalProperties: true
                  x-domain:
                    id: Pet
                    logic: [and, or, not]
                    fields:
                      name:
                        type: string
                        predicates: [eq]
                      age:
                        type: integer
                        format: int64
                        predicates: [gte, in]
      responses:
        "200":
          description: Matching pet IDs
          content:
            application/json:
              schema:
                type: array
                items: { type: integer, format: int64 }
        "400": { description: Invalid request or filter }
        "413": { description: Body too large }
        "415": { description: Unsupported media type }
```

Здесь `type: object` проверяет внешнюю форму фильтра. Вложенное дерево
проверяет продуктовый декодер. Это позволяет передавать рекурсивные фильтры
при текущем ограничении HTTP-генератора на рекурсивные схемы и оставшиеся
`$ref`. Обычный OpenAPI-клиент увидит свободный объект. Клиент с поддержкой
`x-domain` сможет построить редактор фильтров.

### Как расширить домен

Если понадобятся дополнительные поля, можно заменить блок `x-domain`
следующим. Указанные ниже операции потребуют соответствующих правил декодирования
и преобразования в SQL. Далее в документе код показан для минимального домена.

```yaml
x-domain:
  id: Pet
  logic: [and, or, not]
  fields:
    id:
      type: integer
      format: int64
      predicates: [eq, neq, in]
    name:
      type: string
      predicates: [eq, neq, contains, startsWith]
    age:
      type: integer
      format: int64
      predicates: [eq, gt, gte, lt, lte, in]
    active:
      type: boolean
      predicates: [eq]
    status:
      type: string
      enum: [available, pending, sold]
      predicates: [eq, in]
    ownerId:
      type: integer
      format: int64
      nullable: true
      predicates: [eq, in, isNull, isNotNull]
```

Например, для `status` генератор может создать закрытый тип
`Available | Pending | Sold`, а для `ownerId` — отдельные конструкторы
`Owner_id_is_null` и `Owner_id_is_not_null` без значения.

## 3. Что генерировать

### Дерево предикатов в `pet_filter.ml`

```ocaml
open! Base

type t =
  | Name_eq of string
  | Age_gte of int64
  | Age_in of int64 list
  | And of t list
  | Or of t list
  | Not of t
```

Каждая разрешённая пара поля и операции получает свой конструктор.
У `Age_gte` аргумент имеет тип `int64`, у `Age_in` — `int64 list`.
Конструктор `Age_contains` отсутствует. Сервис и порт репозитория могут
использовать этот тип без зависимостей от HTTP, Yojson и SQL.

Первый запрос после декодирования выглядит так.

```ocaml
Pet_filter.(And [ Name_eq "Milo"; Age_gte 3L ])
```

### JSON-кодек в `pet_filter_json.ml`

Предлагаемый публичный интерфейс модуля в `pet_filter_json.mli`:

```ocaml
open! Base

val of_yojson : Yojson.Safe.t -> (Pet_filter.t, Filter_error.t) Result.t
val to_yojson : Pet_filter.t -> Yojson.Safe.t
```

Общая библиотека продукта может обходить дерево, вести путь к текущему узлу,
проверять число узлов и глубину. Для каждого домена генератор выпускает
сопоставление допустимых операций. Ниже фрагмент для листьев минимального
домена. `Decode` и `Filter_error` — вспомогательные модули продукта.

```ocaml
let decode_leaf ~field ~op ~value =
  let open Result.Let_syntax in
  match field, op with
  | "name", "eq" ->
    let%map value = Decode.string value in
    Pet_filter.Name_eq value
  | "age", "gte" ->
    let%map value = Decode.int64 value in
    Pet_filter.Age_gte value
  | "age", "in" ->
    let%map values = Decode.list Decode.int64 value in
    Pet_filter.Age_in values
  | _ -> Error (Filter_error.Unsupported_predicate { field; op })
;;
```

Декодер должен различать отсутствие `value` и явный JSON `null`.
Для проверок `isNull` и `isNotNull` поле `value` можно запретить.
Для операций сравнения оно обязательно.

### Компилятор условий в `pet_filter_sql.ml`

```ocaml
open! Base
open Typed_sql
open Infix
open Pet_filter

let rec condition ~name ~age filter =
  let go = condition ~name ~age in
  match filter with
  | Name_eq value -> name =$ value
  | Age_gte value -> age >=$ value
  | Age_in values -> Expr.in_ age values
  | And predicates ->
    List.fold predicates ~init:Condition.true_ ~f:(fun acc p ->
      acc &&. go p)
  | Or predicates ->
    List.fold predicates ~init:Condition.false_ ~f:(fun acc p ->
      acc ||. go p)
  | Not predicate -> Condition.not_ (go predicate)
;;
```

Параметры `~name` и `~age` принимают типизированные выражения. Генератору
достаточно знать, что имя представлено строкой, а возраст — `int64`.
Таблицы, JOIN и вычисляемые выражения выбирает репозиторий.

## 4. Интеграция с HTTP

Текущий `typed-endpoint-openapi` сохраняет `x-domain` в схеме из раздела 2.
Для объекта с `additionalProperties: true` и без объявленных свойств он
генерирует запись, эквивалентную следующей после раскрытия алиасов.

```ocaml
type t = { additional_properties : (string * Yojson.Safe.t) list }
```

Контроллер может восстановить JSON-объект без сериализации в строку.

```ocaml
let decode_filter (request : Operations.Search_pets.Request.t) =
  Pet_filter_json.of_yojson (`Assoc request.body.filter.additional_properties)
;;
```

Ошибки синтаксиса JSON и внешней формы запроса обрабатывает HTTP-слой.
Ошибки содержания фильтра контроллер преобразует в ответ 400. В минимальном
контракте тело для этого статуса отсутствует, поэтому ответ имеет вид
`Operations.Search_pets.Response.Status_400 ()`.

Чтобы клиент мог подсветить ошибку в редакторе, можно добавить к ответу 400
схему `application/json` и возвращать, например, такую диагностику.

```json
{
  "code": "invalid_filter",
  "path": "/filter/and/1/value",
  "field": "age",
  "op": "gte",
  "expected": "integer",
  "actual": "string"
}
```

При изменении схемы ответа потребуется обновить и преобразование автоматических
ошибок 400 в `Decode_errors.t`. Для ошибок, возникших до разбора фильтра,
поля `field`, `op` и путь к узлу могут быть неизвестны.

## 5. Интеграция с typed-sql

В этом примере физические имена колонок отличаются от имён API. Модуль
`Pet` можно взять из сгенерированной схемы БД или определить в приложении.

```ocaml
open! Base
open Typed_sql
open Infix

module Pet = struct
  type row

  let table : row Table.t = Table.v_exn "pets"
  let id_col = Column.v_exn table "id" Db_type.int64
  let age_col = Column.v_exn table "age_years" Db_type.int64
  let name_col = Column.v_exn table "display_name" Db_type.text
  let tenant_col = Column.v_exn table "tenant_id" Db_type.int64
  let id row = Expr.column row id_col
  let display_name row = Expr.column row name_col
  let age_years row = Expr.column row age_col
  let tenant_id row = Expr.column row tenant_col
end

let search =
  Statement.Dynamic.query_many ~dialect:Dialect.portable (fun (tenant_id, filter) ->
    Query.(
      from Pet.table
      |> where (fun row ->
        (Pet.tenant_id row =$ tenant_id)
        &&. Pet_filter_sql.condition
              ~name:(Pet.display_name row)
              ~age:(Pet.age_years row)
              filter)
      |> select (fun row -> Projection.expr (Pet.id row))))
;;
```

`Statement.Dynamic` подходит для дерева произвольной формы. На каждом вызове
он строит и компилирует запрос с нужной вложенностью условий и длиной `IN`.
Значения операторов с `$` и элементы `Expr.in_` становятся параметрами SQL.

Идентификатор арендатора берётся из доверенного контекста приложения.
Репозиторий добавляет это условие за пределами пользовательского дерева.
Вложенные `or` и `not` действуют только на клиентскую часть фильтра.

Для первого запроса PostgreSQL получает следующий SQL.

```sql
SELECT
  t0."id"
FROM "pets" AS t0
WHERE
  (
    (t0."tenant_id" = $1)
    AND (t0."display_name" = $2)
    AND (t0."age_years" >= $3)
  )
```

Здесь `$1` — идентификатор арендатора, `$2` — строка `Milo`, `$3` — число 3.
Проверить форму запроса без подключения к БД можно через
`Statement.sql ~dialect:Postgresql ~input:(tenant_id, filter) search`.

## 6. Сборка в продуктовом проекте

Оба генератора должны получать одну и ту же версию контракта. Текущий
HTTP-генератор читает JSON OpenAPI 3.0.3 или 3.2.1 с уже раскрытыми ссылками.
Для примера из раздела 2 достаточно преобразовать YAML в JSON с помощью
Python и PyYAML. Если появятся `$ref`, их нужно раскрыть отдельным шагом.

```bash
python3 - <<'PY'
import json
from pathlib import Path
import yaml

document = yaml.safe_load(Path("api.yaml").read_text())
Path("openapi.json").write_text(json.dumps(document, allow_nan=False))
PY

mkdir -p generated/api
opam exec -- typed-endpoint-openapi generate \
  --input openapi.json \
  --output-dir generated/api
```

Для продуктового генератора полезно разделить чтение контракта, проверку
модели и вывод файлов.

```text
product/
├── openapi.json
├── codegen/
│   ├── main.ml
│   ├── domain_reader.ml
│   ├── domain_model.ml
│   ├── filter_emitter.ml
│   ├── json_emitter.ml
│   └── sql_emitter.ml
├── generated/
│   ├── api/
│   └── filters/
├── application/
├── infrastructure/
└── http/
```

1. Найти `x-domain` в схемах фильтров. Сохранить путь JSON Pointer для диагностики.
2. Собрать домены по `id`. Проверить совместимость повторных определений,
   допустимые операции и уникальность имён после преобразования в OCaml.
3. Из одной проверенной модели получить дерево, JSON-кодек и SQL-компилятор.
4. Подключить модули к соответствующим слоям приложения. Для сохранения
   границ зависимостей дерево, кодек и SQL-компилятор можно собрать в три
   отдельные библиотеки Dune.

Пример правила в `generated/filters/dune` для предлагаемого CLI продукта:

```lisp
(rule
 (targets
  pet_filter.ml
  pet_filter.mli
  pet_filter_json.ml
  pet_filter_json.mli
  pet_filter_sql.ml
  pet_filter_sql.mli)
 (deps ../../openapi.json)
 (action
  (run
   %{exe:../../codegen/main.exe}
   --input %{dep:../../openapi.json}
   --output-dir .)))
```

Если список доменов часто меняется, можно оставить фиксированные файлы
`filters.ml`, `filters_json.ml` и `filters_sql.ml` с вложенными модулями
для каждого домена. Тогда при добавлении домена список целей Dune останется прежним.

## 7. Проверки и граничные случаи

| Когда | Что проверять |
|---|---|
| Генерация | Неизвестные предикаты, `contains` для числа, `isNull` для обязательного ненулевого значения, конфликты имён и определений домена |
| Компиляция OCaml | Совместимость типов SQL-выражений с конструкторами фильтра и наличие сопоставления для каждого поля |
| Декодирование JSON | Неизвестные или повторяющиеся ключи, несовместимые операции, диапазон чисел, значения enum, наличие `value` |
| До построения SQL | Лимиты глубины, общего числа узлов, длины строк и размера списков `in` |
| Тесты репозитория | Обязательное условие доступа при вложенных `or` и `not`, параметры SQL, поведение на `NULL` |

Для приведённого компилятора пустой `and` даёт истину, а пустой `or` — ложь.
Если продукт запрещает пустые группы, декодер должен отклонять их до вызова
репозитория. Для `in: []` также стоит явно выбрать поведение и закрепить его
тестом. Для `contains` и `startsWith` нужно определить, трактуются ли `%` и
`_` как обычные символы или шаблоны SQL `LIKE`. Для nullable-полей важно
учесть трёхзначную логику SQL при отрицании.

## 8. Возможные расширения typed-endpoint-openapi

[ADR 0004](adr/0004-extensible-openapi-codegen.md) предлагает общий контракт,
внешние типы для DTO и композицию генераторов. Ниже показаны два фрагмента
этого предложения для фильтров. Сейчас библиотека предоставляет `generate`
и `generate_sources` и возвращает готовые файлы. Продуктовый генератор
может читать исходный JSON самостоятельно.

### Публичное представление контракта

Если появятся несколько пользовательских генераторов, им может пригодиться
общий обход схем с идентификаторами и диагностикой. Возможный фрагмент
интерфейса выглядит так.

```ocaml
module Schema : sig
  type t

  val name : t -> string
  val identity : t -> string
  val pointer : t -> string
  val extension : t -> name:string -> Yojson.Safe.t option
end

module Contract : sig
  type t

  val parse
    :  ?config:Config.t
    -> Source.t list
    -> (t, Diagnostic.t list) Result.t

  val schemas : t -> Schema.t list
end
```

Продуктовый генератор тогда сможет извлекать расширения через
`Schema.extension schema ~name:"x-domain"`. По предложению из ADR расширения
читаются из исходной схемы до удаления служебных метаданных именования.

### Внешний тип для поля DTO

Можно добавить в конфигурацию HTTP-генератора правило выбора готового модуля
по метаданным. Пример возможного синтаксиса:

```yaml
external_types:
  - match:
      select: /x-domain/id
      equals: Pet
    module: Product_filters.Pet_filter_payload
```

Модуль `Pet_filter_payload` мог бы реализовать `Typed_endpoint.Json_payload.S`
с `type t = Pet_filter.t`. Тогда поле `request.body.filter` сразу получило бы
тип `Pet_filter.t`, а ошибки декодирования возникали бы до вызова контроллера.

При такой интеграции потребуется сохранить исходную схему с `x-domain` и
согласовать формат ошибок. Сейчас `Json_payload.S.of_yojson` возвращает
ошибку типа `string`. Для сохранения структурированного пути к узлу понадобится
явное решение на границе HTTP-слоя.

## Материалы в репозиториях

- [OpenAPI-first и подключение генератора через Dune](openapi_first.md)
- [Публичный интерфейс typed-endpoint-openapi](../openapi-codegen/typed_endpoint_openapi.mli)
- [Кодеки и ошибки декодирования в typed-endpoint](../lib/builder.mli)
- В соседнем репозитории `typed-sql` — `doc/dynamic_statements.md` с примером
  рекурсивного дерева предикатов и `lib/typed_sql.mli` с интерфейсами
  `Condition`, `Expr` и `Statement.Dynamic`.
