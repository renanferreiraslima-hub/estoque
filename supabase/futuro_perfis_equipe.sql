-- AINDA NÃO APLICADO: usar quando a loja tiver mais usuários (vendedores).
-- Perfis da equipe: o primeiro usuário a entrar vira administrador, os demais vendedores.
create table if not exists public.perfis (
  id uuid primary key references auth.users(id) on delete cascade,
  nome text not null default '',
  email text not null default '',
  papel text not null default 'vendedor' check (papel in ('admin','vendedor')),
  criado_em timestamptz not null default now()
);
alter table public.perfis enable row level security;

create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.perfis where id = auth.uid() and papel = 'admin');
$$;

create or replace function public.perfis_antes_inserir() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.perfis) then new.papel := 'admin';
  elsif not public.is_admin() then new.papel := 'vendedor';
  end if;
  return new;
end $$;
drop trigger if exists perfis_bi on public.perfis;
create trigger perfis_bi before insert on public.perfis for each row execute function public.perfis_antes_inserir();

drop policy if exists perfis_ler on public.perfis;
drop policy if exists perfis_criar on public.perfis;
drop policy if exists perfis_admin on public.perfis;
drop policy if exists perfis_admin_del on public.perfis;
create policy perfis_ler on public.perfis for select to authenticated using (true);
create policy perfis_criar on public.perfis for insert to authenticated with check (id = auth.uid() or public.is_admin());
create policy perfis_admin on public.perfis for update to authenticated using (public.is_admin()) with check (public.is_admin());
create policy perfis_admin_del on public.perfis for delete to authenticated using (public.is_admin() and id <> auth.uid());
grant select, insert, update, delete on public.perfis to authenticated;
revoke all on public.perfis from anon;

-- Excluir registros: só administrador. Ler, criar e alterar: toda a equipe.
do $$
declare t text;
begin
  foreach t in array array['produtos','clientes','vendas','fiado_lancamentos'] loop
    execute format('drop policy if exists equipe_tudo on public.%I', t);
    execute format('drop policy if exists equipe_ler on public.%I', t);
    execute format('drop policy if exists equipe_criar on public.%I', t);
    execute format('drop policy if exists equipe_alterar on public.%I', t);
    execute format('drop policy if exists admin_excluir on public.%I', t);
    execute format('create policy equipe_ler on public.%I for select to authenticated using (true)', t);
    execute format('create policy equipe_criar on public.%I for insert to authenticated with check (true)', t);
    execute format('create policy equipe_alterar on public.%I for update to authenticated using (true) with check (true)', t);
    execute format('create policy admin_excluir on public.%I for delete to authenticated using (public.is_admin())', t);
  end loop;
end $$;

-- Observação nos lançamentos do fiado (ex.: saldo trazido do sistema antigo)
alter table public.fiado_lancamentos add column if not exists obs text not null default '';
