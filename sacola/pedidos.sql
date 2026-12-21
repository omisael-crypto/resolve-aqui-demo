-- Sacola SP: pedidos. Rodar UMA vez no Supabase (SQL Editor).
-- Taxa de entrega fixa em R$ 15,00 (1500 centavos). Para mudar, altere v_fee abaixo.

create table if not exists public.sacola_orders (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references auth.users(id) on delete cascade,
  provider_id uuid references auth.users(id),
  store text not null check (char_length(store) between 2 and 120),
  items text not null check (char_length(items) between 2 and 2000),
  address_text text not null,
  fee_cents int not null,
  status text not null default 'open' check (status in ('open','accepted','delivered','cancelled')),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  delivered_at timestamptz
);

alter table public.sacola_orders enable row level security;

-- Cliente ve os proprios pedidos
drop policy if exists "cliente ve seus pedidos" on public.sacola_orders;
create policy "cliente ve seus pedidos" on public.sacola_orders
  for select using (customer_id = auth.uid());

-- Sacoleiro aprovado ve pedidos abertos e os que ele aceitou
drop policy if exists "sacoleiro ve abertos e seus" on public.sacola_orders;
create policy "sacoleiro ve abertos e seus" on public.sacola_orders
  for select using (
    exists (select 1 from public.providers p where p.id = auth.uid() and p.status = 'approved')
    and (status = 'open' or provider_id = auth.uid())
  );

-- Sem insert/update direto: tudo passa pelas funcoes abaixo.

create or replace function public.sacola_create_order(p_store text, p_items text, p_address text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_fee int := 1500; v_id uuid;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.'; end if;
  insert into sacola_orders(customer_id, store, items, address_text, fee_cents)
  values (auth.uid(), trim(p_store), trim(p_items), trim(p_address), v_fee)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.sacola_accept_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from providers where id = auth.uid() and status = 'approved') then
    raise exception 'Seu cadastro ainda nao foi aprovado.';
  end if;
  update sacola_orders set provider_id = auth.uid(), status = 'accepted', accepted_at = now()
   where id = p_id and status = 'open' and customer_id <> auth.uid();
  if not found then raise exception 'Esse pedido nao esta mais disponivel.'; end if;
end $$;

create or replace function public.sacola_finish_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update sacola_orders set status = 'delivered', delivered_at = now()
   where id = p_id and provider_id = auth.uid() and status = 'accepted';
  if not found then raise exception 'Pedido nao encontrado.'; end if;
end $$;

create or replace function public.sacola_cancel_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update sacola_orders set status = 'cancelled'
   where id = p_id and customer_id = auth.uid() and status = 'open';
  if not found then raise exception 'So da para cancelar pedido ainda aberto.'; end if;
end $$;

revoke all on function public.sacola_create_order(text,text,text), public.sacola_accept_order(uuid),
  public.sacola_finish_order(uuid), public.sacola_cancel_order(uuid) from public, anon;
grant execute on function public.sacola_create_order(text,text,text), public.sacola_accept_order(uuid),
  public.sacola_finish_order(uuid), public.sacola_cancel_order(uuid) to authenticated;
