// Reindeer Race Night: owners' passes for Apple Wallet and Google Wallet via PassKit.
//
// Deploy as a Supabase Edge Function called "owner-pass".
// Secrets (Supabase > Edge Functions > Secrets):
//   PASSKIT_TOKEN       PassKit long-lived API token (Developer Tools > Long Lived Token)
//   PASSKIT_PROGRAM_ID  Membership program id
//   PASSKIT_TIER_ID     Tier id inside that program (e.g. "owner"), used when there's one tier for everyone
//   PASSKIT_TIER_PREFIX optional: one tier per reindeer, ids <prefix>1 … <prefix>12 (e.g. "r" -> r1 … r12)
//   PASSKIT_REGION      optional: "pub1" (EU, default) or "pub2" (US)
//   PASSKIT_EMAIL_DOMAIN optional: domain for the placeholder emails PassKit insists on (default example.com, which can never receive mail)
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.
//
// The game calls it with { action: "issue" | "sync", meeting_id }.
// "issue" creates any missing passes and updates them all; "sync" only updates existing ones.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';

const REINDEER = ['Blitzen Bolt', "Rudolph's Revenge", "Prancer's Pride", 'Mince Pie Menace', 'Comet Tail', 'Tinselworth',
  'Sprout Dodger', 'Lapland Lightning', 'Mulled Mischief', 'Cracker Jack', 'Boxing Day Blues', 'Last Minute Shopper'];

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const reply = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

const ord = (n) => { const s = ['th', 'st', 'nd', 'rd'], v = n % 100; return n + (s[(v - 20) % 10] || s[v] || s[0]); };
const money = (n) => (n < 0 ? '-£' : '£') + Math.abs(Math.round(n)).toLocaleString('en-GB');

// Works out what each owner's pass should say. Pure, so it is easy to test.
export function buildPassData(meeting, players, syndicates, races, ledger) {
  const settled = races.filter((r) => r.status === 'settled' && r.result).sort((a, b) => a.idx - b.idx);
  const ranked = players.slice().sort((a, b) => b.bank - a.bank);
  return syndicates.map((s) => {
    const p = players.find((x) => x.id === s.player_id);
    if (!p) return null;
    const no = s.reindeer_no, name = REINDEER[no];
    let lastResult = 'Waiting for the first race';
    for (let i = settled.length - 1; i >= 0; i--) {
      const r = settled[i];
      if (!r.runners.includes(no)) continue;
      const res = r.result, pos = res.order.indexOf(no);
      const bonus = ledger.filter((l) => l.player_id === p.id && l.race_id === r.id && l.reason === 'owner_bonus')
        .reduce((a, l) => a + l.amount, 0);
      if (pos === 0) lastResult = `WON ${r.name}!`;
      else if (pos > 0) lastResult = `${ord(pos + 1)} in ${r.name}`;
      else if ((res.fallers || []).some((f) => f.id === no)) lastResult = `Fell in ${r.name}`;
      else if ((res.ev || []).some((e) => e.type === 'santa' && e.id === no)) lastResult = `Taken by Santa in ${r.name}`;
      else lastResult = `Ran in ${r.name}`;
      if (bonus > 0) lastResult += ` · +${money(bonus)} owner's bonus`;
      break;
    }
    const winnings = ledger.filter((l) => l.player_id === p.id && (l.reason === 'payout' || l.reason === 'owner_bonus'))
      .reduce((a, l) => a + l.amount, 0);
    const rank = ranked.findIndex((x) => x.id === p.id) + 1;
    return {
      player: p,
      no,
      points: p.bank,
      // Keys match the custom fields' Unique names in the PassKit designer (meta.<key>).
      metaData: {
        balance: money(p.bank),
        position: `${ord(rank)} of ${players.length}`,
        reindeer: name,
        lastRace: lastResult,
        raceNight: meeting.title,
        reindeerNo: String(no + 1),
        totalWinnings: money(winnings),
      },
    };
  }).filter(Boolean);
}

// PassKit's program asks for some personal details; the game only knows a name, so fill them from that.
function personFor(p, domain) {
  const parts = p.name.trim().split(/\s+/);
  return {
    displayName: p.name,
    forename: parts[0],
    surname: parts.slice(1).join(' ') || parts[0],
    emailAddress: `player-${p.id.slice(0, 8)}@${domain}`,
  };
}

async function passkit(region, token, method, path, body) {
  const r = await fetch(`https://api.${region}.passkit.io${path}`, {
    method,
    headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await r.text();
  let json = {};
  try { json = text ? JSON.parse(text) : {}; } catch { json = { raw: text }; }
  return { ok: r.ok, status: r.status, json };
}

async function handler(req) {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  try {
    const { action, meeting_id } = await req.json();
    const TOKEN = Deno.env.get('PASSKIT_TOKEN'), PROGRAM = Deno.env.get('PASSKIT_PROGRAM_ID'), TIER = Deno.env.get('PASSKIT_TIER_ID'), PREFIX = Deno.env.get('PASSKIT_TIER_PREFIX');
    const REGION = Deno.env.get('PASSKIT_REGION') || 'pub1';
    const EMAIL_DOMAIN = Deno.env.get('PASSKIT_EMAIL_DOMAIN') || 'example.com';
    if (!TOKEN || !PROGRAM || !(TIER || PREFIX)) return reply({ error: 'PassKit secrets are not set in Supabase yet' }, 500);

    const db = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'));
    const jwt = (req.headers.get('Authorization') || '').replace(/^Bearer\s+/i, '');
    const { data: { user } } = await db.auth.getUser(jwt);
    const { data: meeting } = await db.from('meetings').select('*').eq('id', meeting_id).single();
    if (!user || !meeting || meeting.host_id !== user.id) return reply({ error: 'Only the bookie can do that' }, 403);

    const [{ data: players }, { data: syndicates }, { data: races }, { data: ledger }, { data: passes }] = await Promise.all([
      db.from('players').select('*').eq('meeting_id', meeting_id),
      db.from('syndicates').select('*').eq('meeting_id', meeting_id),
      db.from('races').select('id,idx,name,runners,status,result').eq('meeting_id', meeting_id),
      db.from('ledger').select('player_id,race_id,amount,reason').eq('meeting_id', meeting_id),
      db.from('passes').select('*').eq('meeting_id', meeting_id),
    ]);

    const rows = buildPassData(meeting, players || [], syndicates || [], races || [], ledger || []);
    let issued = 0, updated = 0;
    const errors = [];
    for (const row of rows) {
      const p = row.player;
      let id = (passes || []).find((x) => x.player_id === p.id)?.passkit_id;
      if (!id && action !== 'issue') continue;
      const member = { programId: PROGRAM, tierId: PREFIX ? `${PREFIX}${row.no + 1}` : TIER, externalId: p.id, person: personFor(p, EMAIL_DOMAIN), points: row.points, metaData: row.metaData };
      try {
        if (!id) {
          const found = await passkit(REGION, TOKEN, 'GET', `/members/member/externalId/${PROGRAM}/${p.id}`);
          if (found.ok && found.json.id) id = found.json.id;
          else {
            const made = await passkit(REGION, TOKEN, 'POST', '/members/member', member);
            if (!made.ok || !made.json.id) throw new Error(`enrol failed (${made.status}): ${JSON.stringify(made.json)}`);
            id = made.json.id;
            issued++;
          }
          await db.from('passes').upsert({ player_id: p.id, meeting_id, passkit_id: id, url: `https://${REGION}.pskt.io/${id}`, updated_at: new Date().toISOString() });
        }
        const up = await passkit(REGION, TOKEN, 'PUT', '/members/member', { id, ...member });
        if (!up.ok) throw new Error(`update failed (${up.status}): ${JSON.stringify(up.json)}`);
        await db.from('passes').update({ updated_at: new Date().toISOString() }).eq('player_id', p.id);
        updated++;
      } catch (e) {
        errors.push(`${p.name}: ${e.message || e}`);
      }
    }
    return reply({ ok: errors.length === 0, owners: rows.length, issued, updated, errors });
  } catch (e) {
    return reply({ error: String(e && e.message || e) }, 500);
  }
}

if (typeof Deno !== 'undefined') Deno.serve(handler);