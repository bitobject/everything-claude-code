<!-- Template for backend/internal/<module>/CLAUDE.md (ecc plugin: examples/module-CLAUDE.md).

What the file is: what the module can do, for whom and with which exceptions, in the users' words, one
card per capability. It is not a retelling of the code. What it leaves out has a home of its own, and
a copy here would only drift and grow until no session can load the file:
- each case of a rule: the test that holds it, with a comment above it that says what it holds and why;
- names in code: docs/architecture/glossary.md, where a new concept gets its name before the code;
- what an operation answers: api/openapi.yaml; columns and rights: the migrations;
- a principle every module keeps (layers, who may call what, isolation, masking): a check, never text.

When it changes: behavior changes → the card first, then the test, then the code, in one commit. A
refactoring, a faster query or one more test of an old rule changes no card.

The format (the project's `make docs-check` may hold it, so keep the Russian names as they are):
- the section «Возможности» is always there, without cards until there is something to say;
- a card is `### <what one can do> (<who>)`, one or two sentences and the items below; an item with
  nothing to say is left out, but never «Проверки»;
- names from the code, anything in backticks, stand only in «Проверки»: tests that exist, the few
  that prove the card, not every test there is. So a card lands together with its first test;
- the whole file stays under 15 000 characters.

How Claude Code loads it: the root CLAUDE.md loads at launch; this file does not (unless Claude is
started inside this directory). It loads the first time Claude, or a subagent such as a reviewer,
reads, writes or edits a file anywhere under backend/internal/<module>/; a Bash cat or head of a
single file counts as a read. After /compact it comes back only when such a file is touched again.
Block HTML comments like this one are stripped before the text reaches Claude: guidance here costs
no context, the visible text does.

Write paths in backticks, outside the cards. An at sign followed by a path, outside backticks, is an
import: the file is loaded together with this one (it saves no context), relative paths resolve from
this file's directory, imports nest at most four levels, and a file outside the repository needs a
one-time approval. Nothing here needs an import.

Replace each <hint>. Leave out a section with nothing to say, except Purpose, «Возможности» and
«Личные данные» (there write «нет»). -->

# <module> module

## Purpose
<Одно-два предложения словами пользователей: чем владеет модуль и почему он отдельный: свой язык,
граница согласованности, свой темп изменений.>
Профиль: <full | thin> — <критерий, который это решил>. Поддомен: <основной | поддерживающий |
общий> (`docs/architecture/subdomains.md`).
<!-- full if at least one holds: a lifecycle or state machine; money or legal obligations;
invariants across several fields or aggregates; several entry points (HTTP, jobs, other modules);
about 10 or more use cases. thin otherwise (reference data, content). The layout of each profile is
in the go-clean-architecture skill; a thin module still has its own schema and its own contract. -->

## Возможности
В карточке нет имён из кода, кроме строки «Проверки». Меняется поведение — сначала меняется
карточка, потом тест и код; новое исключение или нюанс — это новый тест.

### <Что можно сделать> (<кто>)
<Что человек делает и что получает.>
- **Исключения:** <кому и когда нельзя и что он увидит>.
- **Нюансы:** <сроки, лимиты, повтор, одновременные действия: то, чего человек не ждёт>.
- **Ещё не готово:** <что обещано, но пока не работает, и в каком плане>.
- **Почему:** <решение заказчика или ADR>.
- **Проверки:** `<TestName>`, `<TestName>`.

## Личные данные
- <Словами, без столбцов: что хранится, сколько, кто это видит и что стирает.>

## Легко спутать
- **<Одно> и <другое>:** <чем отличаются>.

## Ловушки
- <Что легко сломать, не зная этого: порядок блокировок, чего нельзя добавить и почему.>

## Связи
- Отдаёт через `contract`: <что и кому, словами>. Берёт: <у какого модуля, что и зачем>. Те же
  стрелки — в `docs/architecture/context-map.md`.
- Имена понятий в коде — [глоссарий](../../../docs/architecture/glossary.md), новое понятие получает
  имя там до кода.
- Ответы операций — `api/openapi.yaml`; столбцы и права — миграции.

## Commands
- Тесты: `cd backend && go test -race ./internal/<module>/...`; <откуда взять базу>.
- Правила по месту: `cd backend && grep -rhE '^// Test' internal/<module> | grep -i <слово>`.
