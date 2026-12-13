-- Estoque da Valéria — schema do banco (Supabase / Postgres)
-- Valores em centavos (inteiro). Ids em texto, gerados pelo app.

create table if not exists public.produtos (
  id text primary key,
  nome text not null,
  preco integer not null default 0,
  categoria text not null default 'Outros',
  estoque integer,
  codigo text not null default '',
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table if not exists public.clientes (
  id text primary key,
  nome text not null,
  telefone text not null default '',
  dia_vencimento integer check (dia_vencimento between 1 and 31),
  email text not null default '',
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now()
);

create table if not exists public.vendas (
  id text primary key,
  data timestamptz not null default now(),
  itens jsonb not null default '[]',
  subtotal integer not null default 0,
  desconto integer not null default 0,
  taxa integer not null default 0,
  total integer not null default 0,
  pagamentos jsonb not null default '[]',
  cliente_id text references public.clientes(id) on delete set null,
  cancelada boolean not null default false,
  vendedor uuid default auth.uid(),
  atualizado_em timestamptz not null default now()
);

create table if not exists public.fiado_lancamentos (
  id text primary key,
  cliente_id text not null references public.clientes(id) on delete restrict,
  tipo text not null check (tipo in ('venda','pagamento')),
  valor integer not null check (valor > 0),
  data timestamptz not null default now(),
  forma text not null default '',
  venda_id text references public.vendas(id) on delete cascade,
  parcelas jsonb,
  criado_por uuid default auth.uid(),
  atualizado_em timestamptz not null default now()
);

create index if not exists fiado_cliente_idx on public.fiado_lancamentos(cliente_id);
create index if not exists vendas_data_idx on public.vendas(data);

-- Segurança: só usuários logados (a equipe) leem e gravam.
do $$
declare t text;
begin
  foreach t in array array['produtos','clientes','vendas','fiado_lancamentos'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('drop policy if exists equipe_tudo on public.%I', t);
    execute format('create policy equipe_tudo on public.%I for all to authenticated using (true) with check (true)', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('revoke all on public.%I from anon', t);
  end loop;
end $$;

-- Tempo real: os outros celulares recebem as mudanças na hora.
do $$
declare t text;
begin
  foreach t in array array['produtos','clientes','vendas','fiado_lancamentos'] loop
    begin
      execute format('alter publication supabase_realtime add table public.%I', t);
    exception when duplicate_object then null;
    end;
  end loop;
end $$;

-- Fila de impressão: os celulares mandam, o celular fixo da loja imprime.
create table if not exists public.impressoes (
  id text primary key,
  tipo text not null default 'cupom',
  titulo text not null default '',
  formato text not null default 'escpos' check (formato in ('escpos','tspl')),
  dados text not null,
  status text not null default 'pendente' check (status in ('pendente','impresso')),
  criado_em timestamptz not null default now(),
  impresso_em timestamptz,
  criado_por uuid default auth.uid()
);
create index if not exists impressoes_status_idx on public.impressoes(status, criado_em);
alter table public.impressoes enable row level security;
drop policy if exists equipe_tudo on public.impressoes;
create policy equipe_tudo on public.impressoes for all to authenticated using (true) with check (true);
grant select, insert, update, delete on public.impressoes to authenticated;
revoke all on public.impressoes from anon;
do $$ begin
  alter publication supabase_realtime add table public.impressoes;
exception when duplicate_object then null; end $$;

-- Observação nos lançamentos do fiado (ex.: saldo trazido do sistema antigo)
alter table public.fiado_lancamentos add column if not exists obs text not null default '';

-- Condição de pagamento do cliente: todo dia X ou Xº dia útil
alter table public.clientes add column if not exists vencimento_tipo text not null default 'dia' check (vencimento_tipo in ('dia','util'));

-- ===== Cobranças (03_cobrancas.sql) =====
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

-- ===== Rotina do dia (04_rotina.sql) =====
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
