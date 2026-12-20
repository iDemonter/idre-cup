-- Откат миграции 011-profiles.sql: схема возвращается к виду после 010-bets.sql.
-- Сервер сам этот файл не выполняет (migrate.js читает только db/migrations). Запуск вручную, порядок важен:
--
--   1. docker compose stop api        — телефоны видят «нет связи», копят точки и ничего не стирают;
--   2. docker compose exec -T db psql -U idrecup -d idrecup -v ON_ERROR_STOP=1 < db/rollback/011-profiles.sql
--   3. вернуть на main код до профилей: сервер поставит его и запустит api сам.
--
-- Скрипту нужна только база. Запускать его, пока работает новый код, нельзя: тот перестанет находить свои таблицы.
-- Если прежний код уже стоит, а файла в папке нет: git show <коммит с профилями>:server/db/rollback/011-profiles.sql | docker compose exec -T db psql …
--
-- Если после 011 уже применены более поздние миграции, которые ссылаются на riders, сначала откатываются они.
--
-- Что вернётся: ключ телефона, аватар и код возврата снова лежат в participants, точки трека снова принадлежат участнику.
-- Что потеряется, потому что прежней схеме это негде хранить:
--   - вход через Apple и вторые телефоны профиля (остаётся ключ, которым пользовались последним);
--   - у профиля в нескольких кубках ключ остаётся у последнего кубка, остальные участия войти не смогут;
--   - точки трека профилей, у которых нет ни одного кубка.
-- Точки остаются у того участия, через которое пришли; точки без участия достаются последнему кубку профиля.

begin;

-- Главное участие профиля: неудалённое и самое позднее. Ему достаются ключ и точки без кубка.
create temporary table rollback_main on commit drop as
select distinct on (rider_id) rider_id, id as participant_id
from participants
order by rider_id, (removed_at is null) desc, joined_at desc;

-- Аватар — всем участиям профиля, код возврата — только главному (он одноразовый и должен найти одну строку).
update participants p
set avatar = r.avatar,
    avatar_version = r.avatar_version,
    restore_code_hash = case when m.participant_id = p.id then r.restore_code_hash end,
    restore_expires = case when m.participant_id = p.id then r.restore_expires end
from riders r
join rollback_main m on m.rider_id = r.id
where r.id = p.rider_id;

-- Ключи. Сначала всем ставится заглушка, которой нет ни у одного телефона (колонка уникальна и обязательна),
-- затем главному участию возвращается действующий ключ, которым пользовались последним.
update participants set device_token_hash = 'rollback-' || id::text;

update participants p
set device_token_hash = latest.key_hash
from rollback_main m
join lateral (
  select k.key_hash
  from rider_keys k
  where k.rider_id = m.rider_id and k.revoked_at is null
  order by coalesce(k.last_used_at, k.created_at) desc
  limit 1
) latest on true
where p.id = m.participant_id;

alter table participants alter column device_token_hash set not null;

-- Точки трека — обратно участнику.
update track_points t set participant_id = m.participant_id
from rollback_main m
where t.participant_id is null and m.rider_id = t.rider_id;

delete from track_points where participant_id is null;

alter table track_points drop constraint track_points_pkey;
alter table track_points alter column participant_id set not null;
alter table track_points add constraint track_points_pkey primary key (participant_id, ts);
alter table track_points drop constraint track_points_participant_id_fkey;
alter table track_points add constraint track_points_participant_id_fkey
  foreign key (participant_id) references participants (id) on delete cascade;
alter table track_points drop column rider_id;

drop index if exists participants_cup_rider_idx;
drop index if exists participants_rider_idx;
alter table participants drop column rider_id;

drop table login_nonces;
drop table rider_logins;
drop table rider_keys;
drop table riders;

delete from schema_migrations where name = '011-profiles.sql';

commit;
