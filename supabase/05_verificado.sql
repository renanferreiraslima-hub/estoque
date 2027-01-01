-- Selo de conta verificada: data em que a conta do cliente foi conferida (nulo = ainda precisa de revisão)
alter table public.clientes add column if not exists verificado_em timestamptz;
