-- Este arquivo e a primeira versao. Depois dele rodar pix.sql e avisos.sql (nessa ordem).
-- Sacola SP: pedidos. Adapta a tabela sacola_orders que ja existia no banco (nao apaga nada).
alter table public.sacola_orders
  add column if not exists items text,
  add column if not exists address_text text,
  add column if not exists customer_name text,
  add column if not exists customer_phone text,
  add column if not exists provider_name text,
  add column if not exists provider_phone text;

create or replace function public.sacola_create_order(p_store text, p_items text, p_address text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_addr uuid;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.'; end if;
  if coalesce(length(trim(p_store)), 0) not between 2 and 120 or coalesce(length(trim(p_items)), 0) not between 2 and 2000 then
    raise exception 'Diga onde e o que comprar.';
  end if;
  if coalesce((select length(regexp_replace(phone, '[^0-9]', '', 'g')) from profiles where id = auth.uid()), 0) < 10 then
    raise exception 'Coloque seu celular com DDD na aba Perfil.';
  end if;
  select id into v_addr from addresses where user_id = auth.uid() order by created_at desc limit 1;
  insert into sacola_orders(customer_id, status, store_name, items, address_text, delivery_address_id, service_fee_cents)
  values (auth.uid(), 'open', trim(p_store), trim(p_items), trim(p_address), v_addr, 1500)
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.sacola_accept_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_phone text;
begin
  if not exists (select 1 from providers where id = auth.uid() and status = 'approved') then
    raise exception 'Seu cadastro ainda nao foi aprovado.';
  end if;
  select full_name, phone into v_name, v_phone from profiles where id = auth.uid();
  if coalesce(length(regexp_replace(v_phone, '[^0-9]', '', 'g')), 0) < 10 then
    raise exception 'Coloque seu celular com DDD na aba Perfil.';
  end if;
  update sacola_orders o set provider_id = auth.uid(), status = 'accepted', accepted_at = now(),
    provider_name = v_name, provider_phone = v_phone,
    customer_name = c.full_name, customer_phone = c.phone
   from profiles c
   where o.id = p_id and o.status = 'open' and o.customer_id <> auth.uid() and c.id = o.customer_id;
  if not found then raise exception 'Esse pedido nao esta mais disponivel.'; end if;
end $$;

create or replace function public.sacola_finish_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update sacola_orders set status = 'completed', delivered_at = now(), completed_at = now()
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

create or replace function public.sacola_release_order(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  update sacola_orders set status = 'open', provider_id = null, accepted_at = null,
    provider_name = null, provider_phone = null, customer_name = null, customer_phone = null
   where id = p_id and provider_id = auth.uid() and status = 'accepted';
  if not found then raise exception 'Pedido nao encontrado.'; end if;
end $$;
revoke all on function public.sacola_release_order(uuid) from public, anon;
grant execute on function public.sacola_release_order(uuid) to authenticated;
create or replace function public.apply_commission()
returns trigger language plpgsql security definer set search_path = public as $$
declare pct numeric(5,2);
begin
  if new.status = 'completed' and old.status <> 'completed' then
    select commission_pct into pct from app_settings where app = 'sacola';
    if exists (select 1 from provider_enrollments where provider_id = new.provider_id and app = 'sacola' and trial_ends_at > now()) then
      pct := 0;
    end if;
    new.commission_pct := pct;
    new.commission_cents := round(new.service_fee_cents * pct / 100.0);
  end if;
  return new;
end $$;
