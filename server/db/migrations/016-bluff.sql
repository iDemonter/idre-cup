-- «Блеф»: ещё один вид вечерней игры. Ход игры лежит в state (src/bluff.js), очки участников — в results, как у викторины.
alter table games drop constraint if exists games_kind_check;
alter table games add constraint games_kind_check check (kind in ('reaction', 'quiz', 'bluff'));
-- Вопросы, ответы и имена гостей; на следующий день в полдень стираются (null).
alter table games add column if not exists state jsonb;
-- Код игры для гостей: /play/<код>. Не код приглашения в группу.
alter table games add column if not exists code text;
create unique index if not exists games_open_code_idx on games (code) where status = 'open' and code is not null;
create index if not exists games_code_idx on games (code, created_at desc) where code is not null;
