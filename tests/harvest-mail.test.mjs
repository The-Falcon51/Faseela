import { test } from 'node:test';
import assert from 'node:assert/strict';

// templates.ts reads Deno.env at load time; a stub is enough for the pure render function.
globalThis.Deno = globalThis.Deno || { env: { get: () => undefined } };
const { render } = await import('../supabase/functions/send-emails/templates.ts');

test('weighed harvest review mails use harvest wording, mill pressings keep the pressing wording', () => {
  const harvest = render('batch_certified', { treeId: 'tree_14', certificateSerial: 'W-1', unit: 'kg' });
  assert.match(harvest.subject, /Weighed harvest approved/);
  assert.match(harvest.en, /Harvest record/);
  assert.doesNotMatch(`${harvest.subject} ${harvest.en} ${harvest.ar}`, /Pressing|العصر|certificate/i);

  const rejected = render('batch_rejected', { treeId: 'tree_14', unit: 'kg', note: 'no' });
  assert.match(rejected.subject, /Weighed harvest not approved/);
  assert.doesNotMatch(`${rejected.subject} ${rejected.en}`, /Pressing/);

  const pressing = render('batch_certified', { treeId: 'tree_01', certificateSerial: 'LAB-1', unit: 'l' });
  assert.match(pressing.subject, /Pressing batch certified/);
  assert.match(render('batch_rejected', { treeId: 'tree_01' }).subject, /Pressing batch not certified/);
});

test('harvest pre-order mails render for every template the database sends, with escaped values', () => {
  const p = { productId: 'x', name: '<b>Oil</b>', soldUnits: 7, minUnits: 6, deliveryFrom: '2027-01-01', deliveryUntil: '2027-02-01',
    saleUntil: '2026-12-31', note: 'Need photos', amountMinor: 5950, currency: 'EUR' };
  for (const t of ['harvest_offer_listed', 'harvest_offer_rejected', 'harvest_offer_funded', 'harvest_offer_failed', 'harvest_offer_delivered']) {
    const r = render(t, p);
    assert.ok(r.subject && r.ar && r.en, t);
    assert.doesNotMatch(`${r.ar} ${r.en}`, /<b>Oil<\/b>/, `${t} escapes the product name`);
  }
  assert.match(render('harvest_offer_funded', p).en, /7 of 6 units/);
  assert.match(render('harvest_offer_failed', p).en, /refunded in full/);
  assert.match(render('harvest_offer_rejected', p).en, /Need photos/);
  assert.match(render('harvest_offer_delivered', p).en, /59\.50 EUR/);
});
