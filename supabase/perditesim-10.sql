-- =====================================================================
--  SIS – PËRDITËSIMI 10: Furnizimi + emrat e produkteve sipas dyqanit
--
--  Supabase → SQL Editor → New query → ngjisni GJITHË këtë skedar → Run.
--  I SIGURT: vetëm SHTON tabela të reja dhe përditëson funksione.
--  Nuk fshin dhe nuk ndryshon asnjë faturë, turn, ID, pagesë apo pazar.
-- =====================================================================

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
insert into suppliers (name, sort) values ('Fatoni', 1), ('Malli i Fushë Kosovës', 2), ('Turqia', 3) on conflict (name) do nothing;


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
                      'price_lek', p.price_lek, 'price_eur', p.price_eur) order by p.price_lek nulls last, coalesce(n.name, p.name))
                    from products p left join store_names n on n.kind = 'product' and n.item_id = p.id and n.store_id = u.store_id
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
declare u users; v_id int; v_old jsonb; v_names jsonb;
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
    update products set name = trim(p_name), category_id = p_category_id, price_lek = p_price_lek, price_eur = p_price_eur
     where id = p_id returning id into v_id;
    perform _sis_log(u, 'edit_product', 'Ndryshim produkti (të gjitha dyqanet): ' || trim(p_name),
                     jsonb_build_object('old', v_old, 'old_names', v_names));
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
        from store_names n), '[]'::jsonb));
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
    perform _sis_log(u, 'delete_supply', format('Fshirje furnizimi: %s – %s EUR (%s)',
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
           amount = (d -> 'old' ->> 'amount')::numeric, note = d -> 'old' ->> 'note'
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



create or replace function sis_supplies(p_token text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare u users;
begin
  u := _sis_auth(p_token, 'office');
  return coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name,
            'total', coalesce((select sum(amount) from supplies x where x.supplier_id = s.id), 0),
            'count', (select count(*) from supplies x where x.supplier_id = s.id),
            'items', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'day', x.day, 'amount', x.amount, 'note', x.note)
                        order by x.day desc, x.id desc) from supplies x where x.supplier_id = s.id), '[]'::jsonb))
          order by s.sort, s.id) from suppliers s), '[]'::jsonb);
end $$;



create or replace function sis_supply_save(p_token text, p_id int, p_supplier_id int, p_day date, p_amount numeric, p_note text) returns int
language plpgsql security definer set search_path = public, extensions as $$
declare u users; v_id int; v_old jsonb; v_sup text;
begin
  u := _sis_auth(p_token, 'office');
  select name into v_sup from suppliers where id = p_supplier_id;
  if v_sup is null then raise exception 'Zgjidhni furnitorin.'; end if;
  if p_day is null then raise exception 'Shkruani datën e furnizimit.'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'Shuma duhet të jetë më e madhe se zero.'; end if;
  if p_id is null then
    insert into supplies (supplier_id, day, amount, note, created_by)
    values (p_supplier_id, p_day, round(p_amount, 2), nullif(trim(coalesce(p_note, '')), ''), u.id) returning id into v_id;
    perform _sis_log(u, 'supply_add', format('Furnizim i ri: %s – %s EUR (%s)', v_sup, round(p_amount, 2), to_char(p_day, 'DD.MM.YYYY')),
                     jsonb_build_object('id', v_id));
  else
    select to_jsonb(x) into v_old from supplies x where id = p_id;
    if v_old is null then raise exception 'Furnizimi nuk u gjet.'; end if;
    update supplies set supplier_id = p_supplier_id, day = p_day, amount = round(p_amount, 2),
           note = nullif(trim(coalesce(p_note, '')), '') where id = p_id returning id into v_id;
    perform _sis_log(u, 'supply_edit', format('Ndryshim furnizimi: %s – %s EUR (%s)', v_sup, round(p_amount, 2), to_char(p_day, 'DD.MM.YYYY')),
                     jsonb_build_object('old', v_old));
  end if;
  return v_id;
end $$;



alter table store_names enable row level security;
alter table suppliers   enable row level security;
alter table supplies    enable row level security;
revoke all on store_names, suppliers, supplies from anon, authenticated;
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
