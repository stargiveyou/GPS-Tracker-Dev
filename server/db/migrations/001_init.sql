-- 001_init: 코스·지점·사진·이력·버전·관리자·경로
-- 규칙의 근거: docs/plan.md, contracts/schema.md

-- 관리자와 로그인 세션 -------------------------------------------------------

create table admins (
  id            uuid primary key default gen_random_uuid(),
  email         text not null unique check (email = lower(email) and position('@' in email) > 1),
  password_hash text not null,
  created_at    timestamptz not null default now()
);

create table sessions (
  token_hash text primary key,            -- 쿠키 토큰의 sha256, 토큰 원문은 저장하지 않는다
  admin_id   uuid not null references admins(id) on delete cascade,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index sessions_expires_idx on sessions (expires_at);

-- 코스(그룹) -----------------------------------------------------------------

create table groups (
  id           uuid primary key default gen_random_uuid(),
  title        text not null check (length(btrim(title)) between 1 and 100),
  summary      text not null default '' check (length(summary) <= 500),
  body         text not null default '' check (length(body) <= 20000),
  cover_path   text check (cover_path ~ '^[a-z0-9/_.-]+$' and cover_path not like '%..%'),
  status       text not null default 'draft' check (status in ('draft', 'active', 'inactive')),
  sort_order   int  not null default 0,
  road_profile text not null default 'national' check (road_profile in ('city', 'national', 'highway')),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- 지점 -----------------------------------------------------------------------

create table spots (
  id           uuid primary key default gen_random_uuid(),
  group_id     uuid not null references groups(id) on delete cascade,
  sort_order   int  not null,
  code         text not null check (length(btrim(code)) between 1 and 20),
  name         text not null check (length(btrim(name)) between 1 and 100),
  summary      text not null default '' check (length(summary) <= 500),
  body         text not null default '' check (length(body) <= 20000),
  lat          double precision not null check (lat between -90 and 90),
  lng          double precision not null check (lng between -180 and 180),
  enter_radius int check (enter_radius between 30 and 500),
  exit_radius  int check (exit_radius between 30 and 750),
  cluster_key  text check (cluster_key is null or length(btrim(cluster_key)) between 1 and 40),
  status       text not null default 'draft' check (status in ('draft', 'active', 'inactive')),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint spots_exit_gt_enter check (exit_radius is null or exit_radius > coalesce(enter_radius, 0)),
  constraint spots_code_uniq unique (group_id, code),
  constraint spots_order_uniq unique (group_id, sort_order) deferrable initially deferred
);
create index spots_group_idx on spots (group_id, sort_order);

create table spot_images (
  id         uuid primary key default gen_random_uuid(),
  spot_id    uuid not null references spots(id) on delete cascade,
  path       text not null check (path ~ '^[a-z0-9/_.-]+$' and path not like '%..%'),
  caption    text not null default '' check (length(caption) <= 200),
  sort_order int  not null default 0,
  width      int,
  height     int,
  bytes      int,
  created_at timestamptz not null default now()
);
create index spot_images_spot_idx on spot_images (spot_id, sort_order);
create index spot_images_path_idx on spot_images (path);

-- 구간별 자동차 경로 (묶음은 한 구간: 들어갈 때 첫 지점, 나올 때 마지막 지점)

create table route_legs (
  group_id    uuid not null references groups(id) on delete cascade,
  from_spot   uuid not null references spots(id) on delete cascade,
  to_spot     uuid not null references spots(id) on delete cascade,
  from_lat    double precision not null,
  from_lng    double precision not null,
  to_lat      double precision not null,
  to_lng      double precision not null,
  path        jsonb not null default '[]',        -- [[lng, lat], ...]
  distance_m  int,
  duration_s  int,
  status      text not null check (status in ('ok', 'needs_check')),
  computed_at timestamptz not null default now(),
  primary key (from_spot, to_spot)
);
create index route_legs_group_idx on route_legs (group_id);

-- 변경 이력 (코스·지점·사진). 대상이 지워져도 남도록 외래 키를 두지 않는다

create table spot_changes (
  id        bigserial primary key,
  entity    text not null check (entity in ('group', 'spot', 'image')),
  entity_id uuid not null,
  group_id  uuid,
  action    text not null check (action in ('insert', 'update', 'delete')),
  before    jsonb,
  after     jsonb,
  actor     text,
  at        timestamptz not null default now()
);
create index spot_changes_group_idx on spot_changes (group_id, at desc);

-- 공개 내용 버전과 앱 설정 ----------------------------------------------------

create table content_version (
  id          smallint primary key default 1 check (id = 1),
  version     bigint not null default 1,
  bumped_txid xid8,
  updated_at  timestamptz not null default now()
);
insert into content_version default values;

create table app_settings (
  key   text primary key,
  value text not null
);
insert into app_settings (key, value) values ('min_app_version', '1.0.0');

-- 함수와 트리거 ---------------------------------------------------------------

-- 한 트랜잭션에서 여러 행이 바뀌어도 버전은 한 번만 오른다
create function bump_content_version() returns void
language sql as $$
  update content_version
     set version = version + 1, bumped_txid = pg_current_xact_id(), updated_at = now()
   where id = 1 and bumped_txid is distinct from pg_current_xact_id();
$$;

create function touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create trigger groups_touch before update on groups for each row execute function touch_updated_at();
create trigger spots_touch  before update on spots  for each row execute function touch_updated_at();

-- 변경 이력 기록 + 공개 내용에 영향이 있으면 버전 올림
create function log_change() returns trigger
language plpgsql as $$
declare
  v_entity    text := tg_argv[0];
  v_old       jsonb;
  v_new       jsonb;
  v_row       jsonb;
  v_group     uuid;
  v_published boolean := false;
begin
  if tg_op <> 'INSERT' then v_old := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then v_new := to_jsonb(new); end if;
  if tg_op = 'UPDATE' and (v_old - 'updated_at') = (v_new - 'updated_at') then
    return null;
  end if;
  v_row := coalesce(v_new, v_old);

  if v_entity = 'group' then
    v_group := (v_row->>'id')::uuid;
    v_published := coalesce(v_old->>'status', '') = 'active' or coalesce(v_new->>'status', '') = 'active';
  elsif v_entity = 'spot' then
    v_group := (v_row->>'group_id')::uuid;
    v_published := (coalesce(v_old->>'status', '') = 'active' or coalesce(v_new->>'status', '') = 'active')
                   and exists (select 1 from groups g where g.id = v_group and g.status = 'active');
  else
    select s.group_id, (s.status = 'active' and g.status = 'active')
      into v_group, v_published
      from spots s join groups g on g.id = s.group_id
     where s.id = (v_row->>'spot_id')::uuid;
    v_published := coalesce(v_published, false);
  end if;

  insert into spot_changes (entity, entity_id, group_id, action, before, after, actor)
  values (v_entity, (v_row->>'id')::uuid, v_group, lower(tg_op), v_old, v_new,
          nullif(current_setting('app.actor', true), ''));

  if v_published then
    perform bump_content_version();
  end if;
  return null;
end $$;

create trigger groups_log      after insert or update or delete on groups      for each row execute function log_change('group');
create trigger spots_log       after insert or update or delete on spots       for each row execute function log_change('spot');
create trigger spot_images_log after insert or update or delete on spot_images for each row execute function log_change('image');

create function route_legs_changed() returns trigger
language plpgsql as $$
declare
  v_group uuid;
begin
  if tg_op = 'DELETE' then v_group := old.group_id; else v_group := new.group_id; end if;
  if exists (select 1 from groups where id = v_group and status = 'active') then
    perform bump_content_version();
  end if;
  return null;
end $$;

create trigger route_legs_bump after insert or update or delete on route_legs
  for each row execute function route_legs_changed();

-- 묶음(cluster_key)이 순서상 떨어져 있으면 그 키를 돌려준다. p_ids가 없으면 현재 순서로 검사
create function broken_cluster(p_group uuid, p_ids uuid[] default null) returns text
language sql stable as $$
  with ordered as (
    select s.cluster_key as k, coalesce(o.ord, s.sort_order) as ord
      from spots s
      left join unnest(p_ids) with ordinality as o(id, ord) on o.id = s.id
     where s.group_id = p_group and s.status = 'active'
       and (p_ids is null or o.id is not null)
  ), runs as (
    select k, case when k is distinct from lag(k) over (order by ord) then 1 else 0 end as starts
      from ordered
  )
  select k from runs where k is not null group by k having sum(starts) > 1 order by k limit 1;
$$;

-- 지점을 공개하면 코스 맨 끝으로 보낸다
create function spot_publish_to_end() returns trigger
language plpgsql as $$
begin
  if new.status = 'active' and old.status <> 'active' then
    select coalesce(max(sort_order), 0) + 1 into new.sort_order
      from spots where group_id = new.group_id and id <> new.id;
  end if;
  return new;
end $$;

create trigger spots_publish_to_end before update of status on spots
  for each row execute function spot_publish_to_end();

-- 코스 공개 조건: 제목, 공개 지점 2곳 이상, 묶음이 연달아 있음
create function group_publish_check() returns trigger
language plpgsql as $$
declare
  v_active int;
  v_broken text;
begin
  if new.status = 'active' and old.status <> 'active' then
    select count(*) into v_active from spots where group_id = new.id and status = 'active';
    if v_active < 2 then
      raise exception '코스를 공개하려면 공개된 지점이 2곳 이상 있어야 합니다 (지금 %곳)', v_active
        using errcode = '22023';
    end if;
    v_broken := broken_cluster(new.id);
    if v_broken is not null then
      raise exception '묶음 "%"의 지점이 순서상 떨어져 있습니다', v_broken using errcode = '22023';
    end if;
  end if;
  return new;
end $$;

create trigger groups_publish_check before update of status on groups
  for each row execute function group_publish_check();

-- 코스 순서 저장: 공개 지점 전부를 한 번씩, 묶음은 붙어 있어야 한다
create function set_spot_order(p_group uuid, p_ids uuid[]) returns void
language plpgsql as $$
declare
  v_active int;
  v_broken text;
begin
  perform 1 from groups where id = p_group for update;
  if not found then
    raise exception '코스를 찾을 수 없습니다' using errcode = 'P0002';
  end if;
  select count(*) into v_active from spots where group_id = p_group and status = 'active';
  if coalesce(array_length(p_ids, 1), 0) <> v_active
     or (select count(distinct x) from unnest(p_ids) x) <> v_active
     or exists (select 1 from unnest(p_ids) x
                 where not exists (select 1 from spots s where s.id = x and s.group_id = p_group and s.status = 'active')) then
    raise exception '순서에는 이 코스의 공개 지점이 빠짐없이 한 번씩 들어가야 합니다' using errcode = '22023';
  end if;
  v_broken := broken_cluster(p_group, p_ids);
  if v_broken is not null then
    raise exception '묶음 "%"의 지점이 순서상 떨어져 있습니다', v_broken using errcode = '22023';
  end if;

  update spots s set sort_order = o.ord
    from unnest(p_ids) with ordinality as o(id, ord)
   where s.id = o.id and s.sort_order is distinct from o.ord;

  update spots s set sort_order = v_active + x.rn
    from (select id, row_number() over (order by sort_order, created_at) as rn
            from spots where group_id = p_group and status <> 'active') x
   where s.id = x.id and s.sort_order is distinct from v_active + x.rn;
end $$;

-- 앱 홈의 코스 순서 저장: 모든 코스를 한 번씩
create function set_group_order(p_ids uuid[]) returns void
language plpgsql as $$
begin
  if coalesce(array_length(p_ids, 1), 0) <> (select count(*) from groups)
     or (select count(distinct x) from unnest(p_ids) x) <> (select count(*) from groups)
     or exists (select 1 from unnest(p_ids) x where not exists (select 1 from groups g where g.id = x)) then
    raise exception '순서에는 모든 코스가 빠짐없이 한 번씩 들어가야 합니다' using errcode = '22023';
  end if;
  update groups g set sort_order = o.ord
    from unnest(p_ids) with ordinality as o(id, ord)
   where g.id = o.id and g.sort_order is distinct from o.ord;
end $$;

-- 지운 뒤 더는 아무도 쓰지 않는 사진 경로를 돌려준다 (파일 삭제는 API 서버가 한다)
create function unreferenced_paths(p_paths text[]) returns text[]
language sql stable as $$
  select coalesce(array_agg(distinct p), '{}')
    from unnest(p_paths) p
   where p is not null
     and not exists (select 1 from spot_images where path = p)
     and not exists (select 1 from groups where cover_path = p);
$$;

-- 코스 완전 삭제: 해제(inactive) 상태에서 제목을 다시 입력해야 한다
create function delete_group(p_id uuid, p_confirm text) returns text[]
language plpgsql as $$
declare
  g       groups;
  v_paths text[];
begin
  select * into g from groups where id = p_id for update;
  if not found then
    raise exception '코스를 찾을 수 없습니다' using errcode = 'P0002';
  end if;
  if g.status <> 'inactive' then
    raise exception '해제된 코스만 완전히 삭제할 수 있습니다' using errcode = '22023';
  end if;
  if p_confirm is distinct from g.title then
    raise exception '입력한 제목이 코스 제목과 다릅니다' using errcode = '22023';
  end if;
  select array_agg(i.path) into v_paths
    from spot_images i join spots s on s.id = i.spot_id where s.group_id = p_id;
  v_paths := coalesce(v_paths, '{}') || g.cover_path;
  delete from groups where id = p_id;
  return unreferenced_paths(v_paths);
end $$;

-- 지점 완전 삭제: 해제(inactive) 상태에서 지점 번호를 다시 입력해야 한다
create function delete_spot(p_id uuid, p_confirm text) returns text[]
language plpgsql as $$
declare
  s       spots;
  v_paths text[];
begin
  select * into s from spots where id = p_id for update;
  if not found then
    raise exception '지점을 찾을 수 없습니다' using errcode = 'P0002';
  end if;
  if s.status <> 'inactive' then
    raise exception '해제된 지점만 완전히 삭제할 수 있습니다' using errcode = '22023';
  end if;
  if p_confirm is distinct from s.code then
    raise exception '입력한 번호가 지점 번호와 다릅니다' using errcode = '22023';
  end if;
  select array_agg(path) into v_paths from spot_images where spot_id = p_id;
  delete from spots where id = p_id;
  return unreferenced_paths(coalesce(v_paths, '{}'));
end $$;

-- 코스 복제: 새 코스는 draft. 사진 파일은 복사하지 않고 같은 파일을 함께 쓴다
-- (파일은 마지막으로 쓰는 행이 지워질 때 삭제된다)
create function duplicate_group(p_id uuid) returns uuid
language plpgsql as $$
declare
  v_new uuid;
  m     record;
  v_sid uuid;
begin
  insert into groups (title, summary, body, cover_path, status, sort_order, road_profile)
  select left(title, 92) || ' (복사본)', summary, body, cover_path, 'draft',
         (select coalesce(max(sort_order), 0) + 1 from groups), road_profile
    from groups where id = p_id
  returning id into v_new;
  if v_new is null then
    raise exception '코스를 찾을 수 없습니다' using errcode = 'P0002';
  end if;
  for m in select * from spots where group_id = p_id order by sort_order loop
    insert into spots (group_id, sort_order, code, name, summary, body, lat, lng,
                       enter_radius, exit_radius, cluster_key, status)
    values (v_new, m.sort_order, m.code, m.name, m.summary, m.body, m.lat, m.lng,
            m.enter_radius, m.exit_radius, m.cluster_key, m.status)
    returning id into v_sid;
    insert into spot_images (spot_id, path, caption, sort_order, width, height, bytes)
    select v_sid, path, caption, sort_order, width, height, bytes
      from spot_images where spot_id = m.id;
  end loop;
  return v_new;
end $$;

-- 앱용 공개 API -------------------------------------------------------------

create function api_version() returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'version', (select version from content_version where id = 1),
    'min_app_version', (select value from app_settings where key = 'min_app_version'));
$$;

-- 공개 코스와 그 안의 공개 지점, 사진, 경로만 담는다
create function api_bundle() returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'version', (select version from content_version where id = 1),
    'min_app_version', (select value from app_settings where key = 'min_app_version'),
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', g.id, 'title', g.title, 'summary', g.summary, 'body', g.body,
               'cover_path', g.cover_path, 'sort_order', g.sort_order, 'road_profile', g.road_profile,
               'spots', coalesce((
                  select jsonb_agg(jsonb_build_object(
                           'id', s.id, 'code', s.code, 'name', s.name,
                           'summary', s.summary, 'body', s.body,
                           'lat', s.lat, 'lng', s.lng,
                           'enter_radius', s.enter_radius, 'exit_radius', s.exit_radius,
                           'cluster_key', s.cluster_key, 'sort_order', s.sort_order,
                           'images', coalesce((
                              select jsonb_agg(jsonb_build_object(
                                       'path', i.path, 'caption', i.caption,
                                       'width', i.width, 'height', i.height)
                                     order by i.sort_order, i.created_at)
                                from spot_images i where i.spot_id = s.id), '[]'::jsonb))
                         order by s.sort_order)
                    from spots s where s.group_id = g.id and s.status = 'active'), '[]'::jsonb),
               'route_legs', coalesce((
                  select jsonb_agg(jsonb_build_object(
                           'from_spot', r.from_spot, 'to_spot', r.to_spot, 'path', r.path,
                           'distance_m', r.distance_m, 'duration_s', r.duration_s, 'status', r.status)
                         order by fs.sort_order)
                    from route_legs r
                    join spots fs on fs.id = r.from_spot
                    join spots ts on ts.id = r.to_spot
                   where r.group_id = g.id and fs.status = 'active' and ts.status = 'active'), '[]'::jsonb))
             order by g.sort_order, g.created_at)
        from groups g where g.status = 'active'), '[]'::jsonb));
$$;
