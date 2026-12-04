// Guards the contract between the browser client and the database: every RPC the client calls must exist in the
// migrations with the argument shape the client sends. PostgREST answers a shape mismatch with 404, which the mocked
// browser suites cannot see (2026-12-04: admin_list_master_data and staff_security_state broke three admin pages).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('..', import.meta.url).pathname;
const client = readFileSync(join(root, 'src/supabase-client.src.mjs'), 'utf8');
const migrationsDir = join(root, 'supabase/migrations');

/** Public function signatures after all migrations ran, as name -> Set of normalised argument lists. */
function publicSignatures() {
  const live = new Map();
  const files = readdirSync(migrationsDir).filter((f) => f.endsWith('.sql')).sort();
  const norm = (args) => args.replace(/\s+default\s+[^,]+/gi, '').replace(/\s+/g, ' ').trim().toLowerCase();
  const pattern = /(create(?:\s+or\s+replace)?|drop)\s+function\s+(?:if\s+exists\s+)?public\.([a-z0-9_]+)\s*\(([^)]*)\)/gi;
  for (const file of files) {
    const sql = readFileSync(join(migrationsDir, file), 'utf8').replace(/--[^\n]*/g, '');
    for (const [, verb, name, args] of sql.matchAll(pattern)) {
      const set = live.get(name) || new Set();
      if (verb.toLowerCase() === 'drop') set.delete(norm(args)); else set.add(norm(args));
      live.set(name, set);
    }
  }
  return live;
}

/** The calls the client makes, with the argument shape each one sends. */
function clientCalls() {
  const calls = [];
  for (const [, kind, name] of client.matchAll(/\b(callable|callableNoArg)\('([a-z0-9_]+)'\)/g)) calls.push({ name, args: kind === 'callable' ? 'payload' : '' });
  for (const [, name, arg] of client.matchAll(/supabase\.rpc\('([a-z0-9_]+)'(?:\s*,\s*\{\s*([a-z_]+))?/g)) calls.push({ name, args: arg || '' });
  return calls;
}

test('every client RPC matches a public function signature in the migrations', () => {
  const live = publicSignatures();
  const calls = clientCalls();
  assert.ok(calls.length > 50, 'client RPC calls were found');
  const problems = [];
  for (const { name, args } of calls) {
    const sigs = [...(live.get(name) || [])];
    if (!sigs.length) { problems.push(`${name}: no public function in the migrations`); continue; }
    const ok = args === '' ? sigs.includes('') : sigs.some((sig) => sig.split(',')[0].trim().split(' ')[0] === args);
    if (!ok) problems.push(`${name}: client sends ${args ? `{ ${args} }` : 'no arguments'}, database has (${sigs.join(' | ')})`);
  }
  assert.deepEqual(problems, []);
});
