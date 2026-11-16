-- =====================================================================
--  SIS – HEQ të dhënat e testit (dyqani dhe agjenti TEST me 30 ID-të e tij).
--  Të dhënat e 5 Maji dhe Myslymshyri nuk preken.
-- =====================================================================
do $$
declare v_agent int; v_store int;
begin
  select id, store_id into v_agent, v_store from users where lower(username) = 'test' and role = 'agent';
  if v_agent is null then
    raise notice 'Nuk ka të dhëna testi.';
    return;
  end if;
  perform set_config('sis.allow_change', 'on', true);
  delete from ledger where agent_id = v_agent or user_id = v_agent;
  delete from invoice_items where invoice_id in (select id from invoices where agent_id = v_agent);
  delete from invoices where agent_id = v_agent;
  delete from shifts where agent_id = v_agent;
  delete from sis_days where agent_id = v_agent;
  delete from users where id = v_agent;
  delete from stores where id = v_store and name = 'TEST';
end $$;
