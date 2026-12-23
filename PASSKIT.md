# Owners' passes (PassKit)

Each owner gets an Apple Wallet / Google Wallet pass for their reindeer. It updates after every race with their balance, their reindeer's latest result and their winnings.

```
Game (laptop)  ──►  Supabase Edge Function "owner-pass"  ──►  PassKit Members API
                    (holds the PassKit token as a secret)       (pushes updates to wallets)
Phone          ──►  "Add to Wallet" button → https://pub1.pskt.io/<member id>
```

The PassKit token never goes in the web page. It lives only in Supabase's secrets.

## 1. PassKit: create the program and design the pass

1. Create a **Membership** program, e.g. *Reindeer Race Night*.
2. In the program's data fields, add **custom fields** with exactly these names (the function sends them as member `metaData`):

   | Label on pass | Unique name | Example value |
   |---|---|---|
   | BALANCE | `meta.balance` | £1,240 |
   | POSITION | `meta.position` | 2nd of 15 |
   | REINDEER | `meta.reindeer` | Blitzen Bolt |
   | LAST RACE | `meta.lastRace` | WON The Christmas Grand National! · +£200 owner's bonus |
   | Race night | `meta.raceNight` | The North Pole Christmas Races |
   | Reindeer no. | `meta.reindeerNo` | 1 |
   | Total winnings | `meta.totalWinnings` | £340 |

   All are **Text**, **Different per pass**, not required.

   The member's **display name** is the player's name, and **points** is their balance as a whole number.
3. **Design one pass template** (the first reindeer):
   - Strip image (Apple): `01-blitzen-bolt-strip.png` (1125×432). Hero image (Google): `01-blitzen-bolt-hero.png` (1032×336). Square portrait if you need one: `…-thumbnail.png` (270×270).
   - The left of each image is darkened, so text overlaid there stays readable.
   - Front: BALANCE top right, OWNER (display name), POSITION and REINDEER along the bottom, LAST RACE in the wide slot. Add the others to the back.
   - **Lock-screen pings:** give LAST RACE (`lastRace`) a change message (e.g. `%@`) so Apple Wallet notifies the owner when their reindeer runs.
4. **Create 12 tiers, one per reindeer, with ids `r1` to `r12`.** Duplicate the template for each, swap in that reindeer's images, and match the colours to its silks:

   | Tier | Reindeer | Silks (main / trim) |
   |---|---|---|
   | r1 | Blitzen Bolt | #c8102e / #f6c445 |
   | r2 | Rudolph's Revenge | #e11d2e / #ffffff |
   | r3 | Prancer's Pride | #6a2c91 / #d9d9e8 |
   | r4 | Mince Pie Menace | #7a4a1e / #f6c445 |
   | r5 | Comet Tail | #2a8fd6 / #ffffff |
   | r6 | Tinselworth | #8d99a6 / #0f6b4a |
   | r7 | Sprout Dodger | #3c8d2f / #ffffff |
   | r8 | Lapland Lightning | #1f4fa8 / #ffd400 |
   | r9 | Mulled Mischief | #7b1230 / #ff8a1f |
   | r10 | Cracker Jack | #ff7a00 / #1a1a1a |
   | r11 | Boxing Day Blues | #14284b / #9fd3ff |
   | r12 | Last Minute Shopper | #ff4fa3 / #1a1a1a |

   Short on time? Make a single tier (e.g. `owner`) with a generic design and use `PASSKIT_TIER_ID` instead. The reindeer name still shows on every pass.
5. Copy the **Program ID**.
6. **Developer Tools → Long Lived Token → Generate API Token.** Copy it and keep it secret. It gives full access to the account.

## 2. Supabase: table, function and secrets

1. **SQL Editor:** paste and run `supabase/passes.sql`.
2. **Edge Functions → Deploy a new function → Via Editor.** Name it exactly `owner-pass`, replace the example code with `supabase/functions/owner-pass/index.ts`, and click **Deploy**.
   (Or with the Supabase CLI: `supabase functions deploy owner-pass`.)
3. **Edge Functions → Secrets:** add
   - `PASSKIT_TOKEN`: the long-lived token
   - `PASSKIT_PROGRAM_ID`: the program id
   - `PASSKIT_TIER_PREFIX`: `r` (one tier per reindeer, r1 … r12), **or** `PASSKIT_TIER_ID`: a single tier id for everyone
   - `PASSKIT_REGION`: only if your PassKit account is on the US server, set it to `pub2` (the default is `pub1`, EU)

## 3. Turn it on in the game

In `config.js` add `passkit: true`:

```js
window.RRN_CONFIG = window.RRN_CONFIG || {
  supabaseUrl: 'https://ipygpaygyklczviublsw.supabase.co',
  supabaseKey: 'sb_publishable_...',
  passkit: true
};
```

Then `git add . && git commit -m "Owners' passes" && git push`.

## 4. Using it

- **Players tab → Owners' passes → Issue / update passes.** This creates a pass for every owner and reports what happened, including any PassKit errors.
- Owners' phones then show **You own Mince Pie Menace [Add to Wallet]** at the top.
- After every race (and after a bust payout) the game updates all passes automatically. You can also press the button again at any time.
- Members are keyed by `externalId` = the player's id, so pressing Issue twice never makes duplicates.

## Troubleshooting

- **"PassKit secrets are not set"**: check the three secret names in Supabase.
- **"Only the bookie can do that"**: you're not signed in as the meeting's host.
- **"enrol failed (401/403)"**: the token is wrong or expired.
- **"enrol failed (400)"**: usually a wrong program or tier id, or a custom field name that doesn't exist in the program.
- **Function logs:** Supabase → Edge Functions → owner-pass → Logs.
