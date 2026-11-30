-- =====================================================================
--  SIS – GJENDJA REALE E FATONIT (borxhi fillestar, furnizimet, pagesat)
--
--  Ekzekutojeni NJË herë, PAS perditesim-11.sql.
--  Nëse e ekzekutoni përsëri, nuk shton dyfish (kontrollon çdo rresht).
--  Borxhi në fund: 9 130,00 EUR (30.11.2026).
-- =====================================================================
do $$
declare v_sup int; v_office int; r record; n int := 0;
begin
  select id into v_sup from suppliers where name = 'Fatoni';
  if v_sup is null then raise exception 'Furnitori Fatoni nuk u gjet. Ekzekutoni fillimisht perditesim-10.sql.'; end if;
  select id into v_office from users where role = 'office' order by id limit 1;
  for r in select * from (values
      ('2026-09-25'::date, 'borxh',    16300.00, 'Borxhi fillestar'),
      ('2026-09-30'::date, 'pagese',    2100.00, null),
      ('2026-10-05'::date, 'pagese',    2000.00, null),
      ('2026-10-06'::date, 'furnizim',  2482.00, null),
      ('2026-10-07'::date, 'furnizim',  1693.00, null),
      ('2026-10-10'::date, 'pagese',    4000.00, null),
      ('2026-10-12'::date, 'furnizim',    96.00, null),
      ('2026-10-17'::date, 'furnizim',  3321.00, null),
      ('2026-10-29'::date, 'pagese',    3000.00, null),
      ('2026-10-30'::date, 'furnizim',  4215.00, null),
      ('2026-11-03'::date, 'pagese',    2100.00, null),
      ('2026-11-06'::date, 'furnizim',  2508.00, null),
      ('2026-11-07'::date, 'pagese',    4880.00, null),
      ('2026-11-07'::date, 'furnizim',   515.00, null),
      ('2026-11-07'::date, 'furnizim',   360.00, null),
      ('2026-11-16'::date, 'pagese',    2000.00, null),
      ('2026-11-18'::date, 'furnizim',  2720.00, null),
      ('2026-11-21'::date, 'pagese',    2000.00, null),
      ('2026-11-30'::date, 'pagese',    3000.00, null)
    ) as t(day, kind, amount, note)
  loop
    if not exists (select 1 from supplies x where x.supplier_id = v_sup and x.day = r.day and x.kind = r.kind and x.amount = r.amount) then
      insert into supplies (supplier_id, day, kind, amount, note, created_by) values (v_sup, r.day, r.kind, r.amount, r.note, v_office);
      n := n + 1;
    end if;
  end loop;
  raise notice 'U shtuan % rreshta për Fatonin.', n;
end $$;
