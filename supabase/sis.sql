-- =====================================================================
--  SIS – Databaza (Supabase / PostgreSQL)
--
--  SI TË PËRDORET:
--  Supabase → projekti juaj → SQL Editor → New query →
--  ngjisni GJITHË këtë skedar → Run.
--  Skedari mund të ekzekutohet përsëri pa humbur të dhëna.
--
--  SIGURIA:
--  * Tabelat janë të mbyllura (RLS pa politika) – shfletuesi nuk mund
--    t'i lexojë ose t'i ndryshojë drejtpërdrejt.
--  * Çdo veprim kalon përmes funksioneve sis_* që verifikojnë sesionin,
--    rolin dhe statusin e agjentit NË SERVER.
--  * Fjalëkalimet ruhen vetëm si hash (bcrypt).
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ---------------------------------------------------------------------
-- TABELAT
-- ---------------------------------------------------------------------
create table if not exists stores (
  id          serial primary key,
  name        text not null unique,
  code        text not null unique,
  inv_counter int  not null default 0,
  created_at  timestamptz not null default now()
);

create table if not exists users (
  id             serial primary key,
  username       text not null,
  password_hash  text not null,
  full_name      text not null default '',
  role           text not null check (role in ('office','agent')),
  store_id       int references stores(id),
  active         boolean not null default true,
  archived       boolean not null default false,
  deactivated_at timestamptz,
  created_at     timestamptz not null default now()
);
create unique index if not exists users_username_uq on users (lower(username));
-- Ekonomia mujore: çdo agjent ka periudhën e vet (p.sh. 01.01 – 01.02) dhe pikën e resetimit të pazarit
alter table users add column if not exists eco_from date;
alter table users add column if not exists eco_to date;
alter table users add column if not exists eco_reset_at timestamptz;

create table if not exists sessions (
  token          text primary key default encode(extensions.gen_random_bytes(32), 'hex'),
  user_id        int not null references users(id) on delete cascade,
  revoked        boolean not null default false,
  revoked_reason text,
  created_at     timestamptz not null default now(),
  last_seen      timestamptz not null default now()
);

create table if not exists login_attempts (
  id         bigserial primary key,
  username   text not null,
  ok         boolean not null,
  created_at timestamptz not null default now()
);

create table if not exists categories (
  id         serial primary key,
  name       text not null,
  archived   boolean not null default false,
  created_at timestamptz not null default now()
);

create table if not exists products (
  id          serial primary key,
  name        text not null,
  category_id int references categories(id) on delete set null,
  price_lek   numeric(12,2),
  price_eur   numeric(12,2),
  archived    boolean not null default false,
  created_at  timestamptz not null default now()
);

create table if not exists shifts (
  id           serial primary key,
  agent_id     int not null references users(id),
  store_id     int not null references stores(id),
  opened_at    timestamptz not null default now(),
  closed_at    timestamptz,
  expected_lek numeric(12,2),
  expected_eur numeric(12,2),
  counted_lek  numeric(12,2),
  counted_eur  numeric(12,2),
  totals       jsonb,
  note         text
);
create unique index if not exists shifts_one_open on shifts (agent_id) where closed_at is null;
alter table shifts add column if not exists auto_closed boolean not null default false;
alter table shifts add column if not exists closed_by_name text;  -- emri i punonjëses që mbylli turnin

-- ID-ja e ditës: krijohet kur mbyllet turni i parë i ditës (p.sh. 001-5Maji).
-- Turnet e tjera të së njëjtës ditë (maksimumi 3) bashkohen në të njëjtën ID.
create table if not exists sis_days (
  id         serial primary key,
  agent_id   int not null references users(id),
  store_id   int not null references stores(id),
  day        date not null,
  seq        int not null,
  code       text not null,
  created_at timestamptz not null default now(),
  unique (agent_id, day),
  unique (agent_id, seq)
);
alter table shifts add column if not exists day_id int references sis_days(id);
alter table shifts add column if not exists turn_no int;

create table if not exists invoices (
  id            serial primary key,
  number        text not null unique,
  store_id      int not null references stores(id),
  agent_id      int not null references users(id),
  shift_id      int references shifts(id),
  currency      text not null check (currency in ('LEK','EUR')),
  method        text not null check (method in ('cash','card')),
  total         numeric(12,2) not null,
  paid          numeric(12,2) not null,
  change_amount numeric(12,2) not null default 0,
  status        text not null default 'paguar' check (status in ('paguar','anuluar')),
  cancel_reason text,
  cancelled_at  timestamptz,
  cancelled_by  int references users(id),
  archived      boolean not null default false,
  created_at    timestamptz not null default now()
);

alter table invoices add column if not exists local_time text;  -- ora lokale e kompjuterit të agjentit

create table if not exists invoice_items (
  id          serial primary key,
  invoice_id  int not null references invoices(id),
  product_id  int references products(id) on delete set null,
  name        text not null,
  price       numeric(12,2) not null,
  qty         numeric(12,3) not null,
  line_total  numeric(12,2) not null
);

-- Libri financiar: çdo lëvizje parash (shitje, storno, pagesë +, pagesë −)
create table if not exists ledger (
  id         bigserial primary key,
  store_id   int not null references stores(id),
  user_id    int not null references users(id),
  shift_id   int references shifts(id),
  invoice_id int references invoices(id),
  kind       text not null check (kind in ('shitje','storno','hyrje','dalje')),
  method     text not null default 'cash' check (method in ('cash','card')),
  currency   text not null check (currency in ('LEK','EUR')),
  amount     numeric(12,2) not null,
  note       text,
  month      text not null default '',
  created_at timestamptz not null default now()
);
-- pagesat + / − të Zyrës lidhen me një agjent të vetëm (Ekonomia mujore)
alter table ledger add column if not exists agent_id int references users(id);
alter table ledger add column if not exists day_id int references sis_days(id);  -- pagesa i përket një ID-je
create index if not exists ledger_store_month on ledger (store_id, month);
create index if not exists ledger_created on ledger (created_at);
create index if not exists invoices_created on invoices (created_at);

create table if not exists month_closings (
  id         serial primary key,
  store_id   int not null references stores(id),
  month      text not null,
  closed_at  timestamptz not null default now(),
  closed_by  int references users(id),
  totals     jsonb not null,
  unique (store_id, month)
);

create table if not exists office_log (
  id         bigserial primary key,
  user_id    int references users(id) on delete set null,
  action     text not null,
  label      text not null,
  data       jsonb not null default '{}'::jsonb,
  undone     boolean not null default false,
  created_at timestamptz not null default now()
);

-- Hyrjet e ruajtura ("RUAJ HYRJEN"): ruhet vetëm hash-i i një kodi të rastësishëm, kurrë fjalëkalimi
create table if not exists saved_logins (
  token_hash text primary key,
  user_id    int not null references users(id) on delete cascade,
  created_at timestamptz not null default now(),
  last_used  timestamptz not null default now()
);

-- Cilësime të brendshme (p.sh. kodi i resetimit të pazarit, i ruajtur si hash)
create table if not exists sis_settings (
  key   text primary key,
  value text not null
);

create table if not exists sis_meta (
  key        text primary key,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- v10: EMRAT SIPAS DYQANIT dhe FURNIZIMI
-- ---------------------------------------------------------------------
-- Emër i veçantë i një produkti ose kategorie vetëm për një dyqan.
-- Nëse nuk ka rresht këtu, dyqani përdor emrin e përbashkët.
create table if not exists store_names (
  kind     text not null check (kind in ('product', 'category')),
  item_id  int  not null,
  store_id int  not null references stores(id) on delete cascade,
  name     text not null,
  primary key (kind, item_id, store_id)
);

-- Furnizimi: krejt i ndarë nga shitjet, Ekonomia dhe agjentët (vetëm Zyra)
create table if not exists suppliers (
  id   serial primary key,
  name text not null unique,
  sort int  not null default 0
);
create table if not exists supplies (
  id          serial primary key,
  supplier_id int not null references suppliers(id),
  day         date not null,
  amount      numeric(12,2) not null check (amount > 0),
  note        text,
  created_by  int references users(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index if not exists supplies_supplier_day on supplies (supplier_id, day);
-- v11: çdo lëvizje e furnitorit është furnizim (+ borxh), pagesë (− borxh) ose borxh fillestar
alter table supplies add column if not exists kind text not null default 'furnizim';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'supplies_kind_chk') then
    alter table supplies add constraint supplies_kind_chk check (kind in ('furnizim', 'pagese', 'borxh'));
  end if;
end $$;
-- v12: çmimi i një produkti vetëm për një dyqan
create table if not exists store_prices (
  item_id   int not null references products(id) on delete cascade,
  store_id  int not null references stores(id) on delete cascade,
  price_lek numeric(12,2) not null check (price_lek >= 0),
  primary key (item_id, store_id)
);
-- v12: "Borxhe të tjera" – persona nga të cilët dyqani ka marrë borxh (përdor të njëjtat tabela si furnitorët)
alter table suppliers add column if not exists type text not null default 'furnitor';
alter table suppliers add column if not exists currency text not null default 'EUR';
-- v12: MUJORE – raportet mujore të ruajtura nga Ekonomia (kopje e shifrave, mbetet edhe pasi fshihen ID-të)
create table if not exists monthly_reports (
  id         serial primary key,
  agent_id   int not null references users(id),
  title      text not null,
  data       jsonb not null,
  created_by int references users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table sis_days add column if not exists monthly_id int;  -- ID-ja e transferuar në Mujore
insert into suppliers (name, sort) values ('Fatoni', 1), ('Malli i Fushë Kosovës', 2), ('Turqia', 3) on conflict (name) do nothing;

-- ---------------------------------------------------------------------
-- TË DHËNAT FILLESTARE
-- ---------------------------------------------------------------------
insert into stores (name, code) values ('5 Maji', '5M') on conflict do nothing;
insert into stores (name, code) values ('Myslymshyri', 'MY') on conflict do nothing;

-- Përdoruesi i Zyrës: office / 1234  (ndryshojeni pas hyrjes së parë!)
insert into users (username, password_hash, full_name, role)
select 'office', extensions.crypt('1234', extensions.gen_salt('bf')), 'Zyra', 'office'
where not exists (select 1 from users where lower(username) = 'office');

-- Kodi i resetimit të pazarit: 1234 (ndryshohet te Cilësimet)
insert into sis_settings (key, value)
select 'reset_pin', extensions.crypt('1234', extensions.gen_salt('bf'))
where not exists (select 1 from sis_settings where key = 'reset_pin');

-- Kategoritë e veshjeve dhe produktet 490 – 4 990 LEK (krijohen vetëm një herë)
do $$
begin
  if not exists (select 1 from sis_meta where key = 'seed_veshje') then
    insert into categories (name)
    select c from unnest(array['Fustane','Triko','Bluza','Komplete','Pantallona','Fundet','Xhaketa','Pallto','Këmisha','Sete sportive'])
         with ordinality t(c, n)
    where not exists (select 1 from categories x where lower(x.name) = lower(t.c))
    order by n;
    insert into products (name, category_id, price_lek)
    select c.name || ' ' || p, c.id, p
    from categories c cross join generate_series(490, 4990, 500) p
    where c.name in ('Fustane','Triko','Bluza','Komplete','Pantallona','Fundet','Xhaketa','Pallto','Këmisha','Sete sportive')
      and not exists (select 1 from products x where lower(x.name) = lower(c.name || ' ' || p));
    insert into sis_meta (key) values ('seed_veshje');
  end if;
  -- çmimet 490, 590, 690 … 4 990 LEK në çdo kategori veshjesh
  if not exists (select 1 from sis_meta where key = 'seed_veshje_100') then
    insert into products (name, category_id, price_lek)
    select c.name || ' ' || p, c.id, p
    from categories c cross join generate_series(490, 4990, 100) p
    where c.name in ('Fustane','Triko','Bluza','Komplete','Pantallona','Fundet','Xhaketa','Pallto','Këmisha','Sete sportive')
      and not exists (select 1 from products x where lower(x.name) = lower(c.name || ' ' || p));
    insert into sis_meta (key) values ('seed_veshje_100');
  end if;
end $$;

-- ---------------------------------------------------------------------
-- FUNKSIONE NDIHMËSE (të brendshme, jo të aksesueshme nga shfletuesi)
-- ---------------------------------------------------------------------
create or replace function _sis_month(ts timestamptz) returns text
language sql stable as $$ select to_char(ts at time zone 'Europe/Tirane', 'YYYY-MM') $$;

create or replace function _sis_day_start(d date) returns timestamptz
language sql stable as $$ select d::timestamp at time zone 'Europe/Tirane' $$;

create or replace function _sis_today() returns date
language sql stable as $$ select (now() at time zone 'Europe/Tirane')::date $$;

create or replace function _sis_user_json(u users) returns jsonb
language sql stable as $$
  select jsonb_build_object('id', u.id, 'username', u.username, 'full_name', u.full_name,
    'role', u.role, 'store_id', u.store_id,
    'store_name', (select name from stores where id = u.store_id))
$$;

-- Verifikon sesionin. Hedh SIS_SESSION ose SIS_SUSPENDED kur nuk lejohet.
create or replace function _sis_auth(p_token text, p_role text default null)
returns users language plpgsql security definer set search_path = public, extensions as $$
declare s sessions; u users;
begin
  select * into s from sessions where token = p_token;
  if s.token is null then raise exception 'SIS_SESSION'; end if;
  select * into u from users where id = s.user_id;
  if u.role = 'agent' and (not u.active or u.archived) then raise exception 'SIS_SUSPENDED'; end if;
  if s.revoked or s.last_seen < now() - interval '12 hours' then raise exception 'SIS_SESSION'; end if;
  if p_role is not null and u.role <> p_role then raise exception 'Nuk keni leje për këtë veprim.'; end if;
  if p_role = 'agent' and u.store_id is null then raise exception 'Agjenti nuk ka dyqan të caktuar.'; end if;
  update sessions set last_seen = now() where token = p_token;
  perform _sis_autoclose();
  return u;
end $$;

-- Totalet sipas monedhës për një filtër të caktuar
create or replace function _sis_totals(p_store int, p_from timestamptz, p_to timestamptz,
                                       p_shift int default null, p_user int default null)
returns jsonb language sql stable as $$
  select jsonb_object_agg(cur, obj) from (
    select c.cur, jsonb_build_object(
      'shitje', coalesce(sum(l.amount) filter (where l.kind = 'shitje'), 0),
      'storno', coalesce(-sum(l.amount) filter (where l.kind = 'storno'), 0),
      'hyrje',  coalesce(sum(l.amount) filter (where l.kind = 'hyrje'), 0),
      'dalje',  coalesce(-sum(l.amount) filter (where l.kind = 'dalje'), 0),
      'neto',   coalesce(sum(l.amount), 0),
      'kesh',   coalesce(sum(l.amount) filter (where l.method = 'cash'), 0),
      'karte',  coalesce(sum(l.amount) filter (where l.method = 'card'), 0)) as obj
    from (values ('LEK'), ('EUR')) c(cur)
    left join ledger l on l.currency = c.cur
      and (p_store is null or l.store_id = p_store)
      and (p_from  is null or l.created_at >= p_from)
      and (p_to    is null or l.created_at <  p_to)
      and (p_shift is null or l.shift_id = p_shift)
      and (p_user  is null or l.user_id = p_user)
    group by c.cur) t
$$;

-- Totalet e një muaji (me gjendjen e hapjes dhe mbylljes)
create or replace function _sis_month_totals(p_store int, p_month text) returns jsonb
language sql stable as $$
  select jsonb_object_agg(cur, obj) || jsonb_build_object('fatura',
    (select count(*) from invoices i where i.store_id = p_store and i.status = 'paguar'
       and _sis_month(i.created_at) = p_month))
  from (
    select c.cur, jsonb_build_object(
      'hapje',  coalesce(sum(l.amount) filter (where l.month < p_month), 0),
      'shitje', coalesce(sum(l.amount) filter (where l.month = p_month and l.kind = 'shitje'), 0),
      'storno', coalesce(-sum(l.amount) filter (where l.month = p_month and l.kind = 'storno'), 0),
      'hyrje',  coalesce(sum(l.amount) filter (where l.month = p_month and l.kind = 'hyrje'), 0),
      'dalje',  coalesce(-sum(l.amount) filter (where l.month = p_month and l.kind = 'dalje'), 0),
      'neto',   coalesce(sum(l.amount) filter (where l.month = p_month), 0),
      'kesh',   coalesce(sum(l.amount) filter (where l.month = p_month and l.method = 'cash'), 0),
      'karte',  coalesce(sum(l.amount) filter (where l.month = p_month and l.method = 'card'), 0),
      'mbyllje', coalesce(sum(l.amount) filter (where l.month <= p_month), 0)) as obj
    from (values ('LEK'), ('EUR')) c(cur)
    left join ledger l on l.currency = c.cur and l.store_id = p_store
    group by c.cur) t
$$;

create or replace function _sis_open_shift(u users) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare v int;
begin
  select id into v from shifts where agent_id = u.id and closed_at is null;
  if v is null then
    if (select count(*) from shifts where agent_id = u.id
          and (opened_at at time zone 'Europe/Tirane')::date = _sis_today()) >= 3 then
      raise exception 'Sot janë mbyllur 3 turne (maksimumi). Shitjet vazhdojnë nesër.';
    end if;
    insert into shifts (agent_id, store_id) values (u.id, u.store_id)
    on conflict do nothing returning id into v;
    if v is null then select id into v from shifts where agent_id = u.id and closed_at is null; end if;
  end if;
  return v;
end $$;

-- Mbyll një turn dhe e lidh me ID-në e ditës (e krijon nëse është turni i parë i ditës)
create or replace function _sis_finish_shift(p_shift int, p_name text, p_closed timestamptz, p_auto boolean) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare sh shifts; v_day date; v_did int; v_seq int; v_tot jsonb;
begin
  select * into sh from shifts where id = p_shift;
  v_day := (sh.opened_at at time zone 'Europe/Tirane')::date;
  select id into v_did from sis_days where agent_id = sh.agent_id and day = v_day;
  if v_did is null then
    select coalesce(max(seq), 0) + 1 into v_seq from sis_days where agent_id = sh.agent_id;
    insert into sis_days (agent_id, store_id, day, seq, code)
    values (sh.agent_id, sh.store_id, v_day, v_seq,
            lpad(v_seq::text, 3, '0') || '-' || replace((select name from stores where id = sh.store_id), ' ', ''))
    returning id into v_did;
  end if;
  v_tot := _sis_totals(null, null, null, sh.id, null);
  update shifts set
    closed_at = coalesce(closed_at, p_closed), closed_by_name = coalesce(closed_by_name, p_name), auto_closed = auto_closed or p_auto,
    totals = coalesce(totals, v_tot),
    expected_lek = (v_tot -> 'LEK' ->> 'kesh')::numeric, expected_eur = (v_tot -> 'EUR' ->> 'kesh')::numeric,
    day_id = v_did,
    turn_no = (select count(*) + 1 from shifts x where x.day_id = v_did and x.id <> sh.id)
  where id = sh.id;
end $$;

create or replace function _sis_invoice_json(p_id int) returns jsonb
language sql stable as $$
  select to_jsonb(i) || jsonb_build_object(
    'store_name', s.name,
    'agent_name', coalesce(nullif(a.full_name, ''), a.username),
    'items', coalesce((select jsonb_agg(to_jsonb(ii) order by ii.id) from invoice_items ii where ii.invoice_id = i.id), '[]'::jsonb))
  from invoices i join stores s on s.id = i.store_id join users a on a.id = i.agent_id
  where i.id = p_id
$$;

create or replace function _sis_shift_json(p_id int) returns jsonb
language sql stable as $$
  select to_jsonb(sh) || jsonb_build_object(
    'store_name', s.name,
    'agent_name', coalesce(nullif(a.full_name, ''), a.username),
    'invoice_count', (select count(*) from invoices i where i.shift_id = sh.id and i.status = 'paguar'),
    'totals', coalesce(sh.totals, _sis_totals(null, null, null, sh.id, null)))
  from shifts sh join stores s on s.id = sh.store_id join users a on a.id = sh.agent_id
  where sh.id = p_id
$$;

-- Mbyllja automatike në ora 00:00: çdo turn i hapur nga një ditë e kaluar
-- mbyllet me orën 00:00 të ditës pasardhëse (nëse agjenti harron ta mbyllë).
create or replace function _sis_autoclose() returns void
language plpgsql security definer set search_path = public, extensions as $$
declare r record;
begin
  for r in select id, opened_at from shifts where closed_at is null and opened_at < _sis_day_start(_sis_today()) order by id loop
    perform _sis_finish_shift(r.id, 'Automatik 00:00',
            _sis_day_start((r.opened_at at time zone 'Europe/Tirane')::date + 1), true);
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- MBROJTJA E TË DHËNAVE FINANCIARE (triggers)
-- ---------------------------------------------------------------------
create or replace function _sis_ledger_before_insert() returns trigger
language plpgsql as $$
begin
  new.month := _sis_month(coalesce(new.created_at, now()));
  if exists (select 1 from month_closings where store_id = new.store_id and month = new.month) then
    raise exception 'Muaji % është i mbyllur për këtë dyqan. Nuk lejohen veprime të reja financiare.', new.month;
  end if;
  return new;
end $$;

create or replace function _sis_block_change() returns trigger
language plpgsql as $$
begin
  -- lejohet vetëm brenda funksioneve të Zyrës (fshirje / zhbërje me regjistrim në historik)
  if current_setting('sis.allow_change', true) = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  raise exception 'Të dhënat financiare nuk mund të fshihen ose ndryshohen. Përdorni anulimin (storno) ose arkivimin.';
end $$;

create or replace function _sis_items_before_update() returns trigger
language plpgsql as $$
begin
  -- lejohet vetëm shkëputja nga produkti i fshirë (product_id → null)
  if (new.invoice_id, new.name, new.price, new.qty, new.line_total)
     is distinct from (old.invoice_id, old.name, old.price, old.qty, old.line_total) then
    raise exception 'Rreshtat e faturave nuk mund të ndryshohen.';
  end if;
  return new;
end $$;

drop trigger if exists ledger_bi on ledger;
create trigger ledger_bi before insert on ledger for each row execute function _sis_ledger_before_insert();
drop trigger if exists ledger_block on ledger;
create trigger ledger_block before update or delete on ledger for each row execute function _sis_block_change();
drop trigger if exists invoices_block on invoices;
create trigger invoices_block before delete on invoices for each row execute function _sis_block_change();
drop trigger if exists items_block on invoice_items;
create trigger items_block before delete on invoice_items for each row execute function _sis_block_change();
drop trigger if exists items_bu on invoice_items;
create trigger items_bu before update on invoice_items for each row execute function _sis_items_before_update();
drop trigger if exists closings_block on month_closings;
create trigger closings_block before update or delete on month_closings for each row execute function _sis_block_change();

-- ---------------------------------------------------------------------
-- API: HYRJA / SESIONI
-- ---------------------------------------------------------------------
drop function if exists sis_login(text, text);
create or replace function sis_login(p_username text, p_password text, p_remember boolean default false) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_token text; v_fails int; v_rt text; v_name text := lower(trim(coalesce(p_username, '')));
begin
  select count(*) into v_fails from login_attempts
   where username = v_name and not ok and created_at > now() - interval '5 minutes';
  if v_fails >= 5 then
    return jsonb_build_object('status', 'error', 'message', 'Shumë tentativa të gabuara. Provoni përsëri pas 5 minutash.');
  end if;

  select * into u from users where lower(username) = v_name;
  if u.id is null or u.password_hash <> crypt(coalesce(p_password, ''), u.password_hash) then
    insert into login_attempts (username, ok) values (v_name, false);
    return jsonb_build_object('status', 'error', 'message', 'Emri i përdoruesit ose fjalëkalimi është i gabuar.');
  end if;
  insert into login_attempts (username, ok) values (v_name, true);

  if u.role = 'agent' and (not u.active or u.archived) then
    insert into sessions (user_id, revoked, revoked_reason) values (u.id, true, 'suspended') returning token into v_token;
    return jsonb_build_object('status', 'suspended', 'token', v_token);
  end if;

  insert into sessions (user_id) values (u.id) returning token into v_token;
  if coalesce(p_remember, false) then
    v_rt := encode(gen_random_bytes(32), 'hex');
    insert into saved_logins (token_hash, user_id) values (encode(digest(v_rt, 'sha256'), 'hex'), u.id);
  end if;
  return jsonb_build_object('status', 'ok', 'token', v_token, 'user', _sis_user_json(u), 'remember', v_rt);
end $$;

-- Hyrje me një klikim nga një pajisje ku është ruajtur hyrja
create or replace function sis_login_saved(p_remember text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_token text; v_hash text := encode(digest(coalesce(p_remember, ''), 'sha256'), 'hex');
begin
  select usr.* into u from saved_logins sl join users usr on usr.id = sl.user_id
   where sl.token_hash = v_hash and sl.last_used > now() - interval '180 days';
  if u.id is null then
    return jsonb_build_object('status', 'error', 'message', 'Hyrja e ruajtur nuk vlen më. Hyni me fjalëkalim.');
  end if;
  if u.role = 'agent' and (not u.active or u.archived) then
    insert into sessions (user_id, revoked, revoked_reason) values (u.id, true, 'suspended') returning token into v_token;
    return jsonb_build_object('status', 'suspended', 'token', v_token);
  end if;
  update saved_logins set last_used = now() where token_hash = v_hash;
  insert into sessions (user_id) values (u.id) returning token into v_token;
  return jsonb_build_object('status', 'ok', 'token', v_token, 'user', _sis_user_json(u));
end $$;

create or replace function sis_forget_login(p_remember text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from saved_logins where token_hash = encode(digest(coalesce(p_remember, ''), 'sha256'), 'hex');
  return true;
end $$;

-- Kontrollohet çdo pak sekonda nga çdo skedë e hapur e shfletuesit
create or replace function sis_check(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare s sessions; u users;
begin
  select * into s from sessions where token = p_token;
  if s.token is null then return jsonb_build_object('status', 'invalid'); end if;
  select * into u from users where id = s.user_id;
  if u.role = 'agent' and (not u.active or u.archived) then
    return jsonb_build_object('status', 'suspended');
  end if;
  if s.revoked or s.last_seen < now() - interval '12 hours' then
    delete from sessions where token = p_token;
    return jsonb_build_object('status', 'invalid');
  end if;
  update sessions set last_seen = now() where token = p_token;
  return jsonb_build_object('status', 'ok', 'user', _sis_user_json(u));
end $$;

create or replace function sis_logout(p_token text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from sessions where token = p_token and not revoked;
  return true;
end $$;

create or replace function sis_change_password(p_token text, p_old text, p_new text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token);
  if u.password_hash <> crypt(coalesce(p_old, ''), u.password_hash) then
    raise exception 'Fjalëkalimi aktual është i gabuar.';
  end if;
  if length(coalesce(p_new, '')) < 4 then
    raise exception 'Fjalëkalimi i ri duhet të ketë të paktën 4 karaktere.';
  end if;
  update users set password_hash = crypt(p_new, gen_salt('bf')) where id = u.id;
  delete from sessions where user_id = u.id and token <> p_token;
  delete from saved_logins where user_id = u.id;
  return true;
end $$;

create or replace function sis_catalog(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token);
  return jsonb_build_object(
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', c.id,
                      'name', coalesce(n.name, c.name)) order by c.id)
                    from categories c left join store_names n on n.kind = 'category' and n.item_id = c.id and n.store_id = u.store_id
                    where not c.archived), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', coalesce(n.name, p.name), 'category_id', p.category_id,
                      'price_lek', coalesce(sp.price_lek, p.price_lek), 'price_eur', p.price_eur)
                      order by coalesce(sp.price_lek, p.price_lek) nulls last, coalesce(n.name, p.name))
                    from products p
                    left join store_names n on n.kind = 'product' and n.item_id = p.id and n.store_id = u.store_id
                    left join store_prices sp on sp.item_id = p.id and sp.store_id = u.store_id
                    where not p.archived), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- API: AGJENTI (shitja, faturat, pagesat, turni)
-- ---------------------------------------------------------------------
drop function if exists sis_create_invoice(text, jsonb, text, text, numeric);
create or replace function sis_create_invoice(p_token text, p_items jsonb, p_currency text, p_method text, p_paid numeric, p_local_time text default null)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare
  u users; p products; it jsonb; v_qty numeric; v_price numeric; v_line numeric;
  v_total numeric := 0; v_lines jsonb := '[]'::jsonb; v_paid numeric;
  v_shift int; v_code text; v_n int; v_inv int; v_number text;
begin
  u := _sis_auth(p_token, 'agent');
  if p_currency is distinct from 'LEK' then raise exception 'Shitja bëhet vetëm në LEK.'; end if;
  if p_method is distinct from 'cash' then raise exception 'Pagesa pranohet vetëm me kesh.'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then
    raise exception 'Shporta është bosh.';
  end if;

  for it in select * from jsonb_array_elements(p_items) loop
    v_qty := (it ->> 'qty')::numeric;
    if v_qty is null or v_qty <= 0 or v_qty > 100000 then raise exception 'Sasi e pavlefshme.'; end if;
    select * into p from products where id = (it ->> 'product_id')::int and not archived;
    if p.id is null then raise exception 'Një produkt nuk ekziston më ose është arkivuar. Rifreskoni faqen.'; end if;
    p.name := coalesce((select name from store_names where kind = 'product' and item_id = p.id and store_id = u.store_id), p.name);
    p.price_lek := coalesce((select price_lek from store_prices where item_id = p.id and store_id = u.store_id), p.price_lek);
    v_price := case when p_currency = 'LEK' then p.price_lek else p.price_eur end;
    if v_price is null then raise exception 'Produkti "%" nuk ka çmim në %.', p.name, p_currency; end if;
    v_line := round(v_price * v_qty, 2);
    v_total := v_total + v_line;
    v_lines := v_lines || jsonb_build_object('product_id', p.id, 'name', p.name, 'price', v_price, 'qty', v_qty, 'line_total', v_line);
  end loop;

  if p_method = 'cash' then
    v_paid := coalesce(p_paid, v_total);
    if v_paid < v_total then raise exception 'Shuma e marrë është më e vogël se totali.'; end if;
  else
    v_paid := v_total;
  end if;

  v_shift := _sis_open_shift(u);
  update stores set inv_counter = inv_counter + 1 where id = u.store_id returning code, inv_counter into v_code, v_n;
  v_number := v_code || '-' || to_char(now() at time zone 'Europe/Tirane', 'YYYY') || '-' || lpad(v_n::text, 6, '0');

  insert into invoices (number, store_id, agent_id, shift_id, currency, method, total, paid, change_amount, local_time)
  values (v_number, u.store_id, u.id, v_shift, p_currency, p_method, v_total, v_paid, v_paid - v_total, left(nullif(trim(coalesce(p_local_time, '')), ''), 40))
  returning id into v_inv;

  insert into invoice_items (invoice_id, product_id, name, price, qty, line_total)
  select v_inv, (x ->> 'product_id')::int, x ->> 'name', (x ->> 'price')::numeric, (x ->> 'qty')::numeric, (x ->> 'line_total')::numeric
  from jsonb_array_elements(v_lines) x;

  insert into ledger (store_id, user_id, shift_id, invoice_id, kind, method, currency, amount, note)
  values (u.store_id, u.id, v_shift, v_inv, 'shitje', p_method, p_currency, v_total, 'Fatura ' || v_number);

  return _sis_invoice_json(v_inv);
end $$;

create or replace function sis_get_invoice(p_token text, p_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token);
  if not exists (select 1 from invoices where id = p_id and (u.role = 'office' or agent_id = u.id)) then
    raise exception 'Fatura nuk u gjet.';
  end if;
  return _sis_invoice_json(p_id);
end $$;

create or replace function sis_my_invoices(p_token text, p_date date) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; d date := coalesce(p_date, _sis_today());
begin
  u := _sis_auth(p_token, 'agent');
  return coalesce((select jsonb_agg(to_jsonb(i) order by i.id desc) from invoices i
                   where i.agent_id = u.id and i.created_at >= _sis_day_start(d) and i.created_at < _sis_day_start(d + 1)),
                  '[]'::jsonb);
end $$;

create or replace function sis_agent_overview(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_shift int;
begin
  u := _sis_auth(p_token, 'agent');
  select id into v_shift from shifts where agent_id = u.id and closed_at is null;
  return jsonb_build_object(
    'shift', case when v_shift is null then null else _sis_shift_json(v_shift) end,
    'invoices', coalesce((select jsonb_agg(to_jsonb(i) order by i.id desc) from invoices i
                          where i.shift_id = v_shift), '[]'::jsonb),
    'items_sold', coalesce((select sum(ii.qty) from invoice_items ii join invoices i on i.id = ii.invoice_id
                            where i.shift_id = v_shift and i.status = 'paguar'), 0),
    'top', coalesce((select jsonb_agg(x order by x.qty desc, x.total desc) from (
              select ii.name, sum(ii.qty) qty, sum(ii.line_total) total
              from invoice_items ii join invoices i on i.id = ii.invoice_id
              where i.shift_id = v_shift and i.status = 'paguar' group by ii.name) x), '[]'::jsonb),
    'last_closed', null);
end $$;

-- Pagesë + (hyrje) ose − (dalje) – vetëm nga Zyra.
create or replace function sis_add_payment(p_token text, p_store_id int, p_kind text, p_currency text, p_amount numeric, p_note text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u users; r ledger;
begin
  u := _sis_auth(p_token);
  if u.role = 'agent' then raise exception 'Pagesat + / − regjistrohen vetëm nga Zyra.'; end if;
  if p_kind is null or p_kind not in ('hyrje', 'dalje') then raise exception 'Lloj pagese i pavlefshëm.'; end if;
  if p_currency is null or p_currency not in ('LEK', 'EUR') then raise exception 'Monedhë e pavlefshme.'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Shuma duhet të jetë më e madhe se zero.'; end if;
  if coalesce(trim(p_note), '') = '' then raise exception 'Shkruani përshkrimin e pagesës.'; end if;
  if p_store_id is null or not exists (select 1 from stores where id = p_store_id) then raise exception 'Zgjidhni dyqanin.'; end if;
  insert into ledger (store_id, user_id, kind, method, currency, amount, note)
  values (p_store_id, u.id, p_kind, 'cash', p_currency,
          case when p_kind = 'dalje' then -round(p_amount, 2) else round(p_amount, 2) end, trim(p_note))
  returning * into r;
  perform _sis_log(u, 'payment', format('Pagesë %s %s %s – %s', case when p_kind = 'hyrje' then '+' else '−' end,
                   round(p_amount, 2), p_currency, trim(p_note)), jsonb_build_object('ledger_id', r.id));
  return to_jsonb(r);
end $$;

drop function if exists sis_close_shift(text, numeric, numeric, text);
-- Mbyllja e turnit: kërkohet emri i punonjëses që po e mbyll
create or replace function sis_close_shift(p_token text, p_name text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_shift int; v_name text := trim(coalesce(p_name, ''));
begin
  u := _sis_auth(p_token, 'agent');
  if length(v_name) < 2 then raise exception 'Shkruani emrin tuaj për të mbyllur turnin.'; end if;
  select id into v_shift from shifts where agent_id = u.id and closed_at is null for update;
  if v_shift is null then raise exception 'Nuk keni turn të hapur. Turni hapet automatikisht me shitjen e parë.'; end if;
  perform _sis_finish_shift(v_shift, v_name, now(), false);
  return _sis_shift_json(v_shift);
end $$;

-- ---------------------------------------------------------------------
-- API: ZYRA – të dhënat bazë dhe paneli
-- ---------------------------------------------------------------------
create or replace function sis_office_data(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return jsonb_build_object(
    'stores', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'code', s.code) order by s.id) from stores s), '[]'::jsonb),
    'agents', coalesce((select jsonb_agg(jsonb_build_object(
        'id', a.id, 'username', a.username, 'full_name', a.full_name, 'store_id', a.store_id,
        'active', a.active, 'archived', a.archived, 'created_at', a.created_at, 'deactivated_at', a.deactivated_at,
        'online', exists (select 1 from sessions x where x.user_id = a.id and not x.revoked and x.last_seen > now() - interval '1 minute'),
        'has_records', exists (select 1 from invoices i where i.agent_id = a.id)
                    or exists (select 1 from ledger l where l.user_id = a.id)
                    or exists (select 1 from shifts sh where sh.agent_id = a.id))
        order by a.full_name, a.username) from users a where a.role = 'agent'), '[]'::jsonb),
    'categories', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'archived', c.archived,
        'product_count', (select count(*) from products p where p.category_id = c.id)) order by c.name) from categories c), '[]'::jsonb),
    'products', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'category_id', p.category_id,
        'price_lek', p.price_lek, 'price_eur', p.price_eur, 'archived', p.archived,
        'sold', exists (select 1 from invoice_items ii where ii.product_id = p.id)) order by p.name) from products p), '[]'::jsonb),
    'names', coalesce((select jsonb_agg(jsonb_build_object('kind', n.kind, 'item_id', n.item_id, 'store_id', n.store_id, 'name', n.name))
        from store_names n), '[]'::jsonb),
    'prices', coalesce((select jsonb_agg(jsonb_build_object('item_id', x.item_id, 'store_id', x.store_id, 'price_lek', x.price_lek))
        from store_prices x), '[]'::jsonb));
end $$;

create or replace function sis_dashboard(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_day timestamptz := _sis_day_start(_sis_today());
        v_month timestamptz := _sis_day_start(date_trunc('month', _sis_today())::date);
begin
  u := _sis_auth(p_token, 'office');
  return jsonb_build_object(
    'stores', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name,
                 'today', _sis_totals(s.id, v_day, null),
                 'month', _sis_totals(s.id, v_month, null),
                 'balance', _sis_totals(s.id, null, null),
                 'invoices_today', (select count(*) from invoices i where i.store_id = s.id and i.status = 'paguar' and i.created_at >= v_day))
               order by s.id) from stores s),
    'agents_active', (select count(*) from users where role = 'agent' and active and not archived),
    'agents_inactive', (select count(*) from users where role = 'agent' and not active and not archived),
    'agents_online', (select count(distinct x.user_id) from sessions x join users a on a.id = x.user_id
                      where a.role = 'agent' and not x.revoked and x.last_seen > now() - interval '1 minute'),
    'top_today', coalesce((select jsonb_agg(x order by x.qty desc, x.total desc) from (
                 select ii.name, sum(ii.qty) qty, sum(ii.line_total) total, string_agg(distinct s.name, ', ') stores
                 from invoice_items ii join invoices i on i.id = ii.invoice_id join stores s on s.id = i.store_id
                 where i.status = 'paguar' and i.currency = 'LEK' and i.created_at >= v_day
                 group by ii.name order by 2 desc, 3 desc limit 15) x), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(r order by r.id desc) from (
                 select i.id, i.number, i.created_at, i.currency, i.total, i.status, i.method, s.name store_name,
                        coalesce(nullif(a.full_name, ''), a.username) agent_name
                 from invoices i join stores s on s.id = i.store_id join users a on a.id = i.agent_id
                 order by i.id desc limit 10) r), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------
-- API: ZYRA – agjentët
-- ---------------------------------------------------------------------
create or replace function sis_save_agent(p_token text, p_id int, p_username text, p_full_name text, p_store_id int, p_password text)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_user text := lower(trim(coalesce(p_username, ''))); v_id int; v_old jsonb;
begin
  u := _sis_auth(p_token, 'office');
  if v_user !~ '^[a-z0-9._-]{3,30}$' then
    raise exception 'Emri i përdoruesit duhet të ketë 3–30 karaktere (shkronja pa theks, numra, . _ -).';
  end if;
  if p_store_id is null or not exists (select 1 from stores where id = p_store_id) then
    raise exception 'Zgjidhni dyqanin e agjentit.';
  end if;
  if exists (select 1 from users where lower(username) = v_user and id is distinct from p_id) then
    raise exception 'Ky emër përdoruesi ekziston tashmë.';
  end if;
  if p_id is null then
    if length(coalesce(p_password, '')) < 4 then raise exception 'Fjalëkalimi duhet të ketë të paktën 4 karaktere.'; end if;
    insert into users (username, password_hash, full_name, role, store_id)
    values (v_user, crypt(p_password, gen_salt('bf')), trim(coalesce(p_full_name, '')), 'agent', p_store_id)
    returning id into v_id;
    perform _sis_log(u, 'create_agent', 'Agjent i ri: ' || v_user, jsonb_build_object('id', v_id));
  else
    select to_jsonb(x) - 'password_hash' into v_old from users x where id = p_id and role = 'agent';
    if v_old is null then raise exception 'Agjenti nuk u gjet.'; end if;
    update users set username = v_user, full_name = trim(coalesce(p_full_name, '')), store_id = p_store_id where id = p_id;
    if coalesce(p_password, '') <> '' then
      if length(p_password) < 4 then raise exception 'Fjalëkalimi duhet të ketë të paktën 4 karaktere.'; end if;
      update users set password_hash = crypt(p_password, gen_salt('bf')) where id = p_id;
      delete from sessions where user_id = p_id and not revoked;
      delete from saved_logins where user_id = p_id;
    end if;
    v_id := p_id;
    perform _sis_log(u, 'edit_agent', 'Ndryshim agjenti: ' || v_user, jsonb_build_object('old', v_old));
  end if;
  return v_id;
end $$;

-- ÇAKTIVO / AKTIVO AGJENTIN – efekt i menjëhershëm
create or replace function sis_set_agent_active(p_token text, p_id int, p_active boolean) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; a users;
begin
  u := _sis_auth(p_token, 'office');
  select * into a from users where id = p_id and role = 'agent';
  if a.id is null then raise exception 'Agjenti nuk u gjet.'; end if;
  if p_active and a.archived then raise exception 'Agjenti është i arkivuar. Riktheni nga Arkivi fillimisht.'; end if;
  perform _sis_set_active(p_id, p_active);
  perform _sis_log(u, 'agent_active', (case when p_active then 'AKTIVO AGJENTIN: ' else 'ÇAKTIVO AGJENTIN: ' end) || a.username,
                   jsonb_build_object('id', p_id, 'active', p_active));
  return true;
end $$;

-- ---------------------------------------------------------------------
-- API: ZYRA – kategoritë, produktet, dyqanet
-- ---------------------------------------------------------------------
create or replace function sis_save_category(p_token text, p_id int, p_name text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_old jsonb; v_names jsonb;
begin
  u := _sis_auth(p_token, 'office');
  if coalesce(trim(p_name), '') = '' then raise exception 'Shkruani emrin e kategorisë.'; end if;
  if p_id is null then
    insert into categories (name) values (trim(p_name)) returning id into v_id;
    perform _sis_log(u, 'create_category', 'Kategori e re: ' || trim(p_name), jsonb_build_object('id', v_id));
  else
    select to_jsonb(c) into v_old from categories c where id = p_id;
    if v_old is null then raise exception 'Kategoria nuk u gjet.'; end if;
    select coalesce(jsonb_agg(to_jsonb(n)), '[]'::jsonb) into v_names from store_names n where kind = 'category' and item_id = p_id;
    update categories set name = trim(p_name) where id = p_id returning id into v_id;
    delete from store_names where kind = 'category' and item_id = p_id;   -- emri i ri vlen për të gjitha dyqanet
    perform _sis_log(u, 'edit_category', 'Ndryshim kategorie (të gjitha dyqanet): ' || trim(p_name),
                     jsonb_build_object('old', v_old, 'old_names', v_names));
  end if;
  return v_id;
end $$;

create or replace function sis_save_product(p_token text, p_id int, p_name text, p_category_id int, p_price_lek numeric, p_price_eur numeric)
returns int language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_old jsonb; v_names jsonb; v_prices jsonb;
begin
  u := _sis_auth(p_token, 'office');
  if coalesce(trim(p_name), '') = '' then raise exception 'Shkruani emrin e produktit.'; end if;
  if p_price_lek is null and p_price_eur is null then raise exception 'Vendosni çmimin e produktit.'; end if;
  if coalesce(p_price_lek, 0) < 0 or coalesce(p_price_eur, 0) < 0 then raise exception 'Çmimi nuk mund të jetë negativ.'; end if;
  if p_category_id is not null and not exists (select 1 from categories where id = p_category_id) then
    raise exception 'Kategoria nuk u gjet.';
  end if;
  if p_id is null then
    insert into products (name, category_id, price_lek, price_eur)
    values (trim(p_name), p_category_id, p_price_lek, p_price_eur) returning id into v_id;
    perform _sis_log(u, 'create_product', 'Produkt i ri: ' || trim(p_name), jsonb_build_object('id', v_id));
  else
    select to_jsonb(p) into v_old from products p where id = p_id;
    if v_old is null then raise exception 'Produkti nuk u gjet.'; end if;
    v_names := '[]'::jsonb;
    if trim(p_name) is distinct from v_old ->> 'name' then   -- emri i ri vlen për të gjitha dyqanet
      select coalesce(jsonb_agg(to_jsonb(n)), '[]'::jsonb) into v_names from store_names n where kind = 'product' and item_id = p_id;
      delete from store_names where kind = 'product' and item_id = p_id;
    end if;
    v_prices := '[]'::jsonb;
    if p_price_lek is distinct from (v_old ->> 'price_lek')::numeric then   -- çmimi i ri vlen për të gjitha dyqanet
      select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_prices from store_prices x where item_id = p_id;
      delete from store_prices where item_id = p_id;
    end if;
    update products set name = trim(p_name), category_id = p_category_id, price_lek = p_price_lek, price_eur = p_price_eur
     where id = p_id returning id into v_id;
    perform _sis_log(u, 'edit_product', 'Ndryshim produkti (të gjitha dyqanet): ' || trim(p_name),
                     jsonb_build_object('old', v_old, 'old_names', v_names, 'old_prices', v_prices));
  end if;
  return v_id;
end $$;

create or replace function sis_save_store(p_token text, p_id int, p_name text, p_code text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_code text := upper(trim(coalesce(p_code, '')));
begin
  u := _sis_auth(p_token, 'office');
  if coalesce(trim(p_name), '') = '' then raise exception 'Shkruani emrin e dyqanit.'; end if;
  if v_code !~ '^[A-Z0-9]{1,5}$' then raise exception 'Kodi i dyqanit duhet të ketë 1–5 shkronja ose numra (p.sh. 5M).'; end if;
  if exists (select 1 from stores where (lower(name) = lower(trim(p_name)) or code = v_code) and id is distinct from p_id) then
    raise exception 'Ekziston tashmë një dyqan me këtë emër ose kod.';
  end if;
  if p_id is null then
    insert into stores (name, code) values (trim(p_name), v_code) returning id into v_id;
  else
    update stores set name = trim(p_name), code = v_code where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Dyqani nuk u gjet.'; end if;
  end if;
  return v_id;
end $$;

-- Arkivimi / rikthimi nga arkivi
create or replace function sis_set_archived(p_token text, p_type text, p_id int, p_archived boolean) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_name text;
begin
  u := _sis_auth(p_token, 'office');
  v_name := _sis_archive(p_type, p_id, p_archived);
  perform _sis_log(u, 'archive', (case when p_archived then 'Arkivim: ' else 'Rikthim nga arkivi: ' end) || v_name,
                   jsonb_build_object('type', p_type, 'id', p_id, 'archived', p_archived));
  return true;
end $$;

-- Fshirja (vetëm kur nuk prish historikun financiar)
drop function if exists sis_delete(text, text, int);

create or replace function _sis_check_pin(p_pin text) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare v_hash text;
begin
  select value into v_hash from sis_settings where key = 'reset_pin';
  if v_hash is null or v_hash <> crypt(coalesce(p_pin, ''), v_hash) then raise exception 'Kodi i fshirjes është i gabuar.'; end if;
end $$;

-- Fshin (dhe kthen si kopje për "Zhbëj") të dhënat e shitjeve: një turn, një ID ditore ose gjithçka të një agjenti
create or replace function _sis_wipe(p_agent int, p_day int, p_shift int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_s int[]; v_d int[]; v_i int[]; v_snap jsonb; v_sday int;
begin
  if p_shift is not null then
    select array_agg(id), max(day_id) into v_s, v_sday from shifts where id = p_shift;
    v_d := '{}';
  elsif p_day is not null then
    select coalesce(array_agg(id), '{}') into v_s from shifts where day_id = p_day;
    v_d := array[p_day];
  else
    select coalesce(array_agg(id), '{}') into v_s from shifts where agent_id = p_agent;
    select coalesce(array_agg(id), '{}') into v_d from sis_days where agent_id = p_agent;
  end if;
  select coalesce(array_agg(id), '{}') into v_i from invoices
   where shift_id = any(v_s) or (p_shift is null and p_day is null and agent_id = p_agent);
  -- turni i fundit i një ID-je pa pagesa: fshihet edhe ID-ja
  if v_sday is not null and not exists (select 1 from shifts where day_id = v_sday and id <> p_shift)
     and not exists (select 1 from ledger where day_id = v_sday) then
    v_d := array[v_sday];
  end if;
  v_snap := jsonb_build_object(
    'days',     coalesce((select jsonb_agg(to_jsonb(x)) from sis_days x where x.id = any(v_d)), '[]'::jsonb),
    'shifts',   coalesce((select jsonb_agg(to_jsonb(x)) from shifts x where x.id = any(v_s)), '[]'::jsonb),
    'invoices', coalesce((select jsonb_agg(to_jsonb(x)) from invoices x where x.id = any(v_i)), '[]'::jsonb),
    'items',    coalesce((select jsonb_agg(to_jsonb(x)) from invoice_items x where x.invoice_id = any(v_i)), '[]'::jsonb),
    'ledger',   coalesce((select jsonb_agg(to_jsonb(x)) from ledger x where x.invoice_id = any(v_i) or x.shift_id = any(v_s)
                            or x.day_id = any(v_d) or (p_shift is null and p_day is null and x.agent_id = p_agent)), '[]'::jsonb));
  perform set_config('sis.allow_change', 'on', true);
  delete from ledger x where x.invoice_id = any(v_i) or x.shift_id = any(v_s) or x.day_id = any(v_d)
     or (p_shift is null and p_day is null and x.agent_id = p_agent);
  delete from invoice_items where invoice_id = any(v_i);
  delete from invoices where id = any(v_i);
  delete from shifts where id = any(v_s);
  delete from sis_days where id = any(v_d);
  return v_snap;
end $$;

create or replace function _sis_restore(p_snap jsonb) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  perform set_config('sis.allow_change', 'on', true);
  insert into sis_days select * from jsonb_populate_recordset(null::sis_days, p_snap -> 'days');
  insert into shifts select * from jsonb_populate_recordset(null::shifts, p_snap -> 'shifts');
  insert into invoices select * from jsonb_populate_recordset(null::invoices, p_snap -> 'invoices');
  insert into invoice_items select * from jsonb_populate_recordset(null::invoice_items, p_snap -> 'items');
  insert into ledger select * from jsonb_populate_recordset(null::ledger, p_snap -> 'ledger');
exception when unique_violation then
  raise exception 'Nuk mund të zhbëhet: ndërkohë janë krijuar të dhëna të reja me të njëjtin numër.';
end $$;

-- Çdo fshirje kërkon kodin e fshirjes dhe regjistrohet te Historiku (mund të zhbëhet)
create or replace function sis_delete(p_token text, p_type text, p_id int, p_pin text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_row jsonb; v_refs jsonb; v_items jsonb; v_ledger jsonb; v_name text; v_snap jsonb;
begin
  u := _sis_auth(p_token, 'office');
  perform _sis_check_pin(p_pin);
  perform set_config('sis.allow_change', 'on', true);
  if p_type = 'product' then
    select to_jsonb(p) into v_row from products p where id = p_id;
    if v_row is null then raise exception 'Produkti nuk u gjet.'; end if;
    select coalesce(jsonb_agg(id), '[]'::jsonb) into v_refs from invoice_items where product_id = p_id;
    delete from products where id = p_id;  -- faturat e vjetra ruajnë emrin dhe çmimin
    perform _sis_log(u, 'delete_product', 'Fshirje produkti: ' || (v_row ->> 'name'), jsonb_build_object('row', v_row, 'refs', v_refs));
  elsif p_type = 'category' then
    select to_jsonb(c) into v_row from categories c where id = p_id;
    if v_row is null then raise exception 'Kategoria nuk u gjet.'; end if;
    select coalesce(jsonb_agg(id), '[]'::jsonb) into v_refs from products where category_id = p_id;
    update products set category_id = null where category_id = p_id;
    delete from categories where id = p_id;
    perform _sis_log(u, 'delete_category', 'Fshirje kategorie: ' || (v_row ->> 'name'), jsonb_build_object('row', v_row, 'refs', v_refs));
  elsif p_type = 'agent' then
    select to_jsonb(x) into v_row from users x where id = p_id and role = 'agent';
    if v_row is null then raise exception 'Agjenti nuk u gjet.'; end if;
    if exists (select 1 from invoices where agent_id = p_id) or exists (select 1 from ledger where user_id = p_id or agent_id = p_id)
       or exists (select 1 from shifts where agent_id = p_id) then
      raise exception 'Ky agjent ka shitje. Fshini fillimisht të dhënat e tij (Fshi të gjitha) ose përdorni ÇAKTIVO AGJENTIN.';
    end if;
    delete from users where id = p_id;
    perform _sis_log(u, 'delete_agent', 'Fshirje agjenti: ' || (v_row ->> 'username'), jsonb_build_object('row', v_row));
  elsif p_type = 'invoice' then
    select to_jsonb(i) into v_row from invoices i where id = p_id;
    if v_row is null then raise exception 'Fatura nuk u gjet.'; end if;
    select coalesce(jsonb_agg(to_jsonb(ii)), '[]'::jsonb) into v_items from invoice_items ii where invoice_id = p_id;
    select coalesce(jsonb_agg(to_jsonb(l)), '[]'::jsonb) into v_ledger from ledger l where invoice_id = p_id;
    delete from ledger where invoice_id = p_id;
    delete from invoice_items where invoice_id = p_id;
    delete from invoices where id = p_id;
    perform _sis_log(u, 'delete_invoice', 'Fshirje fature: ' || (v_row ->> 'number') || ' (' || (v_row ->> 'total') || ' LEK)',
                     jsonb_build_object('row', v_row, 'items', v_items, 'ledger', v_ledger));
  elsif p_type = 'payment' then
    select to_jsonb(l) into v_row from ledger l where id = p_id and kind in ('hyrje', 'dalje');
    if v_row is null then raise exception 'Pagesa nuk u gjet.'; end if;
    delete from ledger where id = p_id;
    perform _sis_log(u, 'delete_payment', 'Fshirje pagese: ' || (v_row ->> 'amount') || ' LEK – ' || coalesce(v_row ->> 'note', ''),
                     jsonb_build_object('row', v_row));
  elsif p_type = 'shift' then
    select 'Turni ' || coalesce(sh.turn_no::text, '') || ' i ' || coalesce(d.code, 'ditës') into v_name
      from shifts sh left join sis_days d on d.id = sh.day_id where sh.id = p_id;
    if v_name is null then raise exception 'Turni nuk u gjet.'; end if;
    v_snap := _sis_wipe(null, null, p_id);
    perform _sis_log(u, 'delete_shift', 'Fshirje turni: ' || v_name, jsonb_build_object('snap', v_snap));
  elsif p_type = 'day' then
    select code into v_name from sis_days where id = p_id;
    if v_name is null then raise exception 'ID-ja nuk u gjet.'; end if;
    v_snap := _sis_wipe(null, p_id, null);
    perform _sis_log(u, 'delete_day', 'Fshirje e ID ' || v_name || ' (turnet, faturat, pagesat)', jsonb_build_object('snap', v_snap));
  elsif p_type = 'supply' then
    select to_jsonb(x) into v_row from supplies x where id = p_id;
    if v_row is null then raise exception 'Furnizimi nuk u gjet.'; end if;
    delete from supplies where id = p_id;
    perform _sis_log(u, 'delete_supply', format('Fshirje ' || case v_row ->> 'kind' when 'pagese' then 'pagese' when 'borxh' then 'borxhi fillestar' else 'furnizimi' end || ': %s – %s EUR (%s)',
                     (select name from suppliers where id = (v_row ->> 'supplier_id')::int), v_row ->> 'amount',
                     to_char((v_row ->> 'day')::date, 'DD.MM.YYYY')), jsonb_build_object('row', v_row));
  elsif p_type = 'person' then
    select to_jsonb(x) into v_row from suppliers x where id = p_id and type = 'person';
    if v_row is null then raise exception 'Personi nuk u gjet.'; end if;
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_items from supplies x where supplier_id = p_id;
    delete from supplies where supplier_id = p_id;
    delete from suppliers where id = p_id;
    perform _sis_log(u, 'delete_person', 'Fshirje personi (borxhe të tjera): ' || (v_row ->> 'name'),
                     jsonb_build_object('row', v_row, 'items', v_items));
  elsif p_type = 'monthly' then
    select to_jsonb(x) into v_row from monthly_reports x where id = p_id;
    if v_row is null then raise exception 'Raporti mujor nuk u gjet.'; end if;
    select coalesce(jsonb_agg(id), '[]'::jsonb) into v_refs from sis_days where monthly_id = p_id;
    update sis_days set monthly_id = null where monthly_id = p_id;
    delete from monthly_reports where id = p_id;
    perform _sis_log(u, 'delete_monthly', 'Fshirje nga Mujore: ' || (v_row ->> 'title'), jsonb_build_object('row', v_row, 'refs', v_refs));
  elsif p_type = 'all' then
    select coalesce(nullif(full_name, ''), username) into v_name from users where id = p_id and role = 'agent';
    if v_name is null then raise exception 'Agjenti nuk u gjet.'; end if;
    v_snap := _sis_wipe(p_id, null, null);
    perform _sis_log(u, 'delete_all', 'FSHI TË GJITHA: ' || v_name, jsonb_build_object('snap', v_snap));
  else
    raise exception 'Lloj i pavlefshëm.';
  end if;
  return true;
end $$;

create or replace function sis_cleanup(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; n1 int; n2 int;
begin
  u := _sis_auth(p_token, 'office');
  delete from sessions s where (not s.revoked and s.last_seen < now() - interval '12 hours')
     or (s.revoked and exists (select 1 from users a where a.id = s.user_id and a.active and not a.archived));
  get diagnostics n1 = row_count;
  delete from saved_logins where last_used < now() - interval '180 days';
  delete from login_attempts where created_at < now() - interval '1 day';
  get diagnostics n2 = row_count;
  return jsonb_build_object('sessions', n1, 'attempts', n2);
end $$;

-- ---------------------------------------------------------------------
-- API: ZYRA – faturat, libri financiar, raportet, kontabiliteti
-- ---------------------------------------------------------------------
create or replace function sis_invoices(p_token text, p_from date, p_to date, p_store_id int, p_agent_id int, p_status text, p_archived boolean)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(x order by x.id desc) from (
    select i.id, i.number, i.created_at, i.currency, i.method, i.total, i.status, i.archived, i.store_id, i.agent_id,
           s.name store_name, coalesce(nullif(a.full_name, ''), a.username) agent_name
    from invoices i join stores s on s.id = i.store_id join users a on a.id = i.agent_id
    where i.created_at >= _sis_day_start(coalesce(p_from, _sis_today()))
      and i.created_at <  _sis_day_start(coalesce(p_to, _sis_today()) + 1)
      and (p_store_id is null or i.store_id = p_store_id)
      and (p_agent_id is null or i.agent_id = p_agent_id)
      and (p_status is null or i.status = p_status)
      and i.archived = coalesce(p_archived, false)
    order by i.id desc limit 2000) x), '[]'::jsonb);
end $$;

-- Anulimi (storno): fatura mbetet në histori, krijohet lëvizje negative
create or replace function sis_cancel_invoice(p_token text, p_id int, p_reason text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; inv invoices; v_shift int; v_lid bigint;
begin
  u := _sis_auth(p_token, 'office');
  select * into inv from invoices where id = p_id for update;
  if inv.id is null then raise exception 'Fatura nuk u gjet.'; end if;
  if inv.status = 'anuluar' then raise exception 'Kjo faturë është anuluar tashmë.'; end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'Shkruani arsyen e anulimit.'; end if;
  select id into v_shift from shifts where id = inv.shift_id and closed_at is null;
  update invoices set status = 'anuluar', cancel_reason = trim(p_reason), cancelled_at = now(), cancelled_by = u.id where id = p_id;
  insert into ledger (store_id, user_id, shift_id, invoice_id, kind, method, currency, amount, note)
  values (inv.store_id, inv.agent_id, v_shift, inv.id, 'storno', inv.method, inv.currency, -inv.total,
          'Storno ' || inv.number || ' – ' || trim(p_reason))
  returning id into v_lid;
  perform _sis_log(u, 'cancel_invoice', 'Anulim fature: ' || inv.number, jsonb_build_object('id', inv.id, 'ledger_id', v_lid));
  return _sis_invoice_json(p_id);
end $$;

create or replace function sis_ledger(p_token text, p_from date, p_to date, p_store_id int, p_kind text)
returns jsonb language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(x order by x.id desc) from (
    select l.id, l.created_at, l.kind, l.method, l.currency, l.amount, l.note, l.store_id, s.name store_name,
           coalesce(nullif(a.full_name, ''), a.username) user_name, i.number invoice_number
    from ledger l join stores s on s.id = l.store_id join users a on a.id = l.user_id
    left join invoices i on i.id = l.invoice_id
    where l.created_at >= _sis_day_start(coalesce(p_from, _sis_today()))
      and l.created_at <  _sis_day_start(coalesce(p_to, _sis_today()) + 1)
      and (p_store_id is null or l.store_id = p_store_id)
      and (p_kind is null or l.kind = p_kind)
    order by l.id desc limit 3000) x), '[]'::jsonb);
end $$;

create or replace function sis_report(p_token text, p_from date, p_to date, p_store_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_a timestamptz; v_b timestamptz;
begin
  u := _sis_auth(p_token, 'office');
  if p_from is null or p_to is null or p_to < p_from then raise exception 'Periudhë e pavlefshme.'; end if;
  v_a := _sis_day_start(p_from); v_b := _sis_day_start(p_to + 1);
  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'store_id', p_store_id,
    'store_name', (select name from stores where id = p_store_id),
    'totals', _sis_totals(p_store_id, v_a, v_b),
    'balance', _sis_totals(p_store_id, null, v_b),
    'invoice_count', (select count(*) from invoices where status = 'paguar' and created_at >= v_a and created_at < v_b
                        and (p_store_id is null or store_id = p_store_id)),
    'cancelled_count', (select count(*) from invoices where status = 'anuluar' and created_at >= v_a and created_at < v_b
                        and (p_store_id is null or store_id = p_store_id)),
    'by_store', (select jsonb_agg(jsonb_build_object('name', s.name, 'totals', _sis_totals(s.id, v_a, v_b)) order by s.id)
                 from stores s where p_store_id is null or s.id = p_store_id),
    'by_agent', coalesce((select jsonb_agg(x order by x.name, x.currency) from (
        select coalesce(nullif(a.full_name, ''), a.username) as name, l.currency,
               coalesce(sum(l.amount) filter (where l.kind = 'shitje'), 0) shitje,
               coalesce(-sum(l.amount) filter (where l.kind = 'storno'), 0) storno,
               coalesce(sum(l.amount) filter (where l.kind = 'hyrje'), 0) hyrje,
               coalesce(-sum(l.amount) filter (where l.kind = 'dalje'), 0) dalje,
               sum(l.amount) neto,
               count(*) filter (where l.kind = 'shitje') fatura
        from ledger l join users a on a.id = l.user_id
        where l.created_at >= v_a and l.created_at < v_b and (p_store_id is null or l.store_id = p_store_id)
        group by 1, 2) x), '[]'::jsonb),
    'by_product', coalesce((select jsonb_agg(x order by x.total desc) from (
        select ii.name, i.currency, sum(ii.qty) qty, sum(ii.line_total) total
        from invoice_items ii join invoices i on i.id = ii.invoice_id
        where i.status = 'paguar' and i.created_at >= v_a and i.created_at < v_b
          and (p_store_id is null or i.store_id = p_store_id)
        group by 1, 2) x), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(x order by x.day, x.currency) from (
        select to_char(l.created_at at time zone 'Europe/Tirane', 'YYYY-MM-DD') as day, l.currency,
               coalesce(sum(l.amount) filter (where l.kind = 'shitje'), 0) shitje,
               coalesce(-sum(l.amount) filter (where l.kind = 'storno'), 0) storno,
               coalesce(sum(l.amount) filter (where l.kind = 'hyrje'), 0) hyrje,
               coalesce(-sum(l.amount) filter (where l.kind = 'dalje'), 0) dalje,
               sum(l.amount) neto
        from ledger l
        where l.created_at >= v_a and l.created_at < v_b and (p_store_id is null or l.store_id = p_store_id)
        group by 1, 2) x), '[]'::jsonb));
end $$;

create or replace function sis_months(p_token text, p_store_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_now text := _sis_month(now()); v_first text;
begin
  u := _sis_auth(p_token, 'office');
  if not exists (select 1 from stores where id = p_store_id) then raise exception 'Zgjidhni dyqanin.'; end if;
  v_first := least(v_now, coalesce((select min(month) from ledger where store_id = p_store_id), v_now));
  return (select jsonb_agg(jsonb_build_object(
            'month', m.mon,
            'closed', c.id is not null,
            'closed_at', c.closed_at,
            'closed_by', (select coalesce(nullif(full_name, ''), username) from users where id = c.closed_by),
            'totals', coalesce(c.totals, _sis_month_totals(p_store_id, m.mon))) order by m.mon desc)
          from (select to_char(d, 'YYYY-MM') mon
                from generate_series(to_date(v_first || '-01', 'YYYY-MM-DD'), to_date(v_now || '-01', 'YYYY-MM-DD'), interval '1 month') d) m
          left join month_closings c on c.store_id = p_store_id and c.month = m.mon);
end $$;

create or replace function sis_close_month(p_token text, p_store_id int, p_month text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_open text;
begin
  u := _sis_auth(p_token, 'office');
  if not exists (select 1 from stores where id = p_store_id) then raise exception 'Zgjidhni dyqanin.'; end if;
  if p_month is null or p_month !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'Muaj i pavlefshëm.'; end if;
  if p_month >= _sis_month(now()) then
    raise exception 'Mund të mbyllni vetëm muajt që kanë përfunduar. Muaji aktual mbyllet pasi të mbarojë.';
  end if;
  if exists (select 1 from month_closings where store_id = p_store_id and month = p_month) then
    raise exception 'Ky muaj është mbyllur tashmë.';
  end if;
  select min(l.month) into v_open from ledger l
   where l.store_id = p_store_id and l.month < p_month
     and not exists (select 1 from month_closings c where c.store_id = p_store_id and c.month = l.month);
  if v_open is not null then raise exception 'Mbyllni fillimisht muajin %.', v_open; end if;
  insert into month_closings (store_id, month, closed_by, totals)
  values (p_store_id, p_month, u.id, _sis_month_totals(p_store_id, p_month));
  perform _sis_log(u, 'close_month', 'Mbyllje muaji: ' || p_month || ' – ' || (select name from stores where id = p_store_id),
                   jsonb_build_object('store_id', p_store_id, 'month', p_month));
  return true;
end $$;

create or replace function sis_shifts(p_token text, p_from date, p_to date, p_store_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(_sis_shift_json(sh.id) order by sh.id desc) from shifts sh
    where sh.opened_at >= _sis_day_start(coalesce(p_from, _sis_today()))
      and sh.opened_at <  _sis_day_start(coalesce(p_to, _sis_today()) + 1)
      and (p_store_id is null or sh.store_id = p_store_id)), '[]'::jsonb);
end $$;

-- ---------------------------------------------------------------------
-- API: ZYRA – faqja e NJË agjenti (asnjëherë dy agjentë në një faqe)
-- Statistikat e detajuara mbulojnë periudhën e hapur. Kur muaji mbyllet,
-- detajet e tij zhduken dhe mbetet vetëm përmbledhja e muajit.
-- ---------------------------------------------------------------------
drop function if exists sis_agent_stats(text, int);
-- Të dhënat e NJË agjenti për NJË muaj: ditët (të gjitha turnet e ditës bashkë),
-- pazari, pagesat + / − dhe bilanci. Përdoret nga "Agjentët" dhe "Ekonomia mujore".
create or replace function sis_agent_month(p_token text, p_agent_id int, p_month text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; a users; v_m text := coalesce(p_month, _sis_month(now())); v_a timestamptz; v_b timestamptz;
        v_pazari numeric; v_hyrje numeric; v_dalje numeric;
begin
  u := _sis_auth(p_token, 'office');
  select * into a from users where id = p_agent_id and role = 'agent';
  if a.id is null then raise exception 'Agjenti nuk u gjet.'; end if;
  if v_m !~ '^\d{4}-(0[1-9]|1[0-2])$' then raise exception 'Muaj i pavlefshëm.'; end if;
  v_a := _sis_day_start(to_date(v_m || '-01', 'YYYY-MM-DD'));
  v_b := _sis_day_start((to_date(v_m || '-01', 'YYYY-MM-DD') + interval '1 month')::date);

  select coalesce(sum(l.amount), 0) into v_pazari from ledger l
   where l.user_id = a.id and l.kind in ('shitje', 'storno') and l.currency = 'LEK' and l.month = v_m;
  select coalesce(sum(l.amount) filter (where l.kind = 'hyrje'), 0), coalesce(-sum(l.amount) filter (where l.kind = 'dalje'), 0)
    into v_hyrje, v_dalje from ledger l
   where l.agent_id = a.id and l.kind in ('hyrje', 'dalje') and l.currency = 'LEK' and l.month = v_m;

  return jsonb_build_object(
    'agent', jsonb_build_object('id', a.id, 'username', a.username, 'full_name', a.full_name,
              'store_name', (select name from stores where id = a.store_id), 'active', a.active),
    'month', v_m,
    'pazari', v_pazari, 'hyrje', v_hyrje, 'dalje', v_dalje, 'bilanci', v_pazari + v_hyrje - v_dalje,
    'fatura', (select count(*) from invoices i where i.agent_id = a.id and i.status = 'paguar' and i.created_at >= v_a and i.created_at < v_b),
    'artikuj', coalesce((select sum(ii.qty) from invoice_items ii join invoices i on i.id = ii.invoice_id
                where i.agent_id = a.id and i.status = 'paguar' and i.created_at >= v_a and i.created_at < v_b), 0),
    -- një rresht për ditë: të gjitha turnet e ditës (p.sh. Kristina + Fabina) mblidhen bashkë
    'days', coalesce((select jsonb_agg(x order by x.day desc) from (
        select to_char(i.created_at at time zone 'Europe/Tirane', 'YYYY-MM-DD') as day,
               count(*) filter (where i.status = 'paguar') fatura,
               coalesce(sum((select sum(ii.qty) from invoice_items ii where ii.invoice_id = i.id)) filter (where i.status = 'paguar'), 0) artikuj,
               coalesce(sum(i.total) filter (where i.status = 'paguar'), 0) pazari,
               string_agg(distinct sh.closed_by_name, ', ') names
        from invoices i left join shifts sh on sh.id = i.shift_id
        where i.agent_id = a.id and i.created_at >= v_a and i.created_at < v_b
        group by 1) x), '[]'::jsonb),
    'payments', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'created_at', l.created_at, 'kind', l.kind,
                  'amount', l.amount, 'note', l.note) order by l.id desc)
                from ledger l where l.agent_id = a.id and l.kind in ('hyrje', 'dalje') and l.month = v_m), '[]'::jsonb));
end $$;

-- EKONOMIA: NJË agjent (dyqan). Çdo ditë ka një ID me 1–3 turne brenda saj.
drop function if exists sis_economy_period(text, int, date, date);
drop function if exists sis_reset_pazari(text, int, text);
drop function if exists sis_agent_month(text, int, text);
drop function if exists sis_agent_payment(text, int, text, numeric, text);

create or replace function _sis_shift_stats(p_shift int) returns jsonb
language sql stable as $$
  select jsonb_build_object(
    'fatura', count(*) filter (where i.status = 'paguar'),
    'artikuj', coalesce(sum((select sum(ii.qty) from invoice_items ii where ii.invoice_id = i.id)) filter (where i.status = 'paguar'), 0),
    'pazari', coalesce(sum(i.total) filter (where i.status = 'paguar'), 0))
  from invoices i where i.shift_id = p_shift
$$;

create or replace function sis_economy(p_token text, p_agent_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; a users; v_open int;
begin
  u := _sis_auth(p_token, 'office');
  select * into a from users where id = p_agent_id and role = 'agent';
  if a.id is null then raise exception 'Agjenti nuk u gjet.'; end if;
  select id into v_open from shifts where agent_id = a.id and closed_at is null;
  return jsonb_build_object(
    'agent', jsonb_build_object('id', a.id, 'username', a.username, 'full_name', a.full_name,
              'store_name', (select name from stores where id = a.store_id)),
    'open', case when v_open is null then null else
              _sis_shift_stats(v_open) || jsonb_build_object('shift_id', v_open, 'opened_at', (select opened_at from shifts where id = v_open)) end,
    'days', coalesce((select jsonb_agg(x.j order by x.seq desc) from (
        select d.seq, jsonb_build_object('id', d.id, 'code', d.code, 'seq', d.seq, 'day', d.day,
          'monthly', (select title from monthly_reports where id = d.monthly_id),
          'turns', coalesce((select jsonb_agg(_sis_shift_stats(sh.id) || jsonb_build_object('shift_id', sh.id, 'turn_no', sh.turn_no,
                      'name', sh.closed_by_name, 'auto', sh.auto_closed, 'closed_at', sh.closed_at) order by sh.turn_no, sh.id)
                    from shifts sh where sh.day_id = d.id), '[]'::jsonb),
          'payments', coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'amount', l.amount, 'note', l.note,
                      'created_at', l.created_at) order by l.id)
                    from ledger l where l.day_id = d.id and l.kind in ('hyrje', 'dalje')), '[]'::jsonb)) as j
        from sis_days d where d.agent_id = a.id order by d.seq desc limit 400) x), '[]'::jsonb));
end $$;

-- LLOGARIT ID E SELEKTUARA: përmbledhja e ID-ve të zgjedhura me tik (p_day_ids = [1, 2, 5 …])
drop function if exists sis_economy_calc(text, int, int, int);
create or replace function sis_economy_calc(p_token text, p_agent_id int, p_day_ids jsonb) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users; a users; v_days int[]; v_n int; v_fat int; v_art numeric; v_paz numeric; v_hyr numeric; v_dal numeric;
begin
  u := _sis_auth(p_token, 'office');
  select * into a from users where id = p_agent_id and role = 'agent';
  if a.id is null then raise exception 'Agjenti nuk u gjet.'; end if;
  -- vetëm ID-të e këtij dyqani
  select array_agg(d.id), count(*) into v_days, v_n from sis_days d
   where d.agent_id = a.id and d.id in (select x::int from jsonb_array_elements_text(coalesce(p_day_ids, '[]'::jsonb)) x);
  if v_n is null or v_n = 0 then raise exception 'Selektoni të paktën një ID.'; end if;
  select count(*), coalesce(sum(i.total), 0),
         coalesce(sum((select sum(ii.qty) from invoice_items ii where ii.invoice_id = i.id)), 0)
    into v_fat, v_paz, v_art
    from invoices i join shifts sh on sh.id = i.shift_id where sh.day_id = any(v_days) and i.status = 'paguar';
  select coalesce(sum(l.amount) filter (where l.kind = 'hyrje'), 0), coalesce(-sum(l.amount) filter (where l.kind = 'dalje'), 0)
    into v_hyr, v_dal from ledger l where l.day_id = any(v_days) and l.kind in ('hyrje', 'dalje');
  return jsonb_build_object(
    'agent', jsonb_build_object('id', a.id, 'username', a.username, 'full_name', a.full_name,
              'store_name', (select name from stores where id = a.store_id)),
    'from', (select jsonb_build_object('code', code, 'day', day) from sis_days where id = any(v_days) order by seq limit 1),
    'to',   (select jsonb_build_object('code', code, 'day', day) from sis_days where id = any(v_days) order by seq desc limit 1),
    'dite', v_n, 'fatura', v_fat, 'artikuj', v_art, 'pazari', v_paz,
    'mes_ditore', round(v_paz / v_n, 2),
    'mes_cmimi', case when v_art > 0 then round(v_paz / v_art, 2) else 0 end,
    'hyrje', v_hyr, 'dalje', v_dal, 'pas', v_paz + v_hyr - v_dal,
    'shpenzime', coalesce((select jsonb_agg(x order by x.total desc) from (
        select l.note, -sum(l.amount) total, count(*) n from ledger l
        where l.day_id = any(v_days) and l.kind = 'dalje' group by l.note) x), '[]'::jsonb),
    'te_hyra', coalesce((select jsonb_agg(x order by x.total desc) from (
        select l.note, sum(l.amount) total, count(*) n from ledger l
        where l.day_id = any(v_days) and l.kind = 'hyrje' group by l.note) x), '[]'::jsonb),
    'days', (select jsonb_agg(x order by x.seq) from (
        select d.seq, d.code, d.day,
          (select count(*) from shifts sh where sh.day_id = d.id) turne,
          (select string_agg(sh.closed_by_name, ', ' order by sh.turn_no) from shifts sh where sh.day_id = d.id) emrat,
          (select count(*) from invoices i join shifts sh on sh.id = i.shift_id where sh.day_id = d.id and i.status = 'paguar') fatura,
          coalesce((select sum(ii.qty) from invoice_items ii join invoices i on i.id = ii.invoice_id join shifts sh on sh.id = i.shift_id
                     where sh.day_id = d.id and i.status = 'paguar'), 0) artikuj,
          coalesce((select sum(i.total) from invoices i join shifts sh on sh.id = i.shift_id where sh.day_id = d.id and i.status = 'paguar'), 0) pazari,
          coalesce((select -sum(l.amount) from ledger l where l.day_id = d.id and l.kind = 'dalje'), 0) shpenzime,
          coalesce((select sum(l.amount) from ledger l where l.day_id = d.id and l.kind = 'hyrje'), 0) hyrje
        from sis_days d where d.id = any(v_days)) x));
end $$;

-- Faturat e një ID-je (të gjitha turnet e asaj dite), me produktet e secilës
create or replace function sis_day_invoices(p_token text, p_day_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'created_at', i.created_at,
            'local_time', i.local_time, 'total', i.total, 'currency', i.currency, 'status', i.status, 'turn_no', sh.turn_no,
            'produkte', (select string_agg(ii.name, ', ' order by ii.id) from invoice_items ii where ii.invoice_id = i.id)) order by i.id)
          from invoices i join shifts sh on sh.id = i.shift_id where sh.day_id = p_day_id), '[]'::jsonb);
end $$;

-- LIVE: faturat e turnit të hapur të një agjenti (para se të mbyllet turni), më e reja e para
create or replace function sis_open_invoices(p_token text, p_agent_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number, 'created_at', i.created_at,
            'local_time', i.local_time, 'total', i.total, 'currency', i.currency, 'status', i.status, 'turn_no', null,
            'produkte', (select string_agg(ii.name, ', ' order by ii.id) from invoice_items ii where ii.invoice_id = i.id)) order by i.id desc)
          from invoices i join shifts sh on sh.id = i.shift_id
          where sh.agent_id = p_agent_id and sh.closed_at is null), '[]'::jsonb);
end $$;

create or replace function sis_set_reset_pin(p_token text, p_old text, p_new text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_hash text;
begin
  u := _sis_auth(p_token, 'office');
  select value into v_hash from sis_settings where key = 'reset_pin';
  if v_hash is null or v_hash <> crypt(coalesce(p_old, ''), v_hash) then raise exception 'Kodi aktual i fshirjes është i gabuar.'; end if;
  if length(coalesce(p_new, '')) < 4 then raise exception 'Kodi i ri duhet të ketë të paktën 4 karaktere.'; end if;
  update sis_settings set value = crypt(p_new, gen_salt('bf')) where key = 'reset_pin';
  return true;
end $$;

-- Pagesë + ose − për një ID të një agjenti (qera, paga, etj.) – vetëm Zyra
create or replace function sis_agent_payment(p_token text, p_agent_id int, p_day_id int, p_kind text, p_amount numeric, p_note text)
returns boolean language plpgsql security definer set search_path = public, extensions as $$
declare u users; a users; d sis_days; v_id bigint;
begin
  u := _sis_auth(p_token, 'office');
  select * into a from users where id = p_agent_id and role = 'agent';
  if a.id is null then raise exception 'Zgjidhni dyqanin.'; end if;
  select * into d from sis_days where id = p_day_id and agent_id = a.id;
  if d.id is null then raise exception 'Zgjidhni ID-në e këtij dyqani për të cilën bëhet pagesa.'; end if;
  if p_kind is null or p_kind not in ('hyrje', 'dalje') then raise exception 'Lloj pagese i pavlefshëm.'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Shuma duhet të jetë më e madhe se zero.'; end if;
  if coalesce(trim(p_note), '') = '' then raise exception 'Shkruani përshkrimin e pagesës (p.sh. Qeraja).'; end if;
  insert into ledger (store_id, user_id, agent_id, day_id, kind, method, currency, amount, note)
  values (d.store_id, u.id, a.id, d.id, p_kind, 'cash', 'LEK',
          case when p_kind = 'dalje' then -round(p_amount, 2) else round(p_amount, 2) end, trim(p_note))
  returning id into v_id;
  perform _sis_log(u, 'payment', format('Pagesë %s %s LEK – %s (ID %s)', case when p_kind = 'hyrje' then '+' else '−' end,
                   round(p_amount, 2), trim(p_note), d.code), jsonb_build_object('ledger_id', v_id));
  return true;
end $$;

-- ---------------------------------------------------------------------
-- HISTORIKU I VEPRIMEVE TË ZYRËS DHE "ZHBËJ"
-- ---------------------------------------------------------------------
create or replace function _sis_log(u users, p_action text, p_label text, p_data jsonb) returns void
language sql as $$
  insert into office_log (user_id, action, label, data) values (u.id, p_action, p_label, coalesce(p_data, '{}'::jsonb))
$$;

create or replace function _sis_set_active(p_id int, p_active boolean) returns void
language plpgsql as $$
begin
  update users set active = p_active, deactivated_at = case when p_active then null else now() end
   where id = p_id and role = 'agent';
  if not p_active then
    update sessions set revoked = true, revoked_reason = 'suspended' where user_id = p_id;
  end if;
end $$;

-- Kthen emrin e elementit të arkivuar / rikthyer
create or replace function _sis_archive(p_type text, p_id int, p_archived boolean) returns text
language plpgsql as $$
declare v_name text;
begin
  if p_type = 'agent' then
    update users set archived = p_archived,
           active = case when p_archived then false else active end,
           deactivated_at = case when p_archived then coalesce(deactivated_at, now()) else deactivated_at end
     where id = p_id and role = 'agent' returning username into v_name;
    if v_name is null then raise exception 'Agjenti nuk u gjet.'; end if;
    if p_archived then update sessions set revoked = true, revoked_reason = 'suspended' where user_id = p_id; end if;
  elsif p_type = 'product' then
    update products set archived = p_archived where id = p_id returning name into v_name;
    if v_name is null then raise exception 'Produkti nuk u gjet.'; end if;
  elsif p_type = 'category' then
    update categories set archived = p_archived where id = p_id returning name into v_name;
    if v_name is null then raise exception 'Kategoria nuk u gjet.'; end if;
  elsif p_type = 'invoice' then
    update invoices set archived = p_archived where id = p_id returning number into v_name;
    if v_name is null then raise exception 'Fatura nuk u gjet.'; end if;
  else
    raise exception 'Lloj i pavlefshëm.';
  end if;
  return v_name;
end $$;

create or replace function sis_reopen_month(p_token text, p_store_id int, p_month text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_row jsonb;
begin
  u := _sis_auth(p_token, 'office');
  select to_jsonb(c) into v_row from month_closings c where store_id = p_store_id and month = p_month;
  if v_row is null then raise exception 'Ky muaj nuk është i mbyllur.'; end if;
  perform set_config('sis.allow_change', 'on', true);
  delete from month_closings where store_id = p_store_id and month = p_month;
  perform _sis_log(u, 'reopen_month', 'Rihapje muaji: ' || p_month || ' – ' || (select name from stores where id = p_store_id),
                   jsonb_build_object('row', v_row));
  return true;
end $$;

create or replace function sis_office_log(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(x order by x.id desc) from (
    select l.id, l.action, l.label, l.undone, l.created_at,
           coalesce(nullif(a.full_name, ''), a.username) user_name,
           (not l.undone and l.action <> 'undo') as undoable
    from office_log l left join users a on a.id = l.user_id
    order by l.id desc limit 200) x), '[]'::jsonb);
end $$;

-- Pastron gjithë Historikun e veprimeve (kërkon kodin e fshirjes). Pas kësaj veprimet e vjetra nuk zhbëhen më.
create or replace function sis_clear_log(p_token text, p_pin text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; n int;
begin
  u := _sis_auth(p_token, 'office');
  perform _sis_check_pin(p_pin);
  delete from office_log where true;  -- Supabase kërkon WHERE te çdo DELETE
  get diagnostics n = row_count;
  return n;
end $$;

-- Zhbën një veprim të Zyrës (p_id = null → veprimin e fundit)
create or replace function sis_undo(p_token text, p_id bigint) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare u users; l office_log; d jsonb; r jsonb;
begin
  u := _sis_auth(p_token, 'office');
  if p_id is null then
    select * into l from office_log where not undone and action <> 'undo' order by id desc limit 1 for update;
    if l.id is null then raise exception 'Nuk ka asnjë veprim për të zhbërë.'; end if;
  else
    select * into l from office_log where id = p_id for update;
    if l.id is null then raise exception 'Veprimi nuk u gjet.'; end if;
    if l.undone then raise exception 'Ky veprim është zhbërë tashmë.'; end if;
    if l.action = 'undo' then raise exception 'Ky veprim nuk mund të zhbëhet.'; end if;
  end if;
  d := l.data;
  perform set_config('sis.allow_change', 'on', true);

  if l.action = 'create_agent' then
    if exists (select 1 from invoices where agent_id = (d ->> 'id')::int) or exists (select 1 from ledger where user_id = (d ->> 'id')::int)
       or exists (select 1 from shifts where agent_id = (d ->> 'id')::int) then
      raise exception 'Agjenti ka bërë shitje. Mund ta arkivoni, por jo ta zhbëni.';
    end if;
    delete from users where id = (d ->> 'id')::int and role = 'agent';
  elsif l.action = 'edit_agent' then
    r := d -> 'old';
    update users set username = r ->> 'username', full_name = r ->> 'full_name', store_id = (r ->> 'store_id')::int
     where id = (r ->> 'id')::int;
  elsif l.action = 'agent_active' then
    perform _sis_set_active((d ->> 'id')::int, not (d ->> 'active')::boolean);
  elsif l.action = 'delete_agent' then
    insert into users select * from jsonb_populate_record(null::users, d -> 'row');
  elsif l.action = 'create_category' then
    update products set category_id = null where category_id = (d ->> 'id')::int;
    delete from categories where id = (d ->> 'id')::int;
  elsif l.action = 'edit_category' then
    update categories set name = d -> 'old' ->> 'name' where id = (d -> 'old' ->> 'id')::int;
    insert into store_names select * from jsonb_populate_recordset(null::store_names, coalesce(d -> 'old_names', '[]'::jsonb))
    on conflict (kind, item_id, store_id) do update set name = excluded.name;
  elsif l.action = 'delete_category' then
    insert into categories select * from jsonb_populate_record(null::categories, d -> 'row');
    update products set category_id = (d -> 'row' ->> 'id')::int
     where id in (select jsonb_array_elements_text(d -> 'refs')::int);
  elsif l.action = 'create_product' then
    delete from products where id = (d ->> 'id')::int;
  elsif l.action = 'edit_product' then
    r := d -> 'old';
    update products set name = r ->> 'name', category_id = (r ->> 'category_id')::int,
           price_lek = (r ->> 'price_lek')::numeric, price_eur = (r ->> 'price_eur')::numeric
     where id = (r ->> 'id')::int;
    insert into store_names select * from jsonb_populate_recordset(null::store_names, coalesce(d -> 'old_names', '[]'::jsonb))
    on conflict (kind, item_id, store_id) do update set name = excluded.name;
    insert into store_prices select * from jsonb_populate_recordset(null::store_prices, coalesce(d -> 'old_prices', '[]'::jsonb))
    on conflict (item_id, store_id) do update set price_lek = excluded.price_lek;
  elsif l.action = 'delete_product' then
    insert into products select * from jsonb_populate_record(null::products, d -> 'row');
    update invoice_items set product_id = (d -> 'row' ->> 'id')::int
     where id in (select jsonb_array_elements_text(d -> 'refs')::int);
  elsif l.action = 'archive' then
    perform _sis_archive(d ->> 'type', (d ->> 'id')::int, not (d ->> 'archived')::boolean);
  elsif l.action = 'payment' then
    delete from ledger where id = (d ->> 'ledger_id')::bigint;
  elsif l.action = 'delete_payment' then
    insert into ledger select * from jsonb_populate_record(null::ledger, d -> 'row');
  elsif l.action = 'cancel_invoice' then
    delete from ledger where id = (d ->> 'ledger_id')::bigint;
    update invoices set status = 'paguar', cancel_reason = null, cancelled_at = null, cancelled_by = null
     where id = (d ->> 'id')::int;
  elsif l.action = 'delete_invoice' then
    insert into invoices select * from jsonb_populate_record(null::invoices, d -> 'row');
    insert into invoice_items select * from jsonb_populate_recordset(null::invoice_items, d -> 'items');
    insert into ledger select * from jsonb_populate_recordset(null::ledger, d -> 'ledger');
  elsif l.action = 'store_product' then
    delete from store_names where kind = 'product' and item_id = (d ->> 'id')::int and store_id = (d ->> 'store_id')::int;
    delete from store_prices where item_id = (d ->> 'id')::int and store_id = (d ->> 'store_id')::int;
    if d ->> 'old_name' is not null then
      insert into store_names (kind, item_id, store_id, name) values ('product', (d ->> 'id')::int, (d ->> 'store_id')::int, d ->> 'old_name');
    end if;
    if d ->> 'old_price' is not null then
      insert into store_prices (item_id, store_id, price_lek) values ((d ->> 'id')::int, (d ->> 'store_id')::int, (d ->> 'old_price')::numeric);
    end if;
  elsif l.action = 'person_add' then
    if exists (select 1 from supplies where supplier_id = (d ->> 'id')::int) then
      raise exception 'Personi ka lëvizje. Fshini fillimisht lëvizjet.';
    end if;
    delete from suppliers where id = (d ->> 'id')::int and type = 'person';
  elsif l.action = 'person_edit' then
    update suppliers set name = d -> 'old' ->> 'name', currency = d -> 'old' ->> 'currency' where id = (d -> 'old' ->> 'id')::int;
  elsif l.action = 'delete_person' then
    insert into suppliers select * from jsonb_populate_record(null::suppliers, d -> 'row');
    insert into supplies select * from jsonb_populate_recordset(null::supplies, d -> 'items');
  elsif l.action = 'monthly_add' then
    update sis_days set monthly_id = null where monthly_id = (d ->> 'id')::int;
    delete from monthly_reports where id = (d ->> 'id')::int;
  elsif l.action = 'delete_monthly' then
    insert into monthly_reports select * from jsonb_populate_record(null::monthly_reports, d -> 'row');
    update sis_days set monthly_id = (d -> 'row' ->> 'id')::int where id in (select jsonb_array_elements_text(d -> 'refs')::int);
  elsif l.action = 'delete_days' then
    perform _sis_restore(x) from jsonb_array_elements(d -> 'snaps') x;
  elsif l.action = 'rename' then
    delete from store_names where kind = d ->> 'kind' and item_id = (d ->> 'id')::int and store_id = (d ->> 'store_id')::int;
    if d ->> 'old' is not null then
      insert into store_names (kind, item_id, store_id, name) values (d ->> 'kind', (d ->> 'id')::int, (d ->> 'store_id')::int, d ->> 'old');
    end if;
  elsif l.action = 'supply_add' then
    delete from supplies where id = (d ->> 'id')::int;
  elsif l.action = 'supply_edit' then
    update supplies set supplier_id = (d -> 'old' ->> 'supplier_id')::int, day = (d -> 'old' ->> 'day')::date,
           amount = (d -> 'old' ->> 'amount')::numeric, note = d -> 'old' ->> 'note',
           kind = coalesce(d -> 'old' ->> 'kind', 'furnizim')
     where id = (d -> 'old' ->> 'id')::int;
  elsif l.action = 'delete_supply' then
    insert into supplies select * from jsonb_populate_record(null::supplies, d -> 'row');
  elsif l.action in ('delete_shift', 'delete_day', 'delete_all') then
    perform _sis_restore(d -> 'snap');
  elsif l.action = 'reset_pazari' then
    update users set eco_reset_at = (d ->> 'old')::timestamptz where id = (d ->> 'id')::int;
  elsif l.action = 'eco_period' then
    update users set eco_from = (d ->> 'from')::date, eco_to = (d ->> 'to')::date where id = (d ->> 'id')::int;
  elsif l.action = 'close_month' then
    delete from month_closings where store_id = (d ->> 'store_id')::int and month = d ->> 'month';
  elsif l.action = 'reopen_month' then
    insert into month_closings select * from jsonb_populate_record(null::month_closings, d -> 'row');
  else
    raise exception 'Ky veprim nuk mund të zhbëhet.';
  end if;

  update office_log set undone = true where id = l.id;
  insert into office_log (user_id, action, label) values (u.id, 'undo', 'Zhbërë: ' || l.label);
  return l.label;
end $$;

-- Turnet e mbyllura para këtij versioni marrin ID-në e ditës së tyre
do $$
declare r record;
begin
  for r in select id, closed_at, closed_by_name, auto_closed from shifts where closed_at is not null and day_id is null order by opened_at, id loop
    perform _sis_finish_shift(r.id, coalesce(r.closed_by_name, '—'), r.closed_at, r.auto_closed);
  end loop;
end $$;

-- Arkivi u hoq nga Zyra: agjentët e arkivuar kthehen në listë (mbeten të çaktivizuar)
update users set archived = false where role = 'agent' and archived;

-- Muaji aktual nuk mbyllet më (bllokonte shitjet e agjentëve): rihapet automatikisht
do $$
begin
  perform set_config('sis.allow_change', 'on', true);
  delete from month_closings where month >= _sis_month(now());
end $$;

-- ---------------------------------------------------------------------
-- v10: EMRI I NJË PRODUKTI / KATEGORIE VETËM PËR NJË DYQAN
-- ---------------------------------------------------------------------
create or replace function sis_rename(p_token text, p_kind text, p_id int, p_store_id int, p_name text) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_base text; v_old text; v_store text; v_name text := trim(coalesce(p_name, ''));
begin
  u := _sis_auth(p_token, 'office');
  if p_kind = 'product' then select name into v_base from products where id = p_id;
  elsif p_kind = 'category' then select name into v_base from categories where id = p_id;
  else raise exception 'Lloj i pavlefshëm.'; end if;
  if v_base is null then raise exception 'Nuk u gjet.'; end if;
  select name into v_store from stores where id = p_store_id;
  if v_store is null then raise exception 'Zgjidhni dyqanin.'; end if;
  if v_name = '' then raise exception 'Shkruani emrin.'; end if;
  select name into v_old from store_names where kind = p_kind and item_id = p_id and store_id = p_store_id;
  if v_name = v_base then
    delete from store_names where kind = p_kind and item_id = p_id and store_id = p_store_id;  -- kthehet te emri i përbashkët
  else
    insert into store_names (kind, item_id, store_id, name) values (p_kind, p_id, p_store_id, v_name)
    on conflict (kind, item_id, store_id) do update set name = excluded.name;
  end if;
  perform _sis_log(u, 'rename', format('Emër i ri vetëm për %s: %s → %s', v_store, coalesce(v_old, v_base), v_name),
                   jsonb_build_object('kind', p_kind, 'id', p_id, 'store_id', p_store_id, 'old', v_old));
  return true;
end $$;

-- v12: emri DHE çmimi i një produkti vetëm për një dyqan (dyqanet e tjera nuk preken)
create or replace function sis_store_product(p_token text, p_id int, p_store_id int, p_name text, p_price numeric) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
declare u users; p products; v_store text; v_old_name text; v_old_price numeric; v_name text := trim(coalesce(p_name, ''));
begin
  u := _sis_auth(p_token, 'office');
  select * into p from products where id = p_id;
  if p.id is null then raise exception 'Produkti nuk u gjet.'; end if;
  select name into v_store from stores where id = p_store_id;
  if v_store is null then raise exception 'Zgjidhni dyqanin.'; end if;
  if v_name = '' then raise exception 'Shkruani emrin.'; end if;
  if p_price is null or p_price < 0 then raise exception 'Shkruani çmimin.'; end if;
  select name into v_old_name from store_names where kind = 'product' and item_id = p_id and store_id = p_store_id;
  select price_lek into v_old_price from store_prices where item_id = p_id and store_id = p_store_id;
  if v_name = p.name then
    delete from store_names where kind = 'product' and item_id = p_id and store_id = p_store_id;
  else
    insert into store_names (kind, item_id, store_id, name) values ('product', p_id, p_store_id, v_name)
    on conflict (kind, item_id, store_id) do update set name = excluded.name;
  end if;
  if round(p_price, 2) = p.price_lek then
    delete from store_prices where item_id = p_id and store_id = p_store_id;   -- kthehet te çmimi i përbashkët
  else
    insert into store_prices (item_id, store_id, price_lek) values (p_id, p_store_id, round(p_price, 2))
    on conflict (item_id, store_id) do update set price_lek = excluded.price_lek;
  end if;
  perform _sis_log(u, 'store_product', format('Vetëm për %s: %s – %s LEK', v_store, v_name, round(p_price, 2)),
                   jsonb_build_object('id', p_id, 'store_id', p_store_id, 'old_name', v_old_name, 'old_price', v_old_price));
  return true;
end $$;

-- ---------------------------------------------------------------------
-- v10: FURNIZIMI (vetëm Zyra; nuk prek shitjet, Ekonominë apo agjentët)
-- ---------------------------------------------------------------------
create or replace function sis_supplies(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'type', s.type, 'currency', s.currency)
                     || _sis_supplier_stats(s.id) order by s.type, s.sort, s.name)
                   from suppliers s), '[]'::jsonb);
end $$;

-- Gjendja e një furnitori: lëvizjet me borxhin pas secilës dhe statistika të thjeshta
create or replace function _sis_supplier_stats(p_supplier int) returns jsonb
language sql stable as $$
  with m as (
    select x.*, case when x.kind = 'pagese' then -x.amount else x.amount end as delta from supplies x where x.supplier_id = p_supplier
  ), r as (
    select m.*, sum(delta) over (order by day, id) as balance from m
  ), fd as (select distinct day from m where kind = 'furnizim'),
     pd as (select distinct day from m where kind = 'pagese')
  select jsonb_build_object(
    'borxhi', coalesce((select sum(delta) from m), 0),
    'borxh_fillestar', coalesce((select sum(amount) from m where kind = 'borxh'), 0),
    'tot_furnizim', coalesce((select sum(amount) from m where kind = 'furnizim'), 0),
    'tot_pagese', coalesce((select sum(amount) from m where kind = 'pagese'), 0),
    'n_furnizim', (select count(*) from m where kind = 'furnizim'),
    'n_pagese', (select count(*) from m where kind = 'pagese'),
    'mes_furnizim', (select round(avg(amount), 2) from m where kind = 'furnizim'),
    'mes_pagese', (select round(avg(amount), 2) from m where kind = 'pagese'),
    'max_furnizim', (select max(amount) from m where kind = 'furnizim'),
    'max_pagese', (select max(amount) from m where kind = 'pagese'),
    'max_borxh', (select max(balance) from r),
    'cdo_furnizim', (select case when count(*) > 1 then round((max(day) - min(day))::numeric / (count(*) - 1), 1) end from fd),
    'cdo_pagese', (select case when count(*) > 1 then round((max(day) - min(day))::numeric / (count(*) - 1), 1) end from pd),
    'furnizim_fundit', (select max(day) from fd),
    'pagese_fundit', (select max(day) from pd),
    'dite_pa_furnizim', (select _sis_today() - max(day) from fd),
    'dite_pa_pagese', (select _sis_today() - max(day) from pd),
    'datat_furnizim', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'amount', t) order by day)
                       from (select day, sum(amount) t from m where kind = 'furnizim' group by day) z), '[]'::jsonb),
    'muaj', coalesce((select jsonb_agg(z order by z.month desc) from (
                select to_char(day, 'YYYY-MM') as month,
                       coalesce(sum(amount) filter (where kind = 'furnizim'), 0) furnizim,
                       count(*) filter (where kind = 'furnizim') n_furnizim,
                       coalesce(sum(amount) filter (where kind = 'pagese'), 0) pagese,
                       (array_agg(balance order by day desc, id desc))[1] borxhi_fund
                from r group by 1) z), '[]'::jsonb),
    'count', (select count(*) from m),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'day', day, 'kind', kind, 'amount', amount, 'note', note,
                        'balance', balance) order by day desc, id desc)
                       from r), '[]'::jsonb))
$$;

drop function if exists sis_supply_save(text, int, int, date, numeric, text);
-- v12: BORXHE TË TJERA – shton ose riemërton një person (borxhet që dyqani ka marrë)
create or replace function sis_person_save(p_token text, p_id int, p_name text, p_currency text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_old jsonb; v_name text := trim(coalesce(p_name, ''));
begin
  u := _sis_auth(p_token, 'office');
  if v_name = '' then raise exception 'Shkruani emrin e personit.'; end if;
  if p_currency is null or p_currency not in ('EUR', 'LEK') then raise exception 'Zgjidhni monedhën.'; end if;
  if exists (select 1 from suppliers where lower(name) = lower(v_name) and id is distinct from p_id) then
    raise exception 'Ky emër ekziston tashmë.';
  end if;
  if p_id is null then
    insert into suppliers (name, type, currency, sort) values (v_name, 'person', p_currency, 100) returning id into v_id;
    perform _sis_log(u, 'person_add', 'Person i ri (borxhe të tjera): ' || v_name, jsonb_build_object('id', v_id));
  else
    select to_jsonb(x) into v_old from suppliers x where id = p_id and type = 'person';
    if v_old is null then raise exception 'Personi nuk u gjet.'; end if;
    update suppliers set name = v_name, currency = p_currency where id = p_id returning id into v_id;
    perform _sis_log(u, 'person_edit', 'Ndryshim personi: ' || v_name, jsonb_build_object('old', v_old));
  end if;
  return v_id;
end $$;

create or replace function sis_supply_save(p_token text, p_id int, p_supplier_id int, p_day date, p_amount numeric, p_note text, p_kind text default 'furnizim') returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_old jsonb; v_sup text; v_lbl text;
begin
  u := _sis_auth(p_token, 'office');
  select name into v_sup from suppliers where id = p_supplier_id;
  if v_sup is null then raise exception 'Zgjidhni furnitorin.'; end if;
  if p_day is null then raise exception 'Shkruani datën e furnizimit.'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Shuma duhet të jetë më e madhe se zero.'; end if;
  if p_kind is null or p_kind not in ('furnizim', 'pagese', 'borxh') then raise exception 'Lloj i pavlefshëm.'; end if;
  v_lbl := case p_kind when 'pagese' then 'Pagesë' when 'borxh' then 'Borxh fillestar' else 'Furnizim' end;
  if p_id is null then
    insert into supplies (supplier_id, day, amount, note, created_by, kind)
    values (p_supplier_id, p_day, round(p_amount, 2), nullif(trim(coalesce(p_note, '')), ''), u.id, p_kind) returning id into v_id;
    perform _sis_log(u, 'supply_add', format('%s: %s – %s EUR (%s)', v_lbl, v_sup, round(p_amount, 2), to_char(p_day, 'DD.MM.YYYY')),
                     jsonb_build_object('id', v_id));
  else
    select to_jsonb(x) into v_old from supplies x where id = p_id;
    if v_old is null then raise exception 'Furnizimi nuk u gjet.'; end if;
    update supplies set supplier_id = p_supplier_id, day = p_day, amount = round(p_amount, 2), kind = p_kind,
           note = nullif(trim(coalesce(p_note, '')), '') where id = p_id returning id into v_id;
    perform _sis_log(u, 'supply_edit', format('Ndryshim (%s): %s – %s EUR (%s)', lower(v_lbl), v_sup, round(p_amount, 2), to_char(p_day, 'DD.MM.YYYY')),
                     jsonb_build_object('old', v_old));
  end if;
  return v_id;
end $$;

-- ---------------------------------------------------------------------
-- v12: MUJORE – ID-të e selektuara ruhen si raport mujor (kopje e shifrave)
-- ---------------------------------------------------------------------
create or replace function sis_monthly_create(p_token text, p_agent_id int, p_day_ids jsonb, p_title text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_data jsonb; v_id int; v_title text := trim(coalesce(p_title, ''));
begin
  u := _sis_auth(p_token, 'office');
  if v_title = '' then raise exception 'Shkruani emrin e muajit (p.sh. Nëntor 2026).'; end if;
  v_data := sis_economy_calc(p_token, p_agent_id, p_day_ids);
  insert into monthly_reports (agent_id, title, data, created_by) values (p_agent_id, v_title, v_data, u.id) returning id into v_id;
  update sis_days set monthly_id = v_id
   where agent_id = p_agent_id and id in (select x::int from jsonb_array_elements_text(p_day_ids) x);
  perform _sis_log(u, 'monthly_add', format('Mujore: %s (%s ID) – %s', v_title, v_data ->> 'dite', v_data -> 'agent' ->> 'store_name'),
                   jsonb_build_object('id', v_id));
  return v_id;
end $$;

create or replace function sis_monthly_list(p_token text, p_agent_id int) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'title', m.title, 'created_at', m.created_at, 'data', m.data)
                   order by m.id desc) from monthly_reports m where m.agent_id = p_agent_id), '[]'::jsonb);
end $$;

-- Fshin ID-të e selektuara të një agjenti (turnet, faturat, pagesat e tyre). Kërkon kodin. Mund të zhbëhet.
create or replace function sis_delete_days(p_token text, p_agent_id int, p_day_ids jsonb, p_pin text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; r record; v_snaps jsonb := '[]'::jsonb; n int := 0; v_codes text;
begin
  u := _sis_auth(p_token, 'office');
  perform _sis_check_pin(p_pin);
  select string_agg(code, ', ' order by seq) into v_codes from sis_days
   where agent_id = p_agent_id and id in (select x::int from jsonb_array_elements_text(coalesce(p_day_ids, '[]'::jsonb)) x);
  if v_codes is null then raise exception 'Selektoni të paktën një ID.'; end if;
  for r in select id from sis_days where agent_id = p_agent_id
             and id in (select x::int from jsonb_array_elements_text(p_day_ids) x) order by seq loop
    v_snaps := v_snaps || jsonb_build_array(_sis_wipe(null, r.id, null));
    n := n + 1;
  end loop;
  perform _sis_log(u, 'delete_days', format('Fshirje e %s ID: %s', n, left(v_codes, 200)), jsonb_build_object('snaps', v_snaps));
  return n;
end $$;

-- ---------------------------------------------------------------------
-- SIGURIA: mbyll tabelat dhe lejo vetëm funksionet sis_*
-- ---------------------------------------------------------------------
alter table stores         enable row level security;
alter table users          enable row level security;
alter table sessions       enable row level security;
alter table login_attempts enable row level security;
alter table categories     enable row level security;
alter table products       enable row level security;
alter table shifts         enable row level security;
alter table invoices       enable row level security;
alter table invoice_items  enable row level security;
alter table ledger         enable row level security;
alter table month_closings enable row level security;
alter table office_log     enable row level security;
alter table sis_meta       enable row level security;
alter table saved_logins   enable row level security;
alter table sis_settings   enable row level security;
alter table sis_days       enable row level security;
alter table store_names    enable row level security;
alter table suppliers      enable row level security;
alter table supplies       enable row level security;
alter table store_prices   enable row level security;
alter table monthly_reports enable row level security;

do $$
declare f record; has_roles boolean := exists (select 1 from pg_roles where rolname = 'anon');
begin
  if has_roles then
    execute 'revoke all on all tables in schema public from anon, authenticated';
    execute 'revoke all on all sequences in schema public from anon, authenticated';
  end if;
  for f in
    select p.oid::regprocedure as sig, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public' and (p.proname like 'sis\_%' or p.proname like '\_sis\_%')
  loop
    execute format('revoke all on function %s from public', f.sig);
    if has_roles then
      execute format('revoke all on function %s from anon, authenticated', f.sig);
      if f.proname like 'sis\_%' then
        execute format('grant execute on function %s to anon, authenticated', f.sig);
      end if;
    end if;
  end loop;
end $$;

-- Fund. SIS është gati.
