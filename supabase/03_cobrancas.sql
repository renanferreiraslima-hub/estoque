-- Contas Pix da loja (pode haver mais de um titular)
create table if not exists public.contas_pix (
  id text primary key,
  nome text not null,
  chave text not null,
  tipo text not null default 'aleatoria' check (tipo in ('cpf','cnpj','telefone','email','aleatoria')),
  cidade text not null default 'BELFORD ROXO',
  atualizado_em timestamptz not null default now()
);
-- Histórico das cobranças enviadas (no dia, 3 e 10 dias depois)
create table if not exists public.cobrancas (
  id text primary key,
  cliente_id text not null references public.clientes(id) on delete cascade,
  etapa text not null check (etapa in ('d0','d3','d10')),
  vencimento date not null,
  enviado_em timestamptz not null default now(),
  conta_pix text,
  valor integer not null default 0
);
create index if not exists cobrancas_cliente_idx on public.cobrancas(cliente_id, vencimento);
alter table public.clientes add column if not exists conta_pix text;
alter table public.clientes add column if not exists nao_cobrar boolean not null default false;
do $$
declare t text;
begin
  foreach t in array array['contas_pix','cobrancas'] loop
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
