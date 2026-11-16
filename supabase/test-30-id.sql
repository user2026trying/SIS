-- =====================================================================
--  SIS – TË DHËNA TESTI: 30 ID me turne të mbyllura dhe produkte të shitura
--
--  Krijon një dyqan dhe agjent të veçantë me emrin TEST, që të dhënat e
--  vërteta të 5 Maji dhe Myslymshyri të mos preken fare.
--  Për t'i hequr: ekzekutoni skedarin test-fshi.sql
-- =====================================================================
do $$
declare
  v_store int; v_agent int; v_office int; v_day int; v_shift int; v_inv int; v_n int;
  d date; i int; t int; nt int; k int; ni int; v_open timestamptz; v_ts timestamptz; v_total numeric;
  p record;
  emrat text[] := array['Kristina', 'Fabina', 'Ana', 'Mira', 'Elira'];
  shp   text[] := array['Drita', 'Uji', 'Furnizim', 'Transport'];
begin
  if exists (select 1 from users where lower(username) = 'test') then
    raise exception 'Të dhënat e testit ekzistojnë tashmë. Ekzekutoni fillimisht test-fshi.sql.';
  end if;
  if not exists (select 1 from products where not archived and price_lek is not null) then
    raise exception 'Nuk ka produkte. Ekzekutoni fillimisht sis.sql.';
  end if;

  insert into stores (name, code) values ('TEST', 'TEST') on conflict do nothing;
  select id into v_store from stores where name = 'TEST';
  select id into v_office from users where role = 'office' order by id limit 1;
  insert into users (username, password_hash, full_name, role, store_id)
  values ('test', extensions.crypt('test1234', extensions.gen_salt('bf')), 'TEST', 'agent', v_store)
  returning id into v_agent;

  for i in 1..30 loop
    d := _sis_today() - (31 - i);                      -- 30 ditë radhazi, deri dje
    insert into sis_days (agent_id, store_id, day, seq, code)
    values (v_agent, v_store, d, i, lpad(i::text, 3, '0') || '-TEST') returning id into v_day;

    nt := 1 + floor(random() * 3)::int;                -- 1 deri 3 turne në ditë
    for t in 1..nt loop
      v_open := _sis_day_start(d) + interval '8 hours' + (t - 1) * interval '4 hours' + random() * interval '20 minutes';
      insert into shifts (agent_id, store_id, opened_at, closed_at, closed_by_name, day_id, turn_no)
      values (v_agent, v_store, v_open, v_open + interval '3 hours 30 minutes',
              emrat[1 + floor(random() * 5)::int], v_day, t)
      returning id into v_shift;

      ni := 3 + floor(random() * 10)::int;             -- 3 deri 12 fatura në turn
      for k in 1..ni loop
        v_ts := v_open + random() * interval '3 hours 20 minutes';
        update stores set inv_counter = inv_counter + 1 where id = v_store returning inv_counter into v_n;
        insert into invoices (number, store_id, agent_id, shift_id, currency, method, total, paid, change_amount, local_time, created_at)
        values ('TEST-' || to_char(d, 'YYYY') || '-' || lpad(v_n::text, 6, '0'), v_store, v_agent, v_shift, 'LEK', 'cash', 0, 0, 0,
                to_char(v_ts at time zone 'Europe/Tirane', 'HH24:MI'), v_ts)
        returning id into v_inv;

        v_total := 0;                                  -- 1 deri 3 produkte të rastësishme në faturë
        for p in select id, name, price_lek from products where not archived and price_lek is not null
                 order by random() limit 1 + floor(random() * 3)::int loop
          insert into invoice_items (invoice_id, product_id, name, price, qty, line_total)
          values (v_inv, p.id, p.name, p.price_lek, 1, p.price_lek);
          v_total := v_total + p.price_lek;
        end loop;
        update invoices set total = v_total, paid = v_total where id = v_inv;
        insert into ledger (store_id, user_id, shift_id, invoice_id, kind, method, currency, amount, note, created_at)
        values (v_store, v_agent, v_shift, v_inv, 'shitje', 'cash', 'LEK', v_total, 'Fatura test', v_ts);
      end loop;
      update shifts set totals = _sis_totals(null, null, null, v_shift, null) where id = v_shift;
    end loop;

    -- pagesa: qeraja te ID 001, pagat te ID 015 dhe 030, shpenzime të vogla të rastësishme
    if i = 1 then
      insert into ledger (store_id, user_id, agent_id, day_id, kind, method, currency, amount, note)
      values (v_store, v_office, v_agent, v_day, 'dalje', 'cash', 'LEK', -30000, 'Qeraja');
    end if;
    if i in (15, 30) then
      insert into ledger (store_id, user_id, agent_id, day_id, kind, method, currency, amount, note)
      values (v_store, v_office, v_agent, v_day, 'dalje', 'cash', 'LEK', -45000, 'Paga e punëtorëve');
    end if;
    if random() < 0.3 then
      insert into ledger (store_id, user_id, agent_id, day_id, kind, method, currency, amount, note)
      values (v_store, v_office, v_agent, v_day, 'dalje', 'cash', 'LEK',
              -(500 + floor(random() * 30)::int * 100), shp[1 + floor(random() * 4)::int]);
    end if;
  end loop;
end $$;
