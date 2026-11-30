-- =====================================================================
--  SIS – PËRDITËSIMI 11: Furnizimi me pagesa dhe borxhin aktual
--
--  Supabase → SQL Editor → New query → ngjisni GJITHË këtë skedar → Run.
--  I SIGURT: shton vetëm kolonën "kind" te furnizimet (të gjitha furnizimet
--  ekzistuese mbeten "furnizim") dhe përditëson funksionet e Furnizimit.
--  Nuk prek faturat, turnet, ID-të, pagesat e Ekonomisë apo pazarin.
-- =====================================================================

-- v11: çdo lëvizje e furnitorit është furnizim (+ borxh), pagesë (− borxh) ose borxh fillestar
alter table supplies add column if not exists kind text not null default 'furnizim';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'supplies_kind_chk') then
    alter table supplies add constraint supplies_kind_chk check (kind in ('furnizim', 'pagese', 'borxh'));
  end if;
end $$;


drop function if exists sis_supply_save(text, int, int, date, numeric, text);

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
    'cdo_furnizim', (select case when count(*) > 1 then round((max(day) - min(day))::numeric / (count(*) - 1), 1) end from fd),
    'cdo_pagese', (select case when count(*) > 1 then round((max(day) - min(day))::numeric / (count(*) - 1), 1) end from pd),
    'furnizim_fundit', (select max(day) from fd),
    'pagese_fundit', (select max(day) from pd),
    'datat_furnizim', coalesce((select jsonb_agg(jsonb_build_object('day', day, 'amount', t) order by day)
                       from (select day, sum(amount) t from m where kind = 'furnizim' group by day) z), '[]'::jsonb),
    'count', (select count(*) from m),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'day', day, 'kind', kind, 'amount', amount, 'note', note,
                        'balance', balance) order by day desc, id desc)
                       from r), '[]'::jsonb))
$$;



create or replace function sis_supplies(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) || _sis_supplier_stats(s.id) order by s.sort, s.id)
                   from suppliers s), '[]'::jsonb);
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
