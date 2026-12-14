-- Read-only verification for 20261213180338_task_zones.sql.

-- 1) TASK is an allowed zone type. Expect the check to list 'TASK'.
select pg_get_constraintdef(oid)
from pg_constraint
where conname = 'game_zones_type_check';

-- 2) Clients cannot read task progress. Expect: false, false.
select
  has_table_privilege('anon', 'public.game_task_runs', 'select') as anon_select,
  has_table_privilege('authenticated', 'public.game_task_runs', 'select') as auth_select;

-- 3) Only start_task / complete_task are callable, and only when signed in.
-- Expect: start_task t/f, complete_task t/f, task_zone_check f/f.
select
  p.proname,
  has_function_privilege('authenticated', p.oid, 'execute') as authenticated,
  has_function_privilege('anon', p.oid, 'execute') as anon
from pg_proc p
join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public'
  and p.proname in ('start_task', 'complete_task', 'task_zone_check')
order by p.proname;
