alter table public.sacola_orders add column if not exists push_sent_at timestamptz;
create table if not exists public.push_subs (endpoint text primary key, user_id uuid not null default auth.uid(), created_at timestamptz not null default now());
alter table public.push_subs enable row level security;
drop policy if exists "dono do aviso" on public.push_subs;
create policy "dono do aviso" on public.push_subs for all to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());
create table if not exists public.push_config (id integer primary key, public_key text not null, private_jwk jsonb not null);
alter table public.push_config enable row level security;
revoke all on table public.push_config from anon, authenticated;
drop function if exists public.sacola_create_order(text, text, text);
create or replace function public.sacola_create_order(p_store text, p_items text, p_address text, p_estimate integer default 0) returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_addr uuid;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.'; end if;
  if coalesce(length(trim(p_store)), 0) not between 2 and 120 or coalesce(length(trim(p_items)), 0) not between 2 and 2000 then raise exception 'Diga onde e o que comprar.'; end if;
  if p_estimate is null or p_estimate < 0 or p_estimate > 50000 then raise exception 'As compras podem ser de ate R$ 500.'; end if;
  if coalesce((select length(regexp_replace(phone, '[^0-9]', '', 'g')) from profiles where id = auth.uid()), 0) < 10 then raise exception 'Coloque seu celular com DDD na aba Perfil.'; end if;
  select id into v_addr from addresses where user_id = auth.uid() order by created_at desc limit 1;
  insert into sacola_orders(customer_id, status, store_name, items, address_text, delivery_address_id, service_fee_cents, estimated_products_cents)
  values (auth.uid(), 'open', trim(p_store), trim(p_items), trim(p_address), v_addr, 1500, p_estimate) returning id into v_id;
  return v_id;
end $$;
create or replace function public.sacola_accept_order(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_phone text; v_pix text; v_limit integer;
begin
  if not exists (select 1 from providers where id = auth.uid() and status = 'approved') then raise exception 'Seu cadastro ainda nao foi aprovado.'; end if;
  select full_name, phone into v_name, v_phone from profiles where id = auth.uid();
  if coalesce(length(regexp_replace(v_phone, '[^0-9]', '', 'g')), 0) < 10 then raise exception 'Coloque seu celular com DDD na aba Perfil.'; end if;
  select caution_limit_cents into v_limit from provider_enrollments where provider_id = auth.uid() and app = 'sacola';
  if coalesce((select estimated_products_cents from sacola_orders where id = p_id), 0) > coalesce(v_limit, 0) then raise exception 'Essas compras passam do seu limite.'; end if;
  select pix_key into v_pix from provider_private where provider_id = auth.uid();
  update sacola_orders o set provider_id = auth.uid(), status = 'accepted', accepted_at = now(), provider_name = v_name, provider_phone = v_phone, provider_pix = v_pix, customer_name = c.full_name, customer_phone = c.phone
    from profiles c where o.id = p_id and o.status = 'open' and o.customer_id <> auth.uid() and c.id = o.customer_id;
  if not found then raise exception 'Esse pedido nao esta mais disponivel.'; end if;
end $$;
revoke all on function public.sacola_create_order(text, text, text, integer), public.sacola_accept_order(uuid) from public, anon;
grant execute on function public.sacola_create_order(text, text, text, integer), public.sacola_accept_order(uuid) to authenticated;
