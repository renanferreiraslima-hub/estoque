-- Contas que a equipe confere todo dia (bancos, maquininha, carteiras)
create table if not exists public.contas_receb (
  id text primary key,
  nome text not null,
  forma text not null default 'pix' check (forma in ('pix','credito','debito','dinheiro')),
  ordem integer not null default 0,
  ativa boolean not null default true
);
-- Rotina do dia: uma linha por data (AAAA-MM-DD)
create table if not exists public.rotinas (
  id text primary key,
  contas jsonb not null default '{}'::jsonb,
  cobrancas_em timestamptz,
  concluida_em timestamptz,
  por text
);
alter table public.fiado_lancamentos add column if not exists conta_receb text;
do $$
declare t text;
begin
  foreach t in array array['contas_receb','rotinas'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists equipe_tudo on public.%I', t);
    execute format('create policy equipe_tudo on public.%I for all to authenticated using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('revoke all on public.%I from anon', t);
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;
