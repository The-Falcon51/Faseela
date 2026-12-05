-- Admin "Automationen" and "Systemstatus" ran into the 8 s statement timeout (HTTP 500).
--
-- Cause: cron.job_run_details had grown to ~110k rows (128 MB) because the live private.ops_check() had lost its call to
-- private.prune_monitoring() (drift from 20261026000210). pg_cron's table has no index on (jobid, start_time) and the
-- schema is owned by supabase_admin, so no index can be added; the admin functions scanned it once or twice PER job.
--
-- Fix:
--   1. ops_check() calls prune_monitoring() again (keeps 7 days of cron history, as designed).
--   2. One-time prune now, so the admin views recover immediately.
--   3. admin_automation_state() and admin_system_status() read the run history in one pass instead of 2 scans per job.
-- Reversible: the previous function bodies are in 20261026000200 / 20261026000210 / 20261116000100.

create or replace function private.ops_check()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_failed integer := (select count(*) from private.email_outbox where status = 'failed' and created_at > now() - interval '24 hours');
  v_errors integer := (select count(*) from private.client_errors where created_at > now() - interval '1 hour');
  v_last timestamptz := (select (value ->> 'at')::timestamptz from private.ops_state where key = 'last_alert');
begin
  if (v_failed > 0 or v_errors >= 50) and (v_last is null or v_last < now() - interval '6 hours') then
    perform private.notify_role('admin', 'ops_alert', jsonb_build_object('failedEmails', v_failed, 'clientErrorsLastHour', v_errors));
    insert into private.ops_state (key, value) values ('last_alert', jsonb_build_object('at', now()))
    on conflict (key) do update set value = excluded.value, updated_at = now();
  end if;
  perform private.prune_monitoring();
  return jsonb_build_object('failedEmails', v_failed, 'clientErrorsLastHour', v_errors);
end;
$$;
revoke all on function private.ops_check() from public, anon, authenticated;

create or replace function private.admin_automation_state()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_role('{}'::text[]);
begin
  return jsonb_build_object(
    'rules', (select coalesce(jsonb_agg(jsonb_build_object('key', a.key, 'enabled', a.enabled, 'days', coalesce((a.config ->> 'days')::integer, 2),
        'updatedAt', private.epoch_ms(a.updated_at), 'lastRunAt', private.epoch_ms(a.last_run_at), 'lastResult', a.last_result) order by a.key), '[]'::jsonb)
        from private.automation_rules a),
    -- One pass over the run history for the latest run per job, one for the failures of the last 24 h.
    'jobs', (select coalesce(jsonb_agg(jsonb_build_object('name', j.jobname, 'schedule', j.schedule, 'active', j.active,
        'lastStatus', l.status, 'lastStart', private.epoch_ms(l.start_time),
        'lastDurationMs', round(extract(epoch from (l.end_time - l.start_time)) * 1000),
        'failures24h', coalesce(f.n, 0)) order by j.jobname), '[]'::jsonb)
        from cron.job j
        left join (select distinct on (d.jobid) d.jobid, d.status, d.start_time, d.end_time
                     from cron.job_run_details d order by d.jobid, d.start_time desc) l on l.jobid = j.jobid
        left join (select d.jobid, count(*) as n from cron.job_run_details d
                    where d.status = 'failed' and d.start_time > now() - interval '24 hours' group by d.jobid) f on f.jobid = j.jobid
       where j.jobname like 'faseela-%'),
    'log', (select coalesce(jsonb_agg(jsonb_build_object('rule', x.rule, 'subject', x.subject, 'at', private.epoch_ms(x.created_at)) order by x.created_at desc), '[]'::jsonb)
        from (select * from private.automation_log order by created_at desc limit 30) x));
end;
$$;

create or replace function private.admin_system_status(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.require_role('{}'::text[]);
  return jsonb_build_object(
    'generatedAt', private.epoch_ms(now()),
    'outbox', jsonb_build_object(
      'pending', (select count(*) from private.email_outbox where status in ('pending', 'sending')),
      'failed', (select count(*) from private.email_outbox where status = 'failed'),
      'sent24h', (select count(*) from private.email_outbox where status = 'sent' and sent_at > now() - interval '24 hours'),
      'lastError', (select last_error from private.email_outbox where last_error is not null order by claimed_at desc nulls last limit 1)),
    'clientErrors', jsonb_build_object(
      'last24h', (select count(*) from private.client_errors where created_at > now() - interval '24 hours'),
      'top', coalesce((select jsonb_agg(jsonb_build_object('message', e.message, 'count', e.n, 'lastSeen', private.epoch_ms(e.last_seen)) order by e.n desc)
                        from (select message, count(*) as n, max(created_at) as last_seen
                                from private.client_errors where created_at > now() - interval '24 hours'
                               group by message order by n desc limit 5) e), '[]'::jsonb)),
    'reviews', jsonb_build_object(
      'paymentsPending', (select count(*) from public.investment_requests where status = 'under_review'),
      'paymentsOverdue', (select count(*) from public.investment_requests where status = 'under_review' and sla_breached),
      'farmerUpdatesPending', (select count(*) from public.farmer_updates where status = 'pending_review'),
      'batchesPending', (select count(*) from public.pressing_batches where status = 'pending_review'),
      'roleApplicationsPending', (select count(*) from public.role_applications where status = 'pending')),
    'jobs', coalesce((select jsonb_agg(jsonb_build_object('name', j.jobname, 'lastStatus', d.status, 'lastRun', private.epoch_ms(d.end_time)))
                       from cron.job j
                       left join (select distinct on (r.jobid) r.jobid, r.status, r.end_time
                                    from cron.job_run_details r order by r.jobid, r.start_time desc) d on d.jobid = j.jobid
                      where j.jobname like 'faseela-%'), '[]'::jsonb)
  );
end;
$$;

revoke all on function private.admin_automation_state(), private.admin_system_status(jsonb) from public, anon;
grant execute on function private.admin_automation_state(), private.admin_system_status(jsonb) to authenticated;

-- Recover now instead of at the next hourly ops check.
select private.prune_monitoring();
