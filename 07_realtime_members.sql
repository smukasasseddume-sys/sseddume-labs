-- Sseddume Labs 1.9.2: tell phones at once when the owner suspends a worker or changes what they may do.
-- Run once in Supabase > SQL Editor. Safe to run again.
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'members') then
    alter publication supabase_realtime add table public.members;
  end if;
end $$;
