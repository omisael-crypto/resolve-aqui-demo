alter table public.sacola_orders add column if not exists provider_pix text, add column if not exists commission_paid_at timestamptz;
alter table public.provider_private add column if not exists pix_key text;
alter table public.app_settings add column if not exists pix_key text, add column if not exists pix_name text, add column if not exists pix_city text;
drop policy if exists "criar pedido" on public.sacola_orders;
drop policy if exists "cliente edita rascunho" on public.sacola_orders;
create or replace function public.sacola_set_pix(p_key text) returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from providers where id = auth.uid()) then raise exception 'So sacoleiro cadastra chave Pix.'; end if;
  if coalesce(length(trim(p_key)), 0) not between 5 and 77 then raise exception 'Chave Pix invalida.'; end if;
  update provider_private set pix_key = trim(p_key) where provider_id = auth.uid();
  if not found then insert into provider_private(provider_id, pix_key) values (auth.uid(), trim(p_key)); end if;
  update sacola_orders set provider_pix = trim(p_key) where provider_id = auth.uid() and status in ('accepted','completed');
end $$;
create or replace function public.sacola_accept_order(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
declare v_name text; v_phone text; v_pix text;
begin
  if not exists (select 1 from providers where id = auth.uid() and status = 'approved') then raise exception 'Seu cadastro ainda nao foi aprovado.'; end if;
  select full_name, phone into v_name, v_phone from profiles where id = auth.uid();
  if coalesce(length(regexp_replace(v_phone, '[^0-9]', '', 'g')), 0) < 10 then raise exception 'Coloque seu celular com DDD na aba Perfil.'; end if;
  select pix_key into v_pix from provider_private where provider_id = auth.uid();
  update sacola_orders o set provider_id = auth.uid(), status = 'accepted', accepted_at = now(), provider_name = v_name, provider_phone = v_phone, provider_pix = v_pix, customer_name = c.full_name, customer_phone = c.phone
    from profiles c where o.id = p_id and o.status = 'open' and o.customer_id <> auth.uid() and c.id = o.customer_id;
  if not found then raise exception 'Esse pedido nao esta mais disponivel.'; end if;
end $$;
drop function if exists public.sacola_finish_order(uuid);
create or replace function public.sacola_finish_order(p_id uuid, p_products_cents integer default 0) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_products_cents is null or p_products_cents < 0 or p_products_cents > 500000 then raise exception 'Valor das compras invalido.'; end if;
  update sacola_orders set status = 'completed', delivered_at = now(), completed_at = now(), final_products_cents = p_products_cents
    where id = p_id and provider_id = auth.uid() and status = 'accepted';
  if not found then raise exception 'Pedido nao encontrado.'; end if;
end $$;
create or replace function public.sacola_release_order(p_id uuid) returns void language plpgsql security definer set search_path = public as $$
begin
  update sacola_orders set status = 'open', provider_id = null, accepted_at = null, provider_name = null, provider_phone = null, provider_pix = null, customer_name = null, customer_phone = null
    where id = p_id and provider_id = auth.uid() and status = 'accepted';
  if not found then raise exception 'Pedido nao encontrado.'; end if;
end $$;
create or replace function public.sacola_commissions() returns table(provider_id uuid, name text, cents bigint) language sql security definer set search_path = public as $$
  select o.provider_id, p.full_name, sum(o.commission_cents)::bigint from sacola_orders o join profiles p on p.id = o.provider_id
   where is_admin() and o.status = 'completed' and o.commission_paid_at is null and o.commission_cents > 0 group by o.provider_id, p.full_name
$$;
create or replace function public.sacola_commission_paid(p_provider uuid, p_cents bigint) returns void language plpgsql security definer set search_path = public as $$
declare v bigint;
begin
  if not is_admin() then raise exception 'So o administrador.'; end if;
  select coalesce(sum(commission_cents), 0) into v from sacola_orders where provider_id = p_provider and status = 'completed' and commission_paid_at is null;
  if v <> p_cents then raise exception 'O valor mudou. Abra de novo.'; end if;
  update sacola_orders set commission_paid_at = now() where provider_id = p_provider and status = 'completed' and commission_paid_at is null;
end $$;
revoke all on function public.sacola_set_pix(text), public.sacola_accept_order(uuid), public.sacola_finish_order(uuid, integer), public.sacola_release_order(uuid), public.sacola_cancel_order(uuid), public.sacola_create_order(text, text, text), public.sacola_commissions(), public.sacola_commission_paid(uuid, bigint) from public, anon;
grant execute on function public.sacola_set_pix(text), public.sacola_accept_order(uuid), public.sacola_finish_order(uuid, integer), public.sacola_release_order(uuid), public.sacola_cancel_order(uuid), public.sacola_create_order(text, text, text), public.sacola_commissions(), public.sacola_commission_paid(uuid, bigint) to authenticated;
