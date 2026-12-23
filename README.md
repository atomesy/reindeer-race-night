# Reindeer Race Night

A Christmas race-night betting game. The laptop on the TV is the bookie's screen (race card, parade, races, leaderboard). Everyone else scans a QR code and bets from their phone.

```
index.html            the whole game (host screen + phone screen)
config.js             your Supabase URL and key go here
supabase/schema.sql   database setup: paste into Supabase once
```

Plain HTML, CSS and JavaScript. No build step, no npm.

**Two modes**
- `config.js` empty → standalone: one laptop, you take every bet. Saves in the browser.
- `config.js` filled in → online: phones bet for themselves, everything is saved in Supabase.

---

## 1. Set up Supabase (about 10 minutes)

1. Go to [supabase.com](https://supabase.com), sign in and create a **new project** (free plan, region **London**). Save the database password somewhere, you won't need it day to day.
2. Open **SQL Editor → New query**, paste the whole of `supabase/schema.sql` and press **Run**. You should see "Success. No rows returned".
3. **Authentication → Sign In / Providers**: turn on **Allow anonymous sign-ins**. This is how phones join without making an account.
4. **Authentication → Users → Add user → Create new user**: enter your email and a password, and tick **Auto Confirm User**. That's your bookie login.
5. **Project Settings → API Keys**: copy the **publishable key** (starts `sb_publishable_`; on older projects it's the long `anon` key).
   **Project Settings → Data API** (or the project's **Connect** button): copy the **Project URL** (`https://xxxx.supabase.co`).
6. Paste both into `config.js`:
   ```js
   window.RRN_CONFIG = window.RRN_CONFIG || {
     supabaseUrl: 'https://xxxx.supabase.co',
     supabaseKey: 'sb_publishable_xxxx'
   };
   ```
   The publishable key is meant to be public, so it's fine in GitHub. **Never** put the `secret` / `service_role` key in this project.

Menu names in Supabase move around now and then. If something isn't exactly where it says, it's close by.

## 2. Put it online (GitHub Pages)

1. Create a GitHub repo (e.g. `reindeer-race-night`) and push these files:
   ```bash
   git init
   git add .
   git commit -m "Reindeer Race Night"
   git branch -M main
   git remote add origin https://github.com/YOUR-USERNAME/reindeer-race-night.git
   git push -u origin main
   ```
2. In the repo: **Settings → Pages → Build and deployment → Source: Deploy from a branch**, branch `main`, folder `/ (root)`. Save.
3. **Custom domain:** in the same Pages screen, enter `reindeerrace.tomes.me` and save.
4. **DNS (your dad):** add a record on `tomes.me`:
   ```
   Type: CNAME   Name: reindeerrace   Value: YOUR-USERNAME.github.io
   ```
5. Once GitHub shows the domain as verified, tick **Enforce HTTPS** (can take up to an hour). HTTPS matters: phones need it for the sign-in to stick.

To try it before DNS is ready, use `https://YOUR-USERNAME.github.io/reindeer-race-night/`.

## 3. Running a night

1. On the laptop, open the site and sign in with the bookie email and password.
2. **Open a new meeting**: type everyone's names, choose the starting bank and number of races.
3. Go to **Phones** and put that screen on the TV. People scan the QR code, tap their name and choose a 4-digit PIN. The list shows who has joined.
4. For each race, on **Next race**:
   - **Reveal the weather** and **Paddock news** (the odds move on everyone's phone too)
   - **Open phone betting**: phones can bet. You can still take bets on the laptop for anyone.
   - **Start the race**: betting closes everywhere, the race plays on the TV, then everyone is paid out automatically and phones show their result.
5. **Players** tab: bailouts, +/- money, reset someone's PIN, add late arrivals, reset the races, switch meeting.

If the laptop is refreshed or closed, sign back in and it carries on from where it was. Phones remember who they are, too.

## 4. Test run before Christmas (do this!)

- [ ] Open the site on the laptop, sign in, create a test meeting with 3 names
- [ ] Scan the QR code with two phones, join as two different people
- [ ] Reveal the weather, open phone betting, place a bet from each phone
- [ ] Check the bets appear on the laptop's bet slip, marked PHONE
- [ ] Run the race, check balances on the phones and the leaderboard match
- [ ] Refresh the laptop and a phone mid-race: both should pick up again
- [ ] **Players → Reset the races** to start fresh for the real night

## Good to know

- **Free Supabase projects pause after about a week without use.** Open the site (or the Supabase dashboard) on Christmas Eve so it's awake.
- **Lots of phones on one Wi-Fi:** Supabase limits how many anonymous sign-ins come from one internet connection per hour (around 30 by default). That's plenty for one night, but repeated testing can hit it. If phones get a rate-limit error, raise it in **Authentication → Rate Limits**.
- **Forgotten PIN:** Players tab → Reset PIN, then they choose a new one.
- **Running it locally in VS Code:** use the Live Server extension, then open `http://localhost:5500` on the laptop. Phones can't reach `localhost`, so test phones against the GitHub Pages site.

## How the data works

| Table | What it holds | Who can read | Who can change |
|---|---|---|---|
| `meetings` | Title, join code, starting bank, bookie's profit | Everyone signed in | Host |
| `players` | Names, balances, whether they've joined | Everyone | Host (balances only change through the functions below) |
| `player_pins` | Hashed PINs | Nobody | Only `claim_player` |
| `syndicates` | Who owns which reindeer | Everyone | Host |
| `races` | Runners, revealed weather and news, odds, status, result | Everyone | Host |
| `race_secrets` | Weather and news before they're revealed | Host | Host |
| `bets` | Every bet and what it returned | Your own (host sees all) | Only the functions below |
| `ledger` | Every pound that moved, and why | Your own (host sees all) | Only the functions below |

**Database functions** (the only way money moves):
- `claim_player(player, pin)`: a phone claims a name; the PIN is set the first time. Five wrong guesses locks it for a minute.
- `place_bet(race, player, type, selections, stake)`: checks that betting is open, that it's your own money and that you have enough, and takes the odds from the race, never from the phone.
- `undo_bet(bet)`: refunds a bet before the off.
- `settle_race(race)`: pays every bet and the owners' bonuses in one go. It can only run once per race.
- `adjust_bank(player, amount, reason)`: bailouts and manual changes (host only).
- `reset_pin(player)` and `reset_meeting(meeting)`: host only.

The laptop decides each race's result and saves it before the animation plays. The database then works out the payouts.
