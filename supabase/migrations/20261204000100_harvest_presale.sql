-- Harvest pre-orders (docs/plans/ernte-vorverkauf.html).
--
-- A farm offers part of a coming harvest before it is picked. Customers order and pay through the normal shop flow
-- (create_order, bank transfer, review_order_payment). What is new:
--   * private.harvest_offers holds the campaign: crop, season, estimate, quota (at most half the estimate), minimum,
--     sale window (ends before delivery starts) and delivery window.
--   * Two different staff accounts, neither of them a member of the farm nor its author, must approve an offer before
--     it is sold (four-eyes). Any edit by the farm sends it back to review and clears both approvals.
--   * A pre-order holds exactly one product; quote/create refuse it outside the sale window.
--   * Every hour private.close_harvest_offers() closes campaigns whose sale window ended and whose orders are all
--     decided: minimum reached -> funded, otherwise failed. Paid orders of a failed campaign are refunded by finance
--     with the existing refund_order; the customers and finance are told.
--   * Money paid for a pre-order stays held: record_farm_payout only pays out the farm's credit minus the held part.
--     Nothing is payable before the campaign is funded, 30 % once it is funded, the rest after finance confirms that
--     every order was delivered (admin_set_harvest_offer_delivered).
--   * Pre-order products cannot be changed through the normal product functions (trigger guard); they are managed
--     only through their offer. Orders of a pre-order ship only after the campaign is funded.
--
-- Nothing here touches existing rows: products get kind = 'shop' by default.

-- ---------------------------------------------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------------------------------------------

alter table public.products add column if not exists kind text not null default 'shop';
alter table public.products drop constraint if exists products_kind_check;
alter table public.products add constraint products_kind_check check (kind in ('shop', 'presale'));
grant select (kind) on public.products to anon, authenticated;

-- The public product list stays the normal shop. Pre-orders are shown through harvest_offers_public() with their
-- campaign data; a client that does not know them (an older app) therefore never shows one as an ordinary product.
drop policy if exists products_select_listed on public.products;
create policy products_select_listed on public.products for select to anon, authenticated
  using (status = 'listed' and kind = 'shop'
         and exists (select 1 from public.farms f where f.farm_id = products.farm_id and f.status = 'listed'));

create table if not exists private.harvest_offers (
  product_id uuid primary key references public.products (id),
  farm_id text not null references public.farms (farm_id),
  crop text not null check (crop in ('olive', 'pistachio', 'almond', 'pomegranate', 'walnut', 'date')),
  season_year integer not null check (season_year between 2024 and 2100),
  estimated_units integer not null check (estimated_units between 2 and 1000000),
  quota_units integer not null check (quota_units >= 1 and quota_units * 2 <= estimated_units),
  min_units integer not null check (min_units >= 1 and min_units <= quota_units),
  sale_from date not null,
  sale_until date not null,
  delivery_from date not null,
  delivery_until date not null,
  evidence_note text not null default '' check (char_length(evidence_note) <= 1000),
  status text not null default 'review' check (status in ('draft', 'review', 'listed', 'funded', 'failed', 'delivered')),
  review_note text not null default '' check (char_length(review_note) <= 500),
  approval_1_by uuid,
  approval_1_at timestamptz,
  approval_2_by uuid,
  approval_2_at timestamptz,
  sold_units integer check (sold_units >= 0),
  closed_at timestamptz,
  created_by uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint harvest_offers_windows check (sale_from <= sale_until and sale_until < delivery_from
                                           and delivery_from <= delivery_until and sale_until - sale_from <= 120
                                           and delivery_until <= sale_from + 550),
  constraint harvest_offers_four_eyes check (approval_2_by is null or (approval_1_by is not null and approval_2_by <> approval_1_by)),
  constraint harvest_offers_listed_approved check (status not in ('listed', 'funded', 'failed', 'delivered') or approval_2_by is not null)
);
create index if not exists harvest_offers_farm_idx on private.harvest_offers (farm_id);
create index if not exists harvest_offers_status_idx on private.harvest_offers (status, sale_until);

alter table private.harvest_offers enable row level security;
revoke all on private.harvest_offers from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------------------
-- Guards
-- ---------------------------------------------------------------------------------------------------------------

/** Transaction-local switch the offer functions set before they write a pre-order product. Clients cannot set it:
    PostgREST only exposes the functions of the public schema. */
create or replace function private.presale_write(p_on boolean)
returns void
language sql
security definer
set search_path = ''
as $$
  select set_config('faseela.presale_write', case when p_on then 'on' else '' end, true);
$$;

/** Pre-order products change only through their offer. Orders may still move their stock (reserve and release). */
create or replace function private.products_presale_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if coalesce(current_setting('faseela.presale_write', true), '') = 'on' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.kind = 'presale' then
      perform private.fail('failed-precondition', 'A harvest pre-order is created through its offer.');
    end if;
    return new;
  end if;
  if new.kind is distinct from old.kind then
    perform private.fail('failed-precondition', 'The kind of a product cannot be changed.');
  end if;
  if old.kind = 'presale'
     and (new.farm_id, new.category, new.name, new.name_en, new.description, new.description_en, new.unit, new.price_minor,
          new.currency, new.status, new.review_note, new.reviewed_by)
         is distinct from
         (old.farm_id, old.category, old.name, old.name_en, old.description, old.description_en, old.unit, old.price_minor,
          old.currency, old.status, old.review_note, old.reviewed_by) then
    perform private.fail('failed-precondition', 'A harvest pre-order is changed through its offer.');
  end if;
  return new;
end;
$$;

drop trigger if exists products_presale_guard on public.products;
create trigger products_presale_guard before insert or update on public.products
  for each row execute function private.products_presale_guard();

/** A pre-order ships only once its campaign is funded: a failed campaign is refunded, never shipped. */
create or replace function private.orders_presale_ship_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.status = 'shipped' and old.status is distinct from 'shipped'
     and exists (select 1 from public.order_items i join private.harvest_offers h on h.product_id = i.product_id
                  where i.order_id = new.id and h.status <> 'funded') then
    perform private.fail('failed-precondition', 'A harvest pre-order ships only after its campaign reached the minimum.');
  end if;
  return new;
end;
$$;

drop trigger if exists orders_presale_ship_guard on public.orders;
create trigger orders_presale_ship_guard before update of status on public.orders
  for each row execute function private.orders_presale_ship_guard();

-- ---------------------------------------------------------------------------------------------------------------
-- Shared building blocks
-- ---------------------------------------------------------------------------------------------------------------

/** A calendar date 'YYYY-MM-DD' from the payload. */
create or replace function private.req_date(p jsonb, p_key text)
returns date
language plpgsql
immutable
set search_path = ''
as $$
declare
  v_text text;
begin
  if jsonb_typeof(p -> p_key) is distinct from 'string' or (p ->> p_key) !~ '^\d{4}-\d{2}-\d{2}$' then
    perform private.fail('invalid-argument', format('Field %s must be a date (YYYY-MM-DD).', p_key));
  end if;
  v_text := p ->> p_key;
  begin
    return v_text::date;
  exception when others then
    perform private.fail('invalid-argument', format('Field %s must be a date (YYYY-MM-DD).', p_key));
  end;
  return null;
end;
$$;

/** Today as a calendar date in UTC: sale windows are whole days in UTC. */
create or replace function private.utc_today()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'UTC')::date;
$$;

/** Share of a funded campaign that is paid out before delivery, in percent. */
create or replace function private.presale_advance_pct()
returns integer
language sql
immutable
set search_path = ''
as $$
  select 30;
$$;

/** Net credit (items minus fee) of the confirmed orders of one pre-order. Refunded orders are not counted. */
create or replace function private.presale_net_minor(p_product_id uuid)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(o.items_minor - o.fee_minor), 0)::bigint
    from public.orders o
   where o.status in ('paid', 'shipped', 'delivered')
     and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = p_product_id);
$$;

/** Units of the confirmed orders of one pre-order. */
create or replace function private.presale_sold_units(p_product_id uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(i.quantity), 0)::integer
    from public.order_items i join public.orders o on o.id = i.order_id
   where i.product_id = p_product_id and o.status in ('paid', 'shipped', 'delivered');
$$;

/** Part of a pre-order's credit that may not be paid out yet. */
create or replace function private.presale_held_minor(p_status text, p_net bigint)
returns bigint
language sql
immutable
set search_path = ''
as $$
  select case p_status
           when 'delivered' then 0
           when 'funded' then p_net - (p_net * private.presale_advance_pct() / 100)
           else p_net
         end::bigint;
$$;

/** Credit of a farm in one currency that is still held for pre-orders. */
create or replace function private.farm_presale_held(p_farm text, p_currency text)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(sum(private.presale_held_minor(h.status, private.presale_net_minor(h.product_id))), 0)::bigint
    from private.harvest_offers h join public.products pr on pr.id = h.product_id
   where h.farm_id = p_farm and pr.currency = p_currency;
$$;

create or replace function private.harvest_offer_json(h private.harvest_offers, pr public.products)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('productId', pr.id, 'farmId', h.farm_id, 'crop', h.crop, 'seasonYear', h.season_year,
    'category', pr.category, 'name', pr.name, 'nameEn', pr.name_en, 'description', pr.description,
    'descriptionEn', pr.description_en, 'unit', pr.unit, 'priceMinor', pr.price_minor, 'currency', pr.currency,
    'quotaUnits', h.quota_units, 'minUnits', h.min_units, 'reservedUnits', greatest(h.quota_units - pr.stock_units, 0),
    'soldUnits', private.presale_sold_units(pr.id),
    'saleFrom', to_char(h.sale_from, 'YYYY-MM-DD'), 'saleUntil', to_char(h.sale_until, 'YYYY-MM-DD'),
    'deliveryFrom', to_char(h.delivery_from, 'YYYY-MM-DD'), 'deliveryUntil', to_char(h.delivery_until, 'YYYY-MM-DD'),
    'status', h.status);
$$;

create or replace function private.notify_farm_members(p_farm text, p_template text, p_params jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member record;
begin
  for v_member in select user_id from public.farm_members where farm_id = p_farm and revoked_at is null loop
    perform private.notify_user(v_member.user_id, p_template, p_params);
  end loop;
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Redefined shop functions
-- ---------------------------------------------------------------------------------------------------------------

/** As in 20261119000100_marketplace_core.sql, plus: a pre-order holds exactly one product and is only open while
    its offer is listed and today (UTC) lies in its sale window. */
create or replace function private.order_quote(p jsonb, p_lock boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_items jsonb := p -> 'items';
  v_dest text := upper(btrim(coalesce(private.opt_text(p, 'destCountry', 2), '')));
  v_item jsonb;
  v_id uuid;
  v_qty integer;
  v_ids uuid[] := '{}';
  v_wanted jsonb := '{}'::jsonb;
  v_prod record;
  v_found integer := 0;
  v_farm text;
  v_origin text;
  v_currency text;
  v_lines jsonb := '[]'::jsonb;
  v_items_minor bigint := 0;
  v_rate public.shipping_rates;
  v_bps integer := private.platform_fee_bps();
  v_fee bigint;
  v_presale boolean := false;
  v_offer private.harvest_offers;
begin
  if not private.shop_open() then
    perform private.fail('shop-closed', 'The farm shop does not take orders yet.');
  end if;
  if jsonb_typeof(v_items) is distinct from 'array' or jsonb_array_length(v_items) not between 1 and 20 then
    perform private.fail('invalid-argument', 'An order needs between 1 and 20 different products.');
  end if;
  if v_dest !~ '^[A-Z]{2}$' then
    perform private.fail('invalid-argument', 'A destination country is required.');
  end if;

  for v_item in select value from jsonb_array_elements(v_items) loop
    if jsonb_typeof(v_item) <> 'object' then
      perform private.fail('invalid-argument', 'Field items is invalid.');
    end if;
    v_id := private.req_uuid(v_item, 'productId');
    v_qty := private.opt_int(v_item, 'quantity', 1, 50);
    if v_qty is null then
      perform private.fail('invalid-argument', 'Field quantity is required.');
    end if;
    if v_id = any (v_ids) then
      perform private.fail('invalid-argument', 'A product may appear only once in an order.');
    end if;
    v_ids := v_ids || v_id;
    v_wanted := v_wanted || jsonb_build_object(v_id::text, v_qty);
  end loop;

  if p_lock then
    perform 1 from public.products where id = any (v_ids) order by id for update;
  end if;

  for v_prod in
    select pr.id, pr.farm_id, pr.name, pr.unit, pr.price_minor, pr.currency, pr.stock_units, pr.status, pr.kind,
           f.status as farm_status, f.country_code
      from public.products pr join public.farms f on f.farm_id = pr.farm_id
     where pr.id = any (v_ids)
     order by pr.id
  loop
    v_found := v_found + 1;
    v_qty := (v_wanted ->> v_prod.id::text)::integer;
    if v_prod.status <> 'listed' or v_prod.farm_status <> 'listed' then
      perform private.fail('product-unavailable', 'A product in this order is no longer offered.');
    end if;
    if v_prod.kind = 'presale' then
      v_presale := true;
      select * into v_offer from private.harvest_offers where product_id = v_prod.id;
      if not found or v_offer.status <> 'listed'
         or private.utc_today() not between v_offer.sale_from and v_offer.sale_until then
        perform private.fail('presale-closed', 'This harvest pre-order is not open for orders.');
      end if;
    end if;
    if v_farm is null then
      v_farm := v_prod.farm_id;
      v_origin := v_prod.country_code;
      v_currency := v_prod.currency;
    elsif v_prod.farm_id <> v_farm or v_prod.currency <> v_currency then
      perform private.fail('mixed-farms', 'One order can only hold products of a single farm.');
    end if;
    if v_prod.stock_units < v_qty then
      perform private.fail('out-of-stock', format('Only %s units of "%s" are left.', v_prod.stock_units, v_prod.name));
    end if;
    v_items_minor := v_items_minor + v_prod.price_minor * v_qty;
    v_lines := v_lines || jsonb_build_object('productId', v_prod.id, 'name', v_prod.name, 'unit', v_prod.unit,
      'unitPriceMinor', v_prod.price_minor, 'quantity', v_qty, 'lineMinor', v_prod.price_minor * v_qty);
  end loop;
  if v_found <> coalesce(array_length(v_ids, 1), 0) then
    perform private.fail('product-unavailable', 'A product in this order is no longer offered.');
  end if;
  -- One campaign per order: refunds of a failed campaign and the held credit then follow whole orders.
  if v_presale and array_length(v_ids, 1) <> 1 then
    perform private.fail('presale-single', 'A harvest pre-order is ordered on its own, without other products.');
  end if;

  select * into v_rate from public.shipping_rates
   where origin_country = v_origin and dest_country = v_dest and active and currency = v_currency;
  if not found then
    perform private.fail('no-shipping-rate', 'This farm does not ship to the chosen country yet.');
  end if;

  -- The fee is part of the listed price: nothing is added for the customer, the farm receives items minus fee.
  v_fee := round(v_items_minor * v_bps / 10000.0)::bigint;
  return jsonb_build_object('farmId', v_farm, 'originCountry', v_origin, 'destCountry', v_dest, 'currency', v_currency,
    'lines', v_lines, 'itemsMinor', v_items_minor, 'shippingMinor', v_rate.amount_minor, 'feeBps', v_bps,
    'feeMinor', v_fee, 'farmNetMinor', v_items_minor - v_fee, 'totalMinor', v_items_minor + v_rate.amount_minor,
    'presale', v_presale);
end;
$$;

/** As in 20261119000100_marketplace_core.sql, plus: the stock of a pre-order is its quota and stays as it is. */
create or replace function private.farmer_set_product_stock(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  p jsonb := coalesce(payload, '{}'::jsonb);
  v_product_id uuid := private.req_uuid(p, 'productId');
  v_stock integer := private.opt_int(p, 'stockUnits', 0, 1000000);
  v_unlist boolean := coalesce(p -> 'unlist' = 'true'::jsonb, false);
  v_row public.products;
begin
  select * into v_row from public.products where id = v_product_id for update;
  if not found or not (private.is_farm_member(v_row.farm_id) or private.has_any_role('{}'::text[])) then
    perform private.fail('not-found', 'Product was not found.');
  end if;
  if v_row.kind = 'presale' then
    perform private.fail('failed-precondition', 'A harvest pre-order is changed through its offer.');
  end if;
  if v_stock is null and not v_unlist then
    perform private.fail('invalid-argument', 'Field stockUnits is required.');
  end if;
  update public.products
     set stock_units = coalesce(v_stock, stock_units),
         status = case when v_unlist and status = 'listed' then 'unlisted' else status end,
         updated_at = now()
   where id = v_product_id
  returning * into v_row;
  perform private.audit(v_uid, 'product.stock_set', 'products/' || v_row.id, jsonb_build_object(
    'stockUnits', v_row.stock_units, 'status', v_row.status));
  return jsonb_build_object('productId', v_row.id, 'stockUnits', v_row.stock_units, 'status', v_row.status);
end;
$$;

/** As in 20261119000100_marketplace_core.sql, plus: the credit still held for pre-orders is not paid out. */
create or replace function private.record_farm_payout(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_role(array['finance_admin']);
  p jsonb := coalesce(payload, '{}'::jsonb);
  v_farm text := private.req_id(p, 'farmId', '^[A-Za-z0-9_-]{1,80}$');
  v_amount bigint := private.opt_int(p, 'amountMinor', 1, 100000000000);
  v_currency text := private.req_id(p, 'currency', '^[A-Z]{3}$');
  v_ref text := btrim(coalesce(private.opt_text(p, 'reference', 80), ''));
  v_note text := btrim(coalesce(private.opt_text(p, 'note', 300), ''));
  v_balance bigint;
  v_held bigint;
  v_member record;
begin
  if v_amount is null or char_length(v_ref) < 3 then
    perform private.fail('invalid-argument', 'A payout needs an amount and the bank reference of the transfer.');
  end if;
  if not exists (select 1 from public.farms where farm_id = v_farm) then
    perform private.fail('not-found', 'Farm was not found.');
  end if;
  -- A farm member must not book a payout to the own farm.
  if private.is_farm_member(v_farm) then
    perform private.fail('permission-denied', 'A payout to your own farm must be booked by another account.');
  end if;
  perform pg_advisory_xact_lock(hashtextextended('faseela:farm-ledger:' || v_farm, 0));
  if exists (select 1 from private.farm_ledger where farm_id = v_farm and ref = v_ref) then
    perform private.fail('already-exists', 'A booking with this bank reference already exists for this farm.');
  end if;
  select coalesce(sum(amount_minor), 0) into v_balance from private.farm_ledger where farm_id = v_farm and currency = v_currency;
  v_held := private.farm_presale_held(v_farm, v_currency);
  if v_amount > v_balance - v_held then
    perform private.fail('failed-precondition', 'The payout is larger than the farm''s credit that may be paid out in this currency.');
  end if;
  insert into private.farm_ledger (farm_id, kind, amount_minor, currency, note, ref, created_by)
  values (v_farm, 'payout', -v_amount, v_currency, v_note, v_ref, v_uid);
  for v_member in select user_id from public.farm_members where farm_id = v_farm and revoked_at is null loop
    perform private.notify_user(v_member.user_id, 'farm_payout', jsonb_build_object('amountMinor', v_amount, 'currency', v_currency, 'reference', v_ref));
  end loop;
  perform private.audit(v_uid, 'farm.payout_recorded', 'farms/' || v_farm, jsonb_build_object(
    'amountMinor', v_amount, 'currency', v_currency, 'reference', v_ref, 'heldMinor', v_held));
  return jsonb_build_object('farmId', v_farm, 'amountMinor', v_amount, 'currency', v_currency,
    'balanceMinor', v_balance - v_amount, 'heldMinor', v_held);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Farm
-- ---------------------------------------------------------------------------------------------------------------

/** Creates or edits a harvest offer and its product. Only members of the farm; editing is possible while the offer
    is a draft or in review, and always sends it back to review with both approvals cleared. */
create or replace function private.farmer_upsert_harvest_offer(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
  p jsonb := coalesce(payload, '{}'::jsonb);
  v_farm text := private.req_id(p, 'farmId', '^[A-Za-z0-9_-]{1,80}$');
  v_crop text := private.req_id(p, 'crop', '^(olive|pistachio|almond|pomegranate|walnut|date)$');
  v_category text := private.req_id(p, 'category', '^(oil|olives|dates|nuts|fruit|preserves|other)$');
  v_name text := btrim(coalesce(private.opt_text(p, 'name', 120), ''));
  v_name_en text := btrim(coalesce(private.opt_text(p, 'nameEn', 120), ''));
  v_desc text := btrim(coalesce(private.opt_text(p, 'description', 1000), ''));
  v_desc_en text := btrim(coalesce(private.opt_text(p, 'descriptionEn', 1000), ''));
  v_unit text := btrim(coalesce(private.opt_text(p, 'unit', 40), ''));
  v_price bigint := private.opt_int(p, 'priceMinor', 1, 100000000);
  v_currency text := private.req_id(p, 'currency', '^[A-Z]{3}$');
  v_season integer := private.opt_int(p, 'seasonYear', 2024, 2100);
  v_estimated integer := private.opt_int(p, 'estimatedUnits', 2, 1000000);
  v_quota integer := private.opt_int(p, 'quotaUnits', 1, 1000000);
  v_min integer := private.opt_int(p, 'minUnits', 1, 1000000);
  v_sale_from date := private.req_date(p, 'saleFrom');
  v_sale_until date := private.req_date(p, 'saleUntil');
  v_delivery_from date := private.req_date(p, 'deliveryFrom');
  v_delivery_until date := private.req_date(p, 'deliveryUntil');
  v_evidence text := btrim(coalesce(private.opt_text(p, 'evidenceNote', 1000), ''));
  v_product_id uuid;
  v_offer private.harvest_offers;
  v_row public.products;
begin
  -- Staff do not write offers for a farm: they are the ones who approve them.
  if not private.is_farm_member(v_farm) then
    perform private.fail('permission-denied', 'This operation is not permitted for this account.');
  end if;
  if not exists (select 1 from public.farms where farm_id = v_farm) then
    perform private.fail('not-found', 'Farm was not found.');
  end if;
  if char_length(v_name) < 2 or char_length(v_unit) < 1 or v_price is null then
    perform private.fail('invalid-argument', 'An offer needs a name, a unit and a price.');
  end if;
  if not exists (select 1 from public.currencies where code = v_currency) then
    perform private.fail('invalid-argument', 'This currency is not supported.');
  end if;
  if v_season is null or v_estimated is null or v_quota is null or v_min is null then
    perform private.fail('invalid-argument', 'An offer needs the season, the estimated harvest, the quota and the minimum.');
  end if;
  if v_quota * 2 > v_estimated then
    perform private.fail('invalid-argument', 'At most half of the estimated harvest may be offered in advance.');
  end if;
  if v_min > v_quota then
    perform private.fail('invalid-argument', 'The minimum cannot be larger than the quota.');
  end if;
  if not (v_sale_from <= v_sale_until and v_sale_until < v_delivery_from and v_delivery_from <= v_delivery_until) then
    perform private.fail('invalid-argument', 'The sale window must end before the delivery window starts.');
  end if;
  if v_sale_until - v_sale_from > 120 or v_delivery_until > v_sale_from + 550 then
    perform private.fail('invalid-argument', 'The sale window may last at most 120 days and delivery must end within 18 months.');
  end if;
  if v_sale_until < private.utc_today() then
    perform private.fail('invalid-argument', 'The sale window must not lie in the past.');
  end if;
  if char_length(v_evidence) < 10 then
    perform private.fail('invalid-argument', 'Describe how the harvest estimate was made (trees, last seasons, photos).');
  end if;

  perform private.presale_write(true);
  if p ? 'productId' and jsonb_typeof(p -> 'productId') <> 'null' then
    v_product_id := private.req_uuid(p, 'productId');
    select * into v_offer from private.harvest_offers where product_id = v_product_id and farm_id = v_farm for update;
    if not found then
      perform private.fail('not-found', 'Offer was not found.');
    end if;
    if v_offer.status not in ('draft', 'review') then
      perform private.fail('failed-precondition', 'An offer can only be changed before it is listed.');
    end if;
    update public.products
       set category = v_category, name = v_name, name_en = v_name_en, description = v_desc, description_en = v_desc_en,
           unit = v_unit, price_minor = v_price, currency = v_currency, stock_units = v_quota,
           status = 'pending_review', review_note = '', reviewed_by = null, reviewed_at = null, updated_at = now()
     where id = v_product_id
    returning * into v_row;
    update private.harvest_offers
       set crop = v_crop, season_year = v_season, estimated_units = v_estimated, quota_units = v_quota,
           min_units = v_min, sale_from = v_sale_from, sale_until = v_sale_until, delivery_from = v_delivery_from,
           delivery_until = v_delivery_until, evidence_note = v_evidence, status = 'review', review_note = '',
           approval_1_by = null, approval_1_at = null, approval_2_by = null, approval_2_at = null, updated_at = now()
     where product_id = v_product_id
    returning * into v_offer;
  else
    if (select count(*) from private.harvest_offers where farm_id = v_farm and status in ('draft', 'review', 'listed')) >= 10 then
      perform private.fail('resource-exhausted', 'This farm already has the maximum number of open harvest offers.');
    end if;
    if (select count(*) from public.products where farm_id = v_farm) >= 200 then
      perform private.fail('resource-exhausted', 'This farm already has the maximum number of products.');
    end if;
    insert into public.products (farm_id, category, name, name_en, description, description_en, unit, price_minor,
                                 currency, stock_units, status, created_by, kind)
    values (v_farm, v_category, v_name, v_name_en, v_desc, v_desc_en, v_unit, v_price, v_currency, v_quota,
            'pending_review', v_uid, 'presale')
    returning * into v_row;
    insert into private.harvest_offers (product_id, farm_id, crop, season_year, estimated_units, quota_units, min_units,
                                        sale_from, sale_until, delivery_from, delivery_until, evidence_note, created_by)
    values (v_row.id, v_farm, v_crop, v_season, v_estimated, v_quota, v_min, v_sale_from, v_sale_until,
            v_delivery_from, v_delivery_until, v_evidence, v_uid)
    returning * into v_offer;
  end if;
  perform private.presale_write(false);

  perform private.audit(v_uid, 'harvest_offer.submitted', 'products/' || v_row.id, jsonb_build_object(
    'farmId', v_farm, 'priceMinor', v_price, 'currency', v_currency, 'quotaUnits', v_quota, 'minUnits', v_min,
    'estimatedUnits', v_estimated));
  perform private.notify_role('admin', 'review_needed', jsonb_build_object('queue', 'harvest_offers'));
  return jsonb_build_object('productId', v_row.id, 'status', v_offer.status);
end;
$$;

/** The offers of the caller's farms, with review notes, approvals and the credit still held. */
create or replace function private.farm_harvest_offers()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_user();
begin
  return coalesce((
    select jsonb_agg(private.harvest_offer_json(h, pr) || jsonb_build_object(
             'estimatedUnits', h.estimated_units, 'evidenceNote', h.evidence_note, 'reviewNote', h.review_note,
             'approvals', (h.approval_1_by is not null)::int + (h.approval_2_by is not null)::int,
             'netMinor', private.presale_net_minor(h.product_id),
             'heldMinor', private.presale_held_minor(h.status, private.presale_net_minor(h.product_id)))
           order by h.created_at desc)
      from private.harvest_offers h
      join public.products pr on pr.id = h.product_id
      join public.farm_members m on m.farm_id = h.farm_id and m.user_id = v_uid and m.revoked_at is null), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Customer (public)
-- ---------------------------------------------------------------------------------------------------------------

/** Open campaigns of listed farms, with how much is already reserved and confirmed. No personal data. */
create or replace function private.harvest_offers_public()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(private.harvest_offer_json(h, pr) || jsonb_build_object(
           'farmName', f.name, 'farmNameEn', f.name_en, 'countryCode', f.country_code)
         order by h.sale_until, h.product_id), '[]'::jsonb)
    from private.harvest_offers h
    join public.products pr on pr.id = h.product_id and pr.status = 'listed'
    join public.farms f on f.farm_id = h.farm_id and f.status = 'listed'
   where h.status = 'listed' and private.utc_today() between h.sale_from and h.sale_until;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Staff
-- ---------------------------------------------------------------------------------------------------------------

/** Four-eyes review. The first approval is recorded, the second (by a different account) lists the offer.
    Neither reviewer may be a member of the farm or the author of the offer. A rejection returns it to the farm. */
create or replace function private.admin_review_harvest_offer(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_role('{}'::text[]);
  p jsonb := coalesce(payload, '{}'::jsonb);
  v_product_id uuid := private.req_uuid(p, 'productId');
  v_decision text := private.req_id(p, 'decision', '^(approve|reject)$');
  v_note text := btrim(coalesce(private.opt_text(p, 'note', 500), ''));
  v_offer private.harvest_offers;
  v_row public.products;
  v_approvals integer;
begin
  select * into v_offer from private.harvest_offers where product_id = v_product_id for update;
  if not found then
    perform private.fail('not-found', 'Offer was not found.');
  end if;
  if private.is_farm_member(v_offer.farm_id) or v_offer.created_by = v_uid then
    perform private.fail('permission-denied', 'An offer of your own farm must be reviewed by other accounts.');
  end if;
  if v_offer.status <> 'review' then
    perform private.fail('failed-precondition', 'This offer is not waiting for review.');
  end if;
  select * into v_row from public.products where id = v_product_id for update;

  perform private.presale_write(true);
  if v_decision = 'reject' then
    if char_length(v_note) < 3 then
      perform private.fail('invalid-argument', 'A rejection needs a reason the farm can act on.');
    end if;
    update private.harvest_offers
       set status = 'draft', review_note = v_note, approval_1_by = null, approval_1_at = null, updated_at = now()
     where product_id = v_product_id returning * into v_offer;
    update public.products
       set status = 'rejected', review_note = v_note, reviewed_by = v_uid, reviewed_at = now(), updated_at = now()
     where id = v_product_id returning * into v_row;
    perform private.notify_farm_members(v_offer.farm_id, 'harvest_offer_rejected', jsonb_build_object(
      'productId', v_product_id, 'name', v_row.name, 'note', v_note));
  elsif v_offer.approval_1_by is null then
    update private.harvest_offers
       set approval_1_by = v_uid, approval_1_at = now(), updated_at = now()
     where product_id = v_product_id returning * into v_offer;
  elsif v_offer.approval_1_by = v_uid then
    perform private.fail('four-eyes', 'A second, different account must approve this offer.');
  else
    if v_offer.sale_until < private.utc_today() then
      perform private.fail('failed-precondition', 'The sale window of this offer has already ended.');
    end if;
    update private.harvest_offers
       set approval_2_by = v_uid, approval_2_at = now(), status = 'listed', review_note = v_note, updated_at = now()
     where product_id = v_product_id returning * into v_offer;
    update public.products
       set status = 'listed', review_note = v_note, reviewed_by = v_uid, reviewed_at = now(), updated_at = now()
     where id = v_product_id returning * into v_row;
    perform private.notify_farm_members(v_offer.farm_id, 'harvest_offer_listed', jsonb_build_object(
      'productId', v_product_id, 'name', v_row.name, 'saleUntil', to_char(v_offer.sale_until, 'YYYY-MM-DD')));
  end if;
  perform private.presale_write(false);

  v_approvals := (v_offer.approval_1_by is not null)::int + (v_offer.approval_2_by is not null)::int;
  perform private.audit(v_uid, 'harvest_offer.' || v_decision, 'products/' || v_product_id, jsonb_build_object(
    'farmId', v_offer.farm_id, 'approvals', v_approvals, 'status', v_offer.status, 'note', v_note));
  return jsonb_build_object('productId', v_product_id, 'status', v_offer.status, 'approvals', v_approvals);
end;
$$;

/** Releases the rest of a funded campaign's credit once every confirmed order of it was delivered. */
create or replace function private.admin_set_harvest_offer_delivered(payload jsonb)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_role(array['finance_admin']);
  p jsonb := coalesce(payload, '{}'::jsonb);
  v_product_id uuid := private.req_uuid(p, 'productId');
  v_offer private.harvest_offers;
begin
  select * into v_offer from private.harvest_offers where product_id = v_product_id for update;
  if not found then
    perform private.fail('not-found', 'Offer was not found.');
  end if;
  if private.is_farm_member(v_offer.farm_id) then
    perform private.fail('permission-denied', 'An offer of your own farm must be settled by another account.');
  end if;
  if v_offer.status <> 'funded' then
    perform private.fail('failed-precondition', 'Only a funded campaign can be marked as delivered.');
  end if;
  if exists (select 1 from public.orders o
              where o.status in ('awaiting_payment', 'under_review', 'paid', 'shipped')
                and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = v_product_id)) then
    perform private.fail('failed-precondition', 'Every order of this campaign must be delivered or refunded first.');
  end if;
  update private.harvest_offers set status = 'delivered', updated_at = now()
   where product_id = v_product_id returning * into v_offer;
  perform private.notify_farm_members(v_offer.farm_id, 'harvest_offer_delivered', jsonb_build_object(
    'productId', v_product_id, 'amountMinor', private.presale_net_minor(v_product_id),
    'currency', (select currency from public.products where id = v_product_id)));
  perform private.audit(v_uid, 'harvest_offer.delivered', 'products/' || v_product_id, jsonb_build_object(
    'farmId', v_offer.farm_id, 'netMinor', private.presale_net_minor(v_product_id)));
  return jsonb_build_object('productId', v_product_id, 'status', v_offer.status);
end;
$$;

/** Every offer for the review desk: evidence, approvals (and whether the caller gave one), progress, held credit. */
create or replace function private.admin_list_harvest_offers()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_role('{}'::text[]);
begin
  return coalesce((
    select jsonb_agg(private.harvest_offer_json(h, pr) || jsonb_build_object(
             'farmName', f.name, 'farmNameEn', f.name_en, 'estimatedUnits', h.estimated_units,
             'evidenceNote', h.evidence_note, 'reviewNote', h.review_note,
             'approvals', (h.approval_1_by is not null)::int + (h.approval_2_by is not null)::int,
             'approvedByMe', coalesce(v_uid in (h.approval_1_by, h.approval_2_by), false),
             'ownFarm', private.is_farm_member(h.farm_id) or h.created_by = v_uid,
             'openOrders', (select count(*) from public.orders o
                             where o.status in ('awaiting_payment', 'under_review')
                               and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = h.product_id)),
             'refundsOpen', case when h.status = 'failed' then (select count(*) from public.orders o
                             where o.status = 'paid'
                               and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = h.product_id)) else 0 end,
             'netMinor', private.presale_net_minor(h.product_id),
             'heldMinor', private.presale_held_minor(h.status, private.presale_net_minor(h.product_id)),
             'createdAt', private.epoch_ms(h.created_at))
           order by case h.status when 'review' then 0 when 'listed' then 1 when 'funded' then 2 when 'failed' then 3 else 4 end,
                    h.created_at desc)
      from private.harvest_offers h
      join public.products pr on pr.id = h.product_id
      join public.farms f on f.farm_id = h.farm_id
     where h.product_id in (select h2.product_id from private.harvest_offers h2 order by h2.created_at desc limit 200)), '[]'::jsonb);
end;
$$;

-- ---------------------------------------------------------------------------------------------------------------
-- Job: close campaigns
-- ---------------------------------------------------------------------------------------------------------------

/** Closes every listed campaign whose sale window ended and whose orders are all decided. Returns how many. */
create or replace function private.close_harvest_offers()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_offer private.harvest_offers;
  v_row public.products;
  v_sold integer;
  v_status text;
  v_buyer record;
  v_params jsonb;
  v_closed integer := 0;
begin
  for v_offer in
    select * from private.harvest_offers h
     where h.status = 'listed' and h.sale_until < private.utc_today()
       and not exists (select 1 from public.orders o
                        where o.status in ('awaiting_payment', 'under_review')
                          and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = h.product_id))
     order by h.product_id
     for update skip locked
  loop
    v_sold := private.presale_sold_units(v_offer.product_id);
    v_status := case when v_sold >= v_offer.min_units then 'funded' else 'failed' end;
    perform private.presale_write(true);
    update private.harvest_offers set status = v_status, sold_units = v_sold, closed_at = now(), updated_at = now()
     where product_id = v_offer.product_id;
    update public.products set status = 'unlisted', updated_at = now()
     where id = v_offer.product_id returning * into v_row;
    perform private.presale_write(false);

    v_params := jsonb_build_object('productId', v_offer.product_id, 'name', v_row.name, 'soldUnits', v_sold,
      'minUnits', v_offer.min_units, 'deliveryFrom', to_char(v_offer.delivery_from, 'YYYY-MM-DD'),
      'deliveryUntil', to_char(v_offer.delivery_until, 'YYYY-MM-DD'));
    perform private.notify_farm_members(v_offer.farm_id, 'harvest_offer_' || v_status, v_params);
    for v_buyer in
      select distinct o.user_id from public.orders o
       where o.status = 'paid'
         and exists (select 1 from public.order_items i where i.order_id = o.id and i.product_id = v_offer.product_id)
    loop
      perform private.notify_user(v_buyer.user_id, 'harvest_offer_' || v_status, v_params);
    end loop;
    if v_status = 'failed' and v_sold > 0 then
      perform private.notify_role('finance_admin', 'review_needed', jsonb_build_object('queue', 'harvest_refunds'));
    end if;
    perform private.audit(null, 'harvest_offer.' || v_status, 'products/' || v_offer.product_id, jsonb_build_object(
      'farmId', v_offer.farm_id, 'soldUnits', v_sold, 'minUnits', v_offer.min_units));
    v_closed := v_closed + 1;
  end loop;
  return v_closed;
end;
$$;

select cron.schedule('faseela-close-harvest-offers', '17 * * * *', $job$select private.close_harvest_offers()$job$);

-- ---------------------------------------------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------------------------------------------

create or replace function public.harvest_offers_public() returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('harvest_offers_read', 120, 60); select private.harvest_offers_public(); $$;
create or replace function public.farmer_upsert_harvest_offer(payload jsonb) returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('product_write', 60, 3600); select private.farmer_upsert_harvest_offer(payload); $$;
create or replace function public.farm_harvest_offers() returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('order_read', 120, 60); select private.farm_harvest_offers(); $$;
create or replace function public.admin_review_harvest_offer(payload jsonb) returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('product_write', 60, 3600); select private.admin_review_harvest_offer(payload); $$;
create or replace function public.admin_set_harvest_offer_delivered(payload jsonb) returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('order_write', 30, 3600); select private.admin_set_harvest_offer_delivered(payload); $$;
create or replace function public.admin_list_harvest_offers() returns jsonb
language sql security invoker set search_path = '' as $$ select private.rate_limit('admin_read', 240, 60); select private.admin_list_harvest_offers(); $$;

revoke all on function
  private.presale_write(boolean), private.products_presale_guard(), private.orders_presale_ship_guard(),
  private.req_date(jsonb, text), private.utc_today(), private.presale_advance_pct(), private.presale_net_minor(uuid),
  private.presale_sold_units(uuid), private.presale_held_minor(text, bigint), private.farm_presale_held(text, text),
  private.harvest_offer_json(private.harvest_offers, public.products), private.notify_farm_members(text, text, jsonb),
  private.close_harvest_offers(),
  private.harvest_offers_public(), private.farmer_upsert_harvest_offer(jsonb), private.farm_harvest_offers(),
  private.admin_review_harvest_offer(jsonb), private.admin_set_harvest_offer_delivered(jsonb),
  private.admin_list_harvest_offers(),
  public.harvest_offers_public(), public.farmer_upsert_harvest_offer(jsonb), public.farm_harvest_offers(),
  public.admin_review_harvest_offer(jsonb), public.admin_set_harvest_offer_delivered(jsonb),
  public.admin_list_harvest_offers()
  from public, anon, authenticated;

grant execute on function private.harvest_offers_public(), public.harvest_offers_public() to anon, authenticated;
grant execute on function
  private.farmer_upsert_harvest_offer(jsonb), private.farm_harvest_offers(), private.admin_review_harvest_offer(jsonb),
  private.admin_set_harvest_offer_delivered(jsonb), private.admin_list_harvest_offers(),
  public.farmer_upsert_harvest_offer(jsonb), public.farm_harvest_offers(), public.admin_review_harvest_offer(jsonb),
  public.admin_set_harvest_offer_delivered(jsonb), public.admin_list_harvest_offers()
  to authenticated;
