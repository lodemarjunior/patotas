-- Cópia de competência: preserva a isenção e a existência/valor da mensalidade,
-- mas zera todos os pagamentos e não copia multas.
-- Necessário aplicar no Supabase (por exemplo: supabase db push).
create or replace function public.copy_members(source_month text, target_month text)
returns integer
language plpgsql
security invoker
set search_path = ''
as $$
declare
  src record;
  new_id bigint;
  copied_count integer := 0;
begin
  if source_month is null or target_month is null
     or source_month !~ '^\d{4}-(0[1-9]|1[0-2])$'
     or target_month !~ '^\d{4}-(0[1-9]|1[0-2])$'
     or source_month = target_month then
    raise exception 'Mês de origem inválido' using errcode = '22023';
  end if;

  -- Impede cópias concorrentes para a mesma competência do mesmo usuário.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(auth.uid()::text || ':' || target_month, 0)
  );

  if exists (select 1 from public.members
             where user_id = auth.uid() and month = target_month) then
    raise exception 'Este mês já possui membros cadastrados' using errcode = '23505';
  end if;

  for src in
    select m.name, m.exempt, d.amount as due_amount
    from public.members m
    left join public.dues d on d.member_id = m.id and d.user_id = m.user_id
    where m.user_id = auth.uid() and m.month = source_month
    order by m.id
  loop
    insert into public.members (month, name, exempt)
      values (target_month, src.name, src.exempt)
      returning id into new_id;

    if not src.exempt and src.due_amount is not null then
      insert into public.dues (member_id, amount, paid_at)
        values (new_id, src.due_amount, null);
    end if;

    copied_count := copied_count + 1;
  end loop;

  if copied_count = 0 then
    raise exception 'Mês de origem inválido' using errcode = '22023';
  end if;

  return copied_count;
end;
$$;

revoke execute on function public.copy_members(text, text) from public, anon;
grant execute on function public.copy_members(text, text) to authenticated;
