-- Faseela harvest pre-order suite (20261204000100_harvest_presale.sql). One transaction, always rolls back via the final RAISE.
do $t$
declare
  c_a constant uuid := '6b000000-0000-4000-8000-0000000000a1'; -- admin (first reviewer)
  c_b constant uuid := '6b000000-0000-4000-8000-0000000000a2'; -- admin (second reviewer)
  c_x constant uuid := '6b000000-0000-4000-8000-0000000000a3'; -- admin who is also a member of farm A
  c_f constant uuid := '6b000000-0000-4000-8000-0000000000f1'; -- finance admin
  c_c constant uuid := '6b000000-0000-4000-8000-0000000000c1'; -- customer
  c_d constant uuid := '6b000000-0000-4000-8000-0000000000d1'; -- another customer
  c_g constant uuid := '6b000000-0000-4000-8000-0000000000e1'; -- farmer, member of farm A
  c_h constant uuid := '6b000000-0000-4000-8000-0000000000e2'; -- farmer, member of farm B
  c_contact constant jsonb := '{"contact":{"name":"Kunde Geheim","phone":"+49 30 000","addressLine1":"Geheimweg 7","postalCode":"10115","city":"Berlin","country":"DE"}}';
  v_today date;
  v_offer jsonb;
  v_j jsonb; v_n integer;
  v_p1 uuid; v_p2 uuid; v_p3 uuid; v_shop uuid;
  v_o1 text; v_o2 text; v_o3 text; v_o4 text;
  v_net bigint; v_adv bigint;
begin
  create temp table t_chk (name text, ok boolean) on commit drop;
  grant insert on t_chk to anon, authenticated;
  create function pg_temp.chk(p_name text, p_cond boolean, p_got text default null) returns void language plpgsql as $f$
  begin insert into t_chk values (p_name || case when coalesce(p_cond,false) then '' else coalesce(' got=' || left(p_got,300), '') end, coalesce(p_cond,false)); end $f$;
  create function pg_temp.as_user(p uuid) returns void language plpgsql as $f$
  begin perform set_config('role','none',true); perform set_config('request.jwt.claims', json_build_object('sub',p,'role','authenticated')::text, true); perform set_config('role','authenticated',true); end $f$;
  create function pg_temp.as_anon() returns void language plpgsql as $f$
  begin perform set_config('role','none',true); perform set_config('request.jwt.claims', json_build_object('role','anon')::text, true); perform set_config('role','anon',true); end $f$;
  create function pg_temp.as_pg() returns void language plpgsql as $f$
  begin perform set_config('role','none',true); perform set_config('request.jwt.claims','',true); end $f$;
  create function pg_temp.try(p_sql text) returns text language plpgsql as $f$
  declare h text; begin begin execute p_sql; return 'OK'; exception when others then get stacked diagnostics h = pg_exception_hint; perform set_config('role','none',true); return coalesce(nullif(h,''),'ERR'); end; end $f$;
  create function pg_temp.call_as(p uuid, p_sql text) returns text language plpgsql as $f$
  begin perform pg_temp.as_user(p); return pg_temp.try(p_sql); end $f$;
  create function pg_temp.anon_try(p_sql text) returns text language plpgsql as $f$
  begin perform pg_temp.as_anon(); return pg_temp.try(p_sql); end $f$;
  create function pg_temp.cnt(p_sql text) returns integer language plpgsql as $f$
  declare n integer; begin execute p_sql into n; return n; end $f$;
  -- Places an order as p_user and takes it through transfer report, screening and finance approval.
  create function pg_temp.paid_order(p_user uuid, p_product uuid, p_qty integer, p_key text, p_contact jsonb, p_fin uuid) returns text language plpgsql as $f$
  declare v_id text;
  begin
    perform pg_temp.as_user(p_user);
    v_id := public.create_order(p_contact || jsonb_build_object('idempotencyKey', p_key,
      'items', jsonb_build_array(jsonb_build_object('productId', p_product, 'quantity', p_qty)))) ->> 'orderId';
    perform public.report_order_payment(jsonb_build_object('orderId', v_id));
    perform pg_temp.as_user(p_fin);
    perform public.record_order_screening(jsonb_build_object('orderId', v_id, 'result', 'clear', 'listsChecked', 'EU, UN'));
    perform public.review_order_payment(jsonb_build_object('orderId', v_id, 'decision', 'approve'));
    return v_id;
  end $f$;

  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at, updated_at)
  select '00000000-0000-0000-0000-000000000000', u.id, 'authenticated', 'authenticated', u.email, '', now(), '{}'::jsonb, jsonb_build_object('display_name', u.n, 'requested_role', 'investor'), now(), now()
  from (values (c_a, 'pa@t.faseela.invalid', 'Presale Admin A'), (c_b, 'pb@t.faseela.invalid', 'Presale Admin B'), (c_x, 'px@t.faseela.invalid', 'Admin Farmer'),
               (c_f, 'pf@t.faseela.invalid', 'Presale Finance'), (c_c, 'pc@t.faseela.invalid', 'Presale Customer'), (c_d, 'pd@t.faseela.invalid', 'Other Customer'),
               (c_g, 'pg@t.faseela.invalid', 'Farmer A'), (c_h, 'ph@t.faseela.invalid', 'Farmer B')) u(id, email, n);
  insert into private.user_roles (user_id, role) values (c_a, 'admin'), (c_b, 'admin'), (c_x, 'admin'),
    (c_f, 'finance_admin'), (c_g, 'farmer'), (c_h, 'farmer');
  delete from private.rate_limits;
  v_today := private.utc_today();

  -- ---------------------------------------------------------------- setup
  perform pg_temp.as_user(c_a);
  perform public.admin_upsert_farm('{"farmId":"farm_ps_a","countryCode":"SY","name":"مزرعة أ","nameEn":"Presale Farm A","region":"إدلب","regionEn":"Idlib","status":"listed"}');
  perform public.admin_upsert_farm('{"farmId":"farm_ps_b","countryCode":"SY","name":"مزرعة ب","nameEn":"Presale Farm B","region":"حلب","regionEn":"Aleppo","status":"listed"}');
  perform public.admin_set_farm_member(jsonb_build_object('farmId', 'farm_ps_a', 'userId', c_g));
  perform public.admin_set_farm_member(jsonb_build_object('farmId', 'farm_ps_b', 'userId', c_h));
  perform public.admin_set_shop_open('{"open":true}');
  perform public.admin_set_shipping_rate('{"originCountry":"SY","destCountry":"DE","amountMinor":900,"currency":"EUR"}');
  -- A staff account that also acts for farm A (one role per account, so the membership is written directly).
  perform pg_temp.as_pg();
  insert into public.farm_members (farm_id, user_id, added_by) values ('farm_ps_a', c_x, c_a);

  v_offer := jsonb_build_object('farmId', 'farm_ps_a', 'crop', 'olive', 'category', 'oil', 'name', 'زيت الموسم القادم',
    'nameEn', 'Next season olive oil', 'description', 'من حصاد الخريف', 'descriptionEn', 'From the autumn harvest',
    'unit', '1 l', 'priceMinor', 1000, 'currency', 'EUR', 'seasonYear', extract(year from v_today)::int,
    'estimatedUnits', 40, 'quotaUnits', 10, 'minUnits', 6,
    'saleFrom', to_char(v_today, 'YYYY-MM-DD'), 'saleUntil', to_char(v_today + 30, 'YYYY-MM-DD'),
    'deliveryFrom', to_char(v_today + 60, 'YYYY-MM-DD'), 'deliveryUntil', to_char(v_today + 120, 'YYYY-MM-DD'),
    'evidenceNote', '120 trees, last two seasons 90 l and 110 l, photos sent by message.');

  -- ---------------------------------------------------------------- creating an offer: who and what
  perform pg_temp.chk('customer cannot create an offer', pg_temp.call_as(c_c, format('select public.farmer_upsert_harvest_offer(%L)', v_offer)) = 'permission-denied');
  perform pg_temp.chk('farmer of another farm cannot create one', pg_temp.call_as(c_h, format('select public.farmer_upsert_harvest_offer(%L)', v_offer)) = 'permission-denied');
  perform pg_temp.chk('staff cannot create one for a farm', pg_temp.call_as(c_a, format('select public.farmer_upsert_harvest_offer(%L)', v_offer)) = 'permission-denied');
  perform pg_temp.chk('anon cannot create one', pg_temp.anon_try(format('select public.farmer_upsert_harvest_offer(%L)', v_offer)) <> 'OK');
  perform pg_temp.chk('quota above half the estimate refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || '{"quotaUnits":21}')) = 'invalid-argument');
  perform pg_temp.chk('minimum above the quota refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || '{"minUnits":11}')) = 'invalid-argument');
  perform pg_temp.chk('sale window into delivery refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || jsonb_build_object('saleUntil', to_char(v_today + 60, 'YYYY-MM-DD')))) = 'invalid-argument');
  perform pg_temp.chk('past sale window refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || jsonb_build_object('saleFrom', to_char(v_today - 20, 'YYYY-MM-DD'), 'saleUntil', to_char(v_today - 1, 'YYYY-MM-DD')))) = 'invalid-argument');
  perform pg_temp.chk('sale window over 120 days refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || jsonb_build_object('saleUntil', to_char(v_today + 121, 'YYYY-MM-DD'), 'deliveryFrom', to_char(v_today + 130, 'YYYY-MM-DD'), 'deliveryUntil', to_char(v_today + 140, 'YYYY-MM-DD')))) = 'invalid-argument');
  perform pg_temp.chk('impossible date refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || '{"deliveryUntil":"2026-02-31"}')) = 'invalid-argument');
  perform pg_temp.chk('missing estimate evidence refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || '{"evidenceNote":"trust me"}')) = 'invalid-argument');
  perform pg_temp.chk('unknown crop refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || '{"crop":"tobacco"}')) = 'invalid-argument');

  perform pg_temp.as_user(c_g);
  v_j := public.farmer_upsert_harvest_offer(v_offer);
  v_p1 := (v_j->>'productId')::uuid;
  perform pg_temp.chk('farmer submits an offer, waits for review', v_j->>'status' = 'review', v_j::text);
  perform pg_temp.as_pg();
  perform pg_temp.chk('its product is a pre-order with the quota as stock', (select kind = 'presale' and stock_units = 10 and status = 'pending_review' from public.products where id = v_p1));
  perform pg_temp.as_anon();
  perform pg_temp.chk('unreviewed offer is not public', jsonb_array_length(public.harvest_offers_public()) = 0
    and pg_temp.cnt(format($q$select count(*) from public.products where id = '%s'$q$, v_p1)) = 0);
  perform pg_temp.chk('anon cannot read the offer table', pg_temp.anon_try('select count(*) from private.harvest_offers') <> 'OK');
  perform pg_temp.chk('farmer cannot read the offer table directly', pg_temp.call_as(c_g, 'select count(*) from private.harvest_offers') <> 'OK');

  -- ---------------------------------------------------------------- the normal product functions cannot touch it
  perform pg_temp.chk('normal product edit refused', pg_temp.call_as(c_g, format('select public.farmer_upsert_product(%L)',
    jsonb_build_object('farmId', 'farm_ps_a', 'productId', v_p1, 'category', 'oil', 'name', 'Changed', 'unit', '1 l', 'priceMinor', 1, 'currency', 'EUR'))) = 'failed-precondition');
  perform pg_temp.chk('stock change refused', pg_temp.call_as(c_g, format($q$select public.farmer_set_product_stock('{"productId":"%s","stockUnits":999}')$q$, v_p1)) = 'failed-precondition');
  perform pg_temp.chk('single-admin product listing refused', pg_temp.call_as(c_a, format($q$select public.admin_review_product('{"productId":"%s","decision":"list"}')$q$, v_p1)) = 'failed-precondition');
  perform pg_temp.as_pg();
  perform pg_temp.chk('direct kind change refused', pg_temp.try(format($q$update public.products set kind = 'shop' where id = '%s'$q$, v_p1)) = 'failed-precondition');
  perform pg_temp.chk('direct pre-order insert refused', pg_temp.try($q$insert into public.products (farm_id, category, name, unit, price_minor, currency, kind) values ('farm_ps_a', 'oil', 'Sneaky', '1 l', 1, 'EUR', 'presale')$q$) = 'failed-precondition');

  -- ---------------------------------------------------------------- four-eyes review
  perform pg_temp.chk('customer cannot review', pg_temp.call_as(c_c, format($q$select public.admin_review_harvest_offer('{"productId":"%s","decision":"approve"}')$q$, v_p1)) = 'permission-denied');
  perform pg_temp.chk('farmer cannot review own offer', pg_temp.call_as(c_g, format($q$select public.admin_review_harvest_offer('{"productId":"%s","decision":"approve"}')$q$, v_p1)) = 'permission-denied');
  perform pg_temp.chk('staff member of the farm cannot review', pg_temp.call_as(c_x, format($q$select public.admin_review_harvest_offer('{"productId":"%s","decision":"approve"}')$q$, v_p1)) = 'permission-denied');
  perform pg_temp.as_user(c_a);
  v_j := public.admin_review_harvest_offer(jsonb_build_object('productId', v_p1, 'decision', 'approve'));
  perform pg_temp.chk('first approval keeps it in review', v_j->>'status' = 'review' and (v_j->>'approvals')::int = 1, v_j::text);
  perform pg_temp.chk('same reviewer cannot approve twice', pg_temp.call_as(c_a, format($q$select public.admin_review_harvest_offer('{"productId":"%s","decision":"approve"}')$q$, v_p1)) = 'four-eyes');
  perform pg_temp.as_anon();
  perform pg_temp.chk('one approval is not enough to sell', jsonb_array_length(public.harvest_offers_public()) = 0);
  perform pg_temp.as_user(c_b);
  v_j := public.admin_review_harvest_offer(jsonb_build_object('productId', v_p1, 'decision', 'approve'));
  perform pg_temp.chk('second reviewer lists it', v_j->>'status' = 'listed' and (v_j->>'approvals')::int = 2, v_j::text);
  perform pg_temp.as_anon();
  v_j := public.harvest_offers_public();
  perform pg_temp.chk('listed offer is public with its progress', jsonb_array_length(v_j) = 1 and v_j#>>'{0,productId}' = v_p1::text
    and (v_j#>>'{0,reservedUnits}')::int = 0 and (v_j#>>'{0,quotaUnits}')::int = 10 and v_j#>>'{0,farmNameEn}' = 'Presale Farm A', v_j::text);
  perform pg_temp.chk('listed pre-order is not in the ordinary product list', pg_temp.cnt(format($q$select count(*) from public.products where id = '%s'$q$, v_p1)) = 0);
  perform pg_temp.chk('public view carries no internal data', v_j::text not like '%evidence%' and v_j::text not like '%approval%'
    and v_j::text not like '%' || c_g::text || '%' and v_j::text not like '%estimated%');
  perform pg_temp.chk('listed offer cannot be edited', pg_temp.call_as(c_g, format('select public.farmer_upsert_harvest_offer(%L)', v_offer || jsonb_build_object('productId', v_p1))) = 'failed-precondition');

  -- rejection path
  perform pg_temp.as_user(c_h);
  v_p3 := (public.farmer_upsert_harvest_offer(v_offer || jsonb_build_object('farmId', 'farm_ps_b', 'crop', 'pistachio', 'category', 'nuts',
    'nameEn', 'Pistachio pre-order', 'unit', '1 kg', 'priceMinor', 500, 'estimatedUnits', 10, 'quotaUnits', 5, 'minUnits', 5))->>'productId')::uuid;
  perform pg_temp.as_user(c_g);
  v_p2 := (public.farmer_upsert_harvest_offer(v_offer || '{"nameEn":"Second offer"}')->>'productId')::uuid;
  perform pg_temp.chk('rejection needs a reason', pg_temp.call_as(c_a, format($q$select public.admin_review_harvest_offer('{"productId":"%s","decision":"reject"}')$q$, v_p2)) = 'invalid-argument');
  perform pg_temp.as_user(c_a);
  perform public.admin_review_harvest_offer(jsonb_build_object('productId', v_p2, 'decision', 'approve'));
  v_j := public.admin_review_harvest_offer(jsonb_build_object('productId', v_p2, 'decision', 'reject', 'note', 'Estimate needs photos'));
  perform pg_temp.chk('rejected offer goes back to the farm as a draft', v_j->>'status' = 'draft' and (v_j->>'approvals')::int = 0, v_j::text);
  perform pg_temp.as_user(c_g);
  v_j := public.farm_harvest_offers();
  perform pg_temp.chk('farm sees its offers with the review note', jsonb_array_length(v_j) = 2
    and exists (select 1 from jsonb_array_elements(v_j) e where e->>'productId' = v_p2::text and e->>'reviewNote' = 'Estimate needs photos'), v_j::text);
  v_j := public.farmer_upsert_harvest_offer(v_offer || jsonb_build_object('productId', v_p2, 'nameEn', 'Second offer, with photos'));
  perform pg_temp.chk('edited draft returns to review', v_j->>'status' = 'review');
  perform pg_temp.as_user(c_h);
  perform pg_temp.chk('other farm sees none of farm A''s offers', jsonb_array_length(public.farm_harvest_offers()) = 1
    and public.farm_harvest_offers()::text not like '%' || v_p1::text || '%');
  perform pg_temp.chk('anon cannot list farm offers', pg_temp.anon_try('select public.farm_harvest_offers()') <> 'OK');
  perform pg_temp.chk('customer cannot open the review list', pg_temp.call_as(c_c, 'select public.admin_list_harvest_offers()') = 'permission-denied');
  perform pg_temp.as_user(c_a);
  v_j := public.admin_list_harvest_offers();
  perform pg_temp.chk('review desk lists every offer with evidence', jsonb_array_length(v_j) = 3 and v_j#>>'{0,status}' = 'review'
    and v_j::text like '%120 trees%', left(v_j::text, 300));

  -- ---------------------------------------------------------------- ordering
  perform pg_temp.as_user(c_g);
  v_shop := (public.farmer_upsert_product('{"farmId":"farm_ps_a","category":"oil","name":"زيت متوفر","nameEn":"Oil in stock","unit":"1 l","priceMinor":800,"currency":"EUR","stockUnits":5}')->>'productId')::uuid;
  perform pg_temp.as_user(c_a);
  perform public.admin_review_product(jsonb_build_object('productId', v_shop, 'decision', 'list'));
  perform pg_temp.chk('pre-order cannot share an order', pg_temp.call_as(c_c, format($q$select public.quote_order('{"destCountry":"DE","items":[{"productId":"%s","quantity":1},{"productId":"%s","quantity":1}]}')$q$, v_p1, v_shop)) = 'presale-single');
  perform pg_temp.as_user(c_c);
  v_j := public.quote_order(jsonb_build_object('destCountry', 'DE', 'items', jsonb_build_array(jsonb_build_object('productId', v_p1, 'quantity', 4))));
  perform pg_temp.chk('quote marks the pre-order', (v_j->>'presale')::boolean and (v_j->>'itemsMinor')::bigint = 4000, v_j::text);
  v_o1 := pg_temp.paid_order(c_c, v_p1, 4, 'presale-key-0000001', c_contact, c_f);
  v_o2 := pg_temp.paid_order(c_d, v_p1, 3, 'presale-key-0000002', c_contact, c_f);
  perform pg_temp.as_pg();
  perform pg_temp.chk('both orders are paid', (select count(*) from public.orders where id in (v_o1, v_o2) and status = 'paid') = 2);
  perform pg_temp.chk('quota is the limit', pg_temp.call_as(c_c, format($q$select public.quote_order('{"destCountry":"DE","items":[{"productId":"%s","quantity":4}]}')$q$, v_p1)) = 'out-of-stock');
  perform pg_temp.as_anon();
  perform pg_temp.chk('progress shows the reserved units', (public.harvest_offers_public()#>>'{0,reservedUnits}')::int = 7
    and (public.harvest_offers_public()#>>'{0,soldUnits}')::int = 7);

  v_net := (4000 - 600) + (3000 - 450);
  v_adv := v_net * 30 / 100;
  perform pg_temp.chk('pre-order credit is held before funding', pg_temp.call_as(c_f, $q$select public.record_farm_payout('{"farmId":"farm_ps_a","amountMinor":1,"currency":"EUR","reference":"TR-PS-0"}')$q$) = 'failed-precondition');
  perform pg_temp.chk('unfunded pre-order does not ship', pg_temp.call_as(c_f, format($q$select public.admin_set_order_fulfilment('{"orderId":"%s","step":"shipped"}')$q$, v_o1)) = 'failed-precondition');
  perform pg_temp.chk('campaign cannot be settled before funding', pg_temp.call_as(c_f, format($q$select public.admin_set_harvest_offer_delivered('{"productId":"%s"}')$q$, v_p1)) = 'failed-precondition');

  -- ---------------------------------------------------------------- closing
  perform pg_temp.as_user(c_d);
  v_o3 := public.create_order(c_contact || jsonb_build_object('idempotencyKey', 'presale-key-0000003',
    'items', jsonb_build_array(jsonb_build_object('productId', v_p1, 'quantity', 1)))) ->> 'orderId';
  perform pg_temp.as_pg();
  update private.harvest_offers set sale_from = v_today - 20, sale_until = v_today - 1 where product_id = v_p1;
  perform pg_temp.chk('closed window takes no orders', pg_temp.call_as(c_c, format($q$select public.quote_order('{"destCountry":"DE","items":[{"productId":"%s","quantity":1}]}')$q$, v_p1)) = 'presale-closed');
  perform pg_temp.as_pg();
  perform pg_temp.chk('closing waits for an open order', private.close_harvest_offers() = 0
    and (select status from private.harvest_offers where product_id = v_p1) = 'listed');
  perform pg_temp.as_user(c_d);
  perform public.cancel_my_order(jsonb_build_object('orderId', v_o3));
  perform pg_temp.as_pg();
  delete from private.email_outbox where template like 'harvest_offer_%';
  v_n := private.close_harvest_offers();
  perform pg_temp.chk('minimum reached: campaign funded', v_n = 1 and (select status = 'funded' and sold_units = 7 from private.harvest_offers where product_id = v_p1));
  perform pg_temp.chk('funded product leaves the shop', (select status from public.products where id = v_p1) = 'unlisted');
  perform pg_temp.chk('farm and both buyers are told', (select count(*) from private.email_outbox where template = 'harvest_offer_funded') = 4);
  perform pg_temp.as_anon();
  perform pg_temp.chk('closed campaign is no longer public', jsonb_array_length(public.harvest_offers_public()) = 0);

  perform pg_temp.chk('only the advance can be paid out', pg_temp.call_as(c_f, format($q$select public.record_farm_payout('{"farmId":"farm_ps_a","amountMinor":%s,"currency":"EUR","reference":"TR-PS-1"}')$q$, v_adv + 1)) = 'failed-precondition'
    and pg_temp.call_as(c_f, format($q$select public.record_farm_payout('{"farmId":"farm_ps_a","amountMinor":%s,"currency":"EUR","reference":"TR-PS-2"}')$q$, v_adv)) = 'OK');
  perform pg_temp.chk('funded pre-order ships', pg_temp.call_as(c_f, format($q$select public.admin_set_order_fulfilment('{"orderId":"%s","step":"shipped"}')$q$, v_o1)) = 'OK');
  perform pg_temp.chk('settling waits for every delivery', pg_temp.call_as(c_f, format($q$select public.admin_set_harvest_offer_delivered('{"productId":"%s"}')$q$, v_p1)) = 'failed-precondition');
  perform pg_temp.as_user(c_f);
  perform public.admin_set_order_fulfilment(jsonb_build_object('orderId', v_o1, 'step', 'delivered'));
  perform public.admin_set_order_fulfilment(jsonb_build_object('orderId', v_o2, 'step', 'shipped'));
  perform public.admin_set_order_fulfilment(jsonb_build_object('orderId', v_o2, 'step', 'delivered'));
  perform pg_temp.chk('customer and farm cannot settle a campaign', pg_temp.call_as(c_c, format($q$select public.admin_set_harvest_offer_delivered('{"productId":"%s"}')$q$, v_p1)) = 'permission-denied'
    and pg_temp.call_as(c_g, format($q$select public.admin_set_harvest_offer_delivered('{"productId":"%s"}')$q$, v_p1)) = 'permission-denied');
  perform pg_temp.chk('finance settles the delivered campaign', pg_temp.call_as(c_f, format($q$select public.admin_set_harvest_offer_delivered('{"productId":"%s"}')$q$, v_p1)) = 'OK');
  perform pg_temp.chk('the rest is released', pg_temp.call_as(c_f, format($q$select public.record_farm_payout('{"farmId":"farm_ps_a","amountMinor":%s,"currency":"EUR","reference":"TR-PS-3"}')$q$, v_net - v_adv)) = 'OK');
  perform pg_temp.as_pg();
  perform pg_temp.chk('farm ledger is settled to zero', (select sum(amount_minor) from private.farm_ledger where farm_id = 'farm_ps_a') = 0);

  -- ---------------------------------------------------------------- failed campaign
  perform pg_temp.as_user(c_a);
  perform public.admin_review_harvest_offer(jsonb_build_object('productId', v_p3, 'decision', 'approve'));
  perform pg_temp.as_user(c_b);
  perform public.admin_review_harvest_offer(jsonb_build_object('productId', v_p3, 'decision', 'approve'));
  v_o4 := pg_temp.paid_order(c_c, v_p3, 2, 'presale-key-0000004', c_contact, c_f);
  perform pg_temp.as_pg();
  update private.harvest_offers set sale_from = v_today - 20, sale_until = v_today - 1 where product_id = v_p3;
  v_n := private.close_harvest_offers();
  perform pg_temp.chk('minimum missed: campaign failed', v_n = 1
    and (select status = 'failed' and sold_units = 2 from private.harvest_offers where product_id = v_p3),
    v_n || ' ' || (select status || '/' || coalesce(sold_units, -1) from private.harvest_offers where product_id = v_p3));
  perform pg_temp.chk('buyer and finance are told', (select count(*) from private.email_outbox where template = 'harvest_offer_failed') = 2
    and exists (select 1 from private.email_outbox where template = 'review_needed' and params->>'queue' = 'harvest_refunds'));
  perform pg_temp.chk('failed pre-order does not ship', pg_temp.call_as(c_f, format($q$select public.admin_set_order_fulfilment('{"orderId":"%s","step":"shipped"}')$q$, v_o4)) = 'failed-precondition');
  perform pg_temp.chk('failed campaign pays nothing out', pg_temp.call_as(c_f, $q$select public.record_farm_payout('{"farmId":"farm_ps_b","amountMinor":1,"currency":"EUR","reference":"TR-PS-4"}')$q$) = 'failed-precondition');
  perform pg_temp.as_user(c_a);
  perform pg_temp.chk('review desk shows the open refund', exists (select 1 from jsonb_array_elements(public.admin_list_harvest_offers()) e
    where e->>'productId' = v_p3::text and (e->>'refundsOpen')::int = 1));
  perform pg_temp.chk('finance refunds it', pg_temp.call_as(c_f, format($q$select public.refund_order('{"orderId":"%s","note":"Campaign minimum not reached"}')$q$, v_o4)) = 'OK');
  perform pg_temp.as_pg();
  perform pg_temp.chk('nothing held or owed after the refund', private.farm_presale_held('farm_ps_b', 'EUR') = 0
    and (select sum(amount_minor) from private.farm_ledger where farm_id = 'farm_ps_b') = 0);
  perform pg_temp.chk('closing job is scheduled', (select count(*) from cron.job where jobname = 'faseela-close-harvest-offers') = 1);
  perform pg_temp.chk('normal products keep the shop kind', (select kind from public.products where id = v_shop) = 'shop');

  select count(*) filter (where not ok) into v_n from t_chk;
  raise exception 'TEST SUMMARY passed=% failed=% :: %', (select count(*) filter (where ok) from t_chk), v_n, coalesce((select string_agg(name, ' | ') from t_chk where not ok), 'all good');
end
$t$;
