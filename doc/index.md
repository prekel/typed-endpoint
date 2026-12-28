# typed-endpoint

Typed-endpoint связывает типизированную декларацию HTTP endpoint с двумя
потребителями: runtime backend и OpenAPI 3.1. Декларация остаётся единственным
источником для path/query/body, ответов, ошибок декодирования и security.

Начните с [Быстрый старт и DTO](quickstart.md). Границы ядра и адаптеров описаны в
[Архитектура](architecture.md), а эксплуатационные ограничения — в
[Эксплуатация и ограничения](production.md). Оценка поддержки стандарта приведена в
[Покрытие OpenAPI 3.1](openapi_coverage.md). Для постепенного переноса старого
Opium-приложения есть отдельное [руководство по миграции](opium_migration.md).
Для Dream см. [переход на 1.0.1 и 2.0.0](dream_2.md).

PPX [именует схемы](quickstart.md#имена-схем) по умолчанию.
Для [ручных схем](quickstart.md#имена-ручных-схем) имя задаётся
через `Json_schema.named`.
Как ссылки из `$defs` переходят в [компоненты OpenAPI](production.md#компоненты-openapi)
и как обновить импорты, показано на [примерах TypeScript](contract_conformance.md#typescript-типы-dto).

Генерация DTO и сервера из OpenAPI 3.0.3/3.1.2/3.2.1 с общими типами для нескольких групп описана в
[OpenAPI-first руководстве](openapi_first.md). Архитектура генератора и выбор
версии экспорта 3.0.3/3.1.0/3.2.1 зафиксированы в
[ADR 0002](adr/0002-openapi-first-codegen.md), дальнейшие направления — в
[плане развития](roadmap.md).

Построение URL и OpenAPI Links из одной декларации перехода описано в
[ADR 0003](adr/0003-typed-hypermedia-relations.md).

[ADR 0004](adr/0004-extensible-openapi-codegen.md) предлагает общий контракт,
внешние типы DTO и композицию генераторов для OpenAPI-first.
В [руководстве по JSON-фильтрам](openapi_filter_codegen.md) показано, как
использовать `x-domain` и `typed-sql` с текущей версией библиотеки.

[ADR 0005](adr/0005-response-content-negotiation.md) описывает типизированные
кодеки приложения, выбор декодера по `Content-Type` и формата ответа по `Accept`.

[ADR 0006](adr/0006-openapi-operation-catalogue.md) предлагает для OpenAPI-first
типизированный каталог операций, построение URL, выборочную генерацию,
привязку внешних типов, доступ к `x-*` и проверку запросов и ответов.

Явные преобразования Domain ↔ DTO для обоих режимов описаны в
[руководстве по mapping](mapping.md).
