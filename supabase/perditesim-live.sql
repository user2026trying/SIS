-- SIS – përditësim i vogël: faturat LIVE të turnit të hapur. Ngjiteni te Supabase → SQL Editor → Run.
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

revoke all on function sis_open_invoices(text, int) from public;
grant execute on function sis_open_invoices(text, int) to anon, authenticated;
