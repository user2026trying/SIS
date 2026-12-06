-- =====================================================================
--  SIS – PËRDITËSIMI 12: çmimet sipas dyqanit, statistikat e furnizimit,
--  Borxhe të tjera, Mujore dhe fshirja e ID-ve të selektuara.
--
--  Supabase → SQL Editor → New query → ngjisni GJITHË këtë skedar → Run.
--  I SIGURT: vetëm SHTON tabela/kolona të reja dhe përditëson funksione.
--  Nuk fshin dhe nuk ndryshon asnjë faturë, turn, ID, pagesë, furnizim apo pazar.
-- =====================================================================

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



create or replace function sis_supplies(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'type', s.type, 'currency', s.currency)
                     || _sis_supplier_stats(s.id) order by s.type, s.sort, s.name)
                   from suppliers s), '[]'::jsonb);
end $$;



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



revoke all on store_prices, monthly_reports from anon, authenticated;
alter table store_prices    enable row level security;
alter table monthly_reports enable row level security;
revoke all on all sequences in schema public from anon, authenticated;

-- lejet: vetëm funksionet sis_* janë të aksesueshme nga shfletuesi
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
