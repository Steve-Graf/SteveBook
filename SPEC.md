# SteveBook — WoW: Forever sportsbook addon (spec v0.1)

A sportsbook that runs entirely inside World of Warcraft: Forever. One player runs a **book**
(the bookie); friends **join** it and bet in-game gold on lines the bookie posts. All bets
run on **credit**: nothing is collected up front, and the addon keeps a running balance per
bettor that gets settled up in gold whenever people feel like it.

"SteveBook" is a working name. Rename freely (addon folder, .toc, SavedVariables, comm prefix).

---

## 1. Roles

### Bookie
- On open, chooses which sportsbook to manage: **create new** or **pick existing** (a bookie
  can run several books).
- Creating a book generates a **join code** (e.g. `NFL-K7Q2`) to share with friends.
- Approves or denies join requests; can remove members.
- Posts markets (moneyline, spread, over/under) with American odds and a close time.
- Can edit odds (affects only new bets), lock, void, and settle markets.
- Sees all bets, exposure per market, and every bettor's balance.
- Records settle-up payments (gold changing hands).
- Imports lines in bulk from a pasted import string (see §7).

### Bettor
- Enters a join code to request access to a book; waits for approval.
- Sees open markets, places bets by clicking a selection and entering a stake.
- Sees their open bets, settled bets, and running balance with the book.
- May belong to more than one book.

---

## 2. Odds and payout math (American odds)

Stakes and balances are stored in **copper** (integer). 1g = 10000c. Display as g/s/c.

Profit on a winning bet:
- odds > 0 (e.g. +150): `profit = floor(stake * odds / 100)`
- odds < 0 (e.g. -110): `profit = floor(stake * 100 / |odds|)`

Outcomes:
- **Win**: bettor balance `+profit`
- **Loss**: bettor balance `-stake`
- **Push** (spread/total lands exactly on the line): `0`
- **Void** (bookie cancels the market or bet): `0`

The odds stored on a bet are the odds **at the moment the bookie accepted it**. Later line
changes never affect existing bets.

Rounding: always floor profit to whole copper. Keep the math in one pure function with tests
(it can be unit-tested outside WoW with plain Lua 5.1).

---

## 3. Credit model

- Every bettor has a **balance** per book. Positive = book owes the bettor; negative = bettor
  owes the book.
- Settlement of a market updates balances immediately.
- **Settle-up**: the bookie records a payment ("Bob paid 250g" or "paid Bob 120g"), which moves
  the balance toward zero. v1 records payments manually from the Ledger tab.
- Optional per-bettor **credit limit** (max negative balance + open risk). Default: none.
  When set, the book rejects bets that would exceed it.
- **Stake limits** (v1 starting values): a stake is a whole number of silver and at most 1g,
  for example 20s, 50s or 1g. The constants live in `Odds.lua` (`MAX_STAKE`, `STAKE_STEP`,
  `StakeCheck`) so the bookie and the bet slip share one rule. Raise them there when the
  group is comfortable.
- Stretch: watch the trade window (trade with a member, money changes hands) and offer
  "Record this as a settle-up payment?" automatically.

---

## 3a. Parlays

A parlay is one stake on 2 to 8 legs (`Odds.MIN_PARLAY_LEGS`, `Odds.MAX_PARLAY_LEGS`). Every leg is a
selection on an open market. There is no payout cap in v1 (a huge hit is a feature). The stake rules
in §3 apply unchanged, and the stake is the amount at risk (credit limits count it like any bet).

- **Price:** multiply each leg's decimal odds; the stored `Bet.odds` is the combined American odds
  (rounded, for display). Profit is computed from the decimal product and floored to whole copper
  (`Odds.ParlayProfit`), never from the rounded American number.
- **Which legs may share a parlay** (`Odds.ParlayConflict`): legs on different games never conflict.
  Within one game (same event and close time) a parlay may hold **one side bet (moneyline or spread)
  plus one total (over or under)**. Rejected: moneyline + spread, two spreads, over + under, and the
  same market twice.
- **Lines:** BET_PLACE carries the spread/total line the bettor saw (per leg for parlays). If the
  market's line moved, the bookie rejects with `odds_changed` plus `currentOdds` and `currentLine`,
  and the slip re-confirms, exactly as for moved odds.
- **Locked-in odds:** each leg keeps the odds at the moment the bookie accepted the parlay. If any
  leg's odds changed since the bettor saw them, the whole parlay is rejected (`odds_changed`, with
  `legIndex`), same as a single bet.
- **Grading** (`Odds.GradeParlay`): a lost leg loses the parlay at once, even while other legs are
  still pending. Otherwise the parlay stays open until every leg is resolved. A push or void leg
  drops out and the rest are priced without it. If nothing won, the result is a push (or void when
  every leg is void). Correcting a market result re-grades every parlay with a leg on it, reversing
  the old ledger effect first, exactly like single bets.
- A game that has started is closed for parlays too: the bookie rejects any parlay with a leg whose
  market is not open (`market_closed`, `legIndex`).

## 3b. Group bets ("All Bets")

Any active member can see what everyone in the book has bet. This is a deliberate loosening of
privacy (the group asked for it): other members' picks and stakes are visible to every member.

- A bettor's **All Bets** tab sends `BETS_REQ` when it opens and again every 30 s while it is shown.
  The bookie answers the asker only with `BETS` (priority BULK), and ignores a member who asks more
  often than every 5 s.
- `BETS.bets` holds open bets plus bets settled in the last 48 hours (`Bookie.GROUP_SETTLED_KEEP`),
  voided bets left out, newest first, at most 60 (`Bookie.GROUP_BETS_MAX`). Entry:
  `{ id, who, text, stake (copper), status, at (placed), win? (open bets: profit if it wins),
  legs? (open bets: the picks as a list of { m = market id, s = selection id }, one for a single) }`.
  `text` is rendered by the bookie so the client needs no market data (at most 160 bytes; a parlay drops trailing legs and ends ", ..."): a single reads
  "LAL +5.5 -110, LAL @ BOS", a parlay "3-leg parlay +738: LAL +5.5, Over 231.5, MIA ML".
- **Tail.** Each open row has a **Tail** button (off for settled bets and for a bookie that sends no `legs`). It puts
  the bet's picks on the bettor's own slip (`Slip.Tail`: one pick = single, several = parlay, replacing that mode's
  slip only) at today's odds and lines, skips picks whose game has started or is gone or that break the parlay rules,
  and switches to the Lines tab. The stake is the tailer's own; nothing is placed until they bet. Old bookies simply
  send no `legs`, so Tail stays off.
- The bookie window already lists every bet in its Bets tab.

## 4. Data model (bookie's SavedVariables are the source of truth)

Saved data is per character (`SavedVariablesPerCharacter`): a book belongs to the character that
created it, and each character keeps its own bettor cache.

```
Book {
  id, code, name, ownerName, createdAt,
  members = { [playerName] = { status = "pending"|"active"|"removed", joinedAt, creditLimit? } },
  markets = { [marketId] = Market },
  bets    = { [betId] = Bet },
  ledger  = { [playerName] = { balance = copper, payments = { {amount, at, note} } } },
  rev     -- monotonically increasing revision number, bumped on every change
}

Market {
  id, sport, event,           -- e.g. "NFL", "PHI @ DAL"
  type = "moneyline"|"spread"|"total",
  line,                       -- spread (e.g. -3.5 for the first selection) or total (47.5); nil for ML
  selections = { { id, label, odds } },   -- ML/spread: 2 sides; total: Over/Under
  closesAt,                   -- GetServerTime() epoch; betting auto-locks after this
  status = "open"|"locked"|"settled"|"void",
  result,                     -- winning selection id, or "push"
}

Bet {
  id, bettor, marketId, selectionId,   -- a single bet; a parlay has `legs` instead (below)
  legs? = { { marketId, selectionId, odds, status = "pending"|"won"|"lost"|"push"|"void" }, ... },
  stake,                      -- copper
  odds,                       -- locked in at acceptance (a parlay: combined American odds)
  line?,                      -- spread/total: the line at acceptance (a parlay leg carries its own `line`);
                              -- a market's line can move later (import updates), bets keep theirs
  status = "pending"|"accepted"|"rejected"|"won"|"lost"|"push"|"void",
  placedAt, settledAt, rejectReason?
}
```

Bettor clients keep a **cache** of each book they belong to (markets + their own bets +
their balance) so the UI works when the bookie is offline. The cache is replaced on sync.

---

## 5. Networking

Uses addon messages (`C_ChatInfo.SendAddonMessage`), invisible to players' chat.

**Finding the book:** the join code maps to a hidden custom chat channel (e.g.
`gb` + code). Both bookie and bettors join it via `JoinTemporaryChannel`, hide it from all chat
frames, and send addon messages over `CHANNEL`. Bettors never need the bookie's character name.
Fallback if CHANNEL addon messages are restricted in Forever: bettor enters the bookie's name
too and everything goes over addon `WHISPER`.

**Channel numbers:** the game numbers channels in the order they are joined, so a channel joined while the player's
own (General, Trade, ...) are still coming up takes `/1` and pushes them down. `Comm` therefore holds a join gate:
after each loading screen (15 s at login, 5 s otherwise) no new channel is joined until the player's own channels are
listed (`GetChannelList`) and unchanged for 3 s, or 60 s have passed. A channel already held keeps working; messages
sent meanwhile are queued, and the guild path works. `/book net` says "not joined yet" while the gate is closed.

**Addressed replies:** messages meant for one player (JOIN_OK/DENY, SYNC, BET_ACK/REJECT, BALANCE)
go out on the same hidden channel with the envelope field `to` set to that player's name; every
other client drops them. Addon WHISPERs are not used: in Forever the send call returned success
but the message never arrived. Consequence: other members' clients receive (and ignore) each
other's balances and bets on the wire, which fits the friends-only trust model below.

**Testing alone:** `/book loopback` lets one character act as bookie and bettor of its own book.
`Comm.Send` then also hands each message to the same client's handlers for the other role (the
bettor side appears to the bookie as the member `Loopback`, whom you approve). It is a test aid;
leave it off for real play.

**Compression:** a message over 200 bytes is deflated (LibDeflate, vendored in `Libs/`) and sent
as `ZD1` + encoded bytes before AceComm chunks it. A whole-book SYNC of 90 markets drops from
19.5 KB (about 28 s at the throttle rate) to about 1.5 KB. Clients older than this change cannot
read compressed messages, so everyone in a book must update together.

**Player names:** in Forever the sender of an addon message arrives as "Tuesday lol" or "Steve
Spinebreaker" (a space and a second word) while `UnitName("player")` returns only "Tuesday" or
"Steve". `Comm` reduces every sender and every `to` to the first word (names with a `-Realm` suffix
keep it), so members, owners and addresses are all the short form. Two friends who share a first
name would collide; revisit if that ever happens.

**Finding a book:** a bookie's client announces each of their **listed** books in the casino's shared
hidden lobby channel (`Protocol.LOBBY_CODE`): `LOBBY_BOOKS` carries `{ code, name, owner, members,
markets }` when a book is created or changed and every 30 s, and when a player's list asks with
`LOBBY_ASK`. A listing counts only when the owner announces their own book, disappears 100 s after
the last announcement, and `/book hide` takes the active book off the list (it can still be joined
by code, and joining still needs the bookie's approval). The Join screen shows the list and keeps a
code box for books that are hidden or not showing.

**Authority:** the bookie's client validates everything. Bettor clients only *request*.
(These are friends; clients can be modified, so this is about preventing mistakes and races,
not cheating.)

**Messages** (all carry protocol version + book code):

| Message        | From → To        | Purpose |
|----------------|------------------|---------|
| JOIN_REQ       | bettor → bookie  | Ask to join |
| JOIN_OK / JOIN_DENY | bookie → bettor | Approval result |
| SYNC_REQ       | bettor → bookie  | "Send me current state" (on login, on join, on reconnect) with last known `rev` |
| SYNC           | bookie → bettor  | Markets + that bettor's bets + balance (chunked) |
| MARKET         | bookie → all     | New/updated/locked/settled market |
| BET_PLACE      | bettor → bookie  | marketId, selectionId, stake, odds the bettor saw; or `legs` (parlay, §3a) instead of the three |
| BET_ACK / BET_REJECT | bookie → bettor | Accepted (with final odds) or rejected with reason |
| BALANCE        | bookie → bettor  | Balance changed (settlement or payment) |
| PING / PONG    | either           | Presence, so the bettor UI knows if the book is online |

Rules:
- Reject BET_PLACE if the market is not open, past `closesAt`, the bettor isn't active, the
  stake is ≤ 0 or breaks the stake limits (§3, reason `bad_stake`), it breaks the credit limit, or the odds the bettor saw differ from current odds
  (return current odds so the UI can re-confirm).
- **Games that have started or finished are closed to betting and hidden from bettors.**
  `closesAt` is the game's start. From that moment (and whenever a market is locked, settled or
  voided) the bookie rejects BET_PLACE with `market_closed`, and the bettor's Lines view does not
  list the market. A market past `closesAt` can never be reopened or have its close time extended;
  only Settle and Void remain. Bettors keep only the closed markets their own bets belong to
  (for My Bets). The bookie may still Lock a market early, and Unlock it again before `closesAt`.
- Bets can only be placed while the bookie is online (Place Bet disabled when no recent PONG).
- **SYNC size:** the bettor's balance is absolute, so old history is not needed for correctness.
  A SYNC carries the bettor's open bets, their settled bets from the last 14 days, and the
  markets those bets (and parlay legs) refer to, plus all open markets. Older settled bets drop out of My Bets.
  Measured size: 10 settled 3-leg parlays is about 11.5 KB (roughly 17 s at the throttle rate); if that
  hurts in play, cap the settled bets per SYNC or send settlement deltas instead.
- **Trust model:** friends only. Clients can be modified. The bettor pins the first sender whose
  JOIN_OK names themself as the owner; after that, only that sender's bookie messages count.
  A third party who answers a pending join request before the real bookie could still be
  pinned. There is no shared secret in v1; if that matters later, derive a key from the join code.
- Messages over 255 bytes must be chunked; sends must be throttled. Use AceComm-3.0 +
  AceSerializer-3.0 (or LibSerialize + LibDeflate) rather than hand-rolling, vendored into
  `Libs/`.
- Addon messaging inside instances may be restricted under the Midnight/Forever API. Design for
  town/open world; fail gracefully (queue or show "book unreachable").

---

### Transports (v0.8.0)

**The limit that shapes everything:** the game lets each addon prefix send about ONE message a second once
its burst of 10 is spent, counted over all paths together (wiki: `C_ChatInfo.SendAddonMessage`).
ChatThrottleLib (v32, bundled) retries a message the game answers with `AddonMessageThrottle`, so
over-sending shows up as lag, not as lost messages. Every design choice below follows from needing few
messages.

- **Paths.** The guild is the main path when the character has one. The channel is added only for a peer
  not proven reachable by guild (proof: heard on the guild in the last 10 minutes, which only a guild
  member can do), for a message to someone never heard, and always for handshakes and presence
  (`BOTH_WAYS` in Comm.lua: join, lobby, sync request, ping/pong) and for resends (`both` argument of
  `Comm.Send`). A receiver acts on the first copy (`m` dedupe, below). History: v0.8.0 sent everything twice
  (blackjack lagged several seconds per move), v0.8.3 trimmed by guessing which path worked (stranded a
  player), v0.8.7 went back to twice; this is the evidence-based version.
- **Fewer messages.** The host combines table-wide state broadcasts that fall within 0.6 s into one
  (`queueState`), skips the heartbeat broadcast when one just went out, and resends back off
  (4 s, then 8 s more) instead of piling onto a congested limit.
- **Background chatter (v0.8.9, from the first real session's record).** About 80% of what a host queued
  was not play: lobby listings (every 15 s, plus one per "who is hosting?" ask, and a window re-asks every 6 s),
  presence pings sent both ways, and a full state broadcast every 15 s for every table with a seated player,
  including leftover test tables. Now: listings every 30 s and answered at most every 10 s, PING/PONG follow the
  normal path rule, and heartbeats are 15 s for a table with recent activity, 40 s otherwise (the player window
  warns after 45 s of silence, and a silent host is asked for a sync only after 60 s, then every 15 s). The
  host's table-wide state also settles a player's waiting wager and gives them their chips
  (`CasinoClient.ReconcileFromState`), so a confirmation stuck in the queue no longer causes resends.
  The record (`SteveBookDB.netLog`) counts echoes and duplicates instead of logging each, logs how long each
  message waited before it left (`SLOW ...`), and shows the reason on a rejection.
- **Seeing refusals.** Short messages go straight to ChatThrottleLib so the game's own result code
  survives (AceComm's callback wrapper drops it). Every result is counted per path; a refusal is
  logged but **not printed to chat** (players found it noise; a message that cannot be sent because
  its channel never came up is the same: logged only), `ChannelThrottle`/`GeneralError` are sent
  again, and `/book net` shows "accepted / refused (codes)" per path.
- **Test.** `tests/test_twoclients.lua` runs a host and two friends as separate addon instances, passes
  their real wire messages between them and, with the fake game enforcing the 10 + 1/s limit, asserts how
  many messages a round uses and how long seating, bets, the deal and a move take.

- **Hidden channel** (`SBN` + code, see `Protocol.ChannelName`): reaches any player, but a join can fail
  silently. In Forever a channel can hold a slot and be listed as disabled by `GetChannelList`
  (every send then fails with `InvalidChannel`); `Comm` treats such a channel as not joined, leaves it
  after a few seconds and joins again. Names without the `N` (up to v0.7.4) stayed stuck on some
  characters, so the name changed; `Protocol.LegacyChannelName` is the old one and is left when found.
- **GUILD addon messages**: no joining, only guild members. On by default when the character is in a
  guild; `/book guild` turns it off (`SteveBookDB.noGuild`).
- **Dedupe**: the envelope has an optional `m` (session tag + counter). A receiver remembers
  `sender:m` for 120 s and drops the second copy. Messages without `m` (older clients) always deliver.
- **Health**: `/book net` lists each channel (working, DISABLED, NOT JOINED), the guild state and when
  anything was last heard on each path. `Comm.Health(code, who)` returns (ok, one line) for a window
  that is waiting on someone ("Not connected ...", "Connected, but X has not been heard yet",
  "X was heard 12 s ago (via guild)").

---

## 6. UI

Slash command `/book` opens the window; minimap button optional (LibDBIcon).

**Bookie window** (after picking a book) — tabs:
- **Markets**: a table (Game, Market, two inline odds boxes, Closes, Status, At risk, actions) plus
  the Import panel on its right (paste box, live summary, Import N / Clear). Odds boxes save on
  Enter or click-away and only affect new bets. Toolbar: "New market", "Lock all", and open stakes
  (with the part that sits in parlays). Started games offer only Settle (winner prompt with Void).
  "At risk" counts single-bet stakes only; parlays appear in the toolbar total and the Bets tab.
- **Bets**: filterable list of all bets (by market, bettor, status). A parlay shows a headline
  plus one line per leg with its own status; Void voids the whole parlay.
- **Members**: pending requests (approve/deny), active members, credit limits, remove.
- **Ledger**: balance per bettor (who owes whom), record payment, payment history.
- **Import**: the same panel with a line-by-line preview (NEW / UPDATE old->new / SKIP / ERROR).
- Header shows book name and join code (click to copy).

**Bettor window**:
- **Join** screen: enter join code → "Request sent, waiting for approval".
- Book picker if in multiple books.
- **Lines**: an odds board. Sport chips (NBA / NFL / All); a header row Game / Spread / Total /
  Moneyline; one block per game with two rows (away, home) of clickable odds cells; started games
  are hidden. A slip panel on the right switches between **Single** and **Parlay (n)**: stake,
  to-win, Place Bet / Place Parlay. Shows book online/offline.
- **My Bets**: open and settled (last 14 days), with results; parlays list each leg and its status.
- **Balance**: current balance with the book and recent changes.

Chat output only for notable events (bet accepted/rejected, market settled, you were approved).

---

## 7. Import string (for the future off-WoW line-pulling script)

Addons can't read files or reach the internet at runtime, so an external script will print a
text block the bookie pastes into the Import tab. Format, one market per line, `|`-separated:

```
ML|NFL|PHI @ DAL|2026-11-26T16:30-05:00|PHI:-150|DAL:+130
SPREAD|NFL|PHI @ DAL|2026-11-26T16:30-05:00|-3.5|PHI:-110|DAL:-110
TOTAL|NFL|PHI @ DAL|2026-11-26T16:30-05:00|47.5|Over:-110|Under:-110
```

- Spread line applies to the first selection (the other side is the opposite).
- Lines starting with `#` are comments. Invalid lines are reported, not imported.
- Close times need a UTC offset or `Z`. Names cannot contain `|` (it is a WoW text escape).
- **Importing again updates lines.** A line is matched to an existing market of the same type,
  event and close time (sides matched by label). If exactly one spread (or total) exists for that
  game, its line and odds are updated in place; if several exist (deliberate alternate lines) the
  line is part of the match and an unmatched line becomes a new market. Moneylines match on
  type, event and time. A matching **open** market with different odds is updated (existing bets
  keep their locked line and odds, and bettors get the new market); identical lines are skipped as
  duplicates; locked, settled, void or started markets are never touched. Games that have already
  started are skipped, not errors. Same game but different side names is an error (not guessed).
  The preview reports new / updated / skipped (started or closed) / duplicate / errors.
- **Results (settling from a paste).** A `FINAL` line gives a game's final score and settles every
  market of that game that is still waiting, in one go:
  ```
  FINAL|NBA|LAL @ BOS|2026-11-26T19:30-05:00|LAL:104|BOS:109
  FINAL|NBA|LAL @ BOS|LAL:104|BOS:109          (close time optional)
  ```
  Moneyline: higher score wins, a tie is a push. Spread: the line belongs to the first-listed side of
  that market, as everywhere else (LAL +5.5 covers a loss of 5 or less); landing exactly on the line is
  a push. Total: Over/Under against the sum of both scores; exactly on the line is a push. Alternate
  lines settle too. Sides are matched by name (an ML or spread whose sides do not match the score's
  names makes the whole line an error, nothing guessed). Without a close time the game must be posted
  once; two games of the same name at different times need the time. Never touched: markets already
  settled or void (correct those by hand with Re-settle), and a game that has not started yet. A FINAL
  line for a game that is not in the book is skipped, so a script can paste a whole slate. Pasting
  the same results twice settles nothing the second time. Market lines and FINAL lines can share
  one paste. A confirmed paste sends one MARKET broadcast per settled market and one SYNC per affected
  bettor (not per market), because the game limits a client to about one message a second.
  `python3 tools/nba_lines.py --results` prints FINAL lines for finished NBA games (ESPN).
- **Export, then settle (wowbook).** The **Export games** button on the Import panel writes the games
  still waiting for a result (a market locked, or open with its game under way) as ordinary import
  lines, in UTC (`2026-11-27T00:30Z`), selected in the paste box for Ctrl+C. Pasting that into the
  wowbook site's "Settle my book" mode returns one FINAL line per game ESPN has finished, written with
  the export's own names and times so the addon finds the markets exactly; games not finished or not
  found come back as `#` notes (ignored by the importer). The site matches only on an exact game name
  (abbreviation, full name or nickname) at the same start time and never guesses. Paste the answer
  into the same panel and press Settle. In an edit box a `|` is written `||`; the importer and the
  site read either form.
- **Soccer (Premier League, `EPL`).** The wowbook site offers `EPL` (ESPN `soccer/eng.1`). Markets have two
  sides, so soccer's three-way moneyline (home / draw / away) is **not** posted: only the spread (usually ±0.5, 1.5)
  and total (2.5, 3.5) are, and `FINAL` lines settle them from the goals. A real three-way market would need a
  third selection in the model, protocol, slip and UI.
- Optionally wrap the whole block with a `GB1:` prefix + base64 later, if pasting raw text proves
  fragile. Not supported yet: such a block is reported as unsupported.

---

## 8. Not in v1 (notes for later)

- **Parlays** moved into v1: see §3a.
- Off-WoW line-pulling script (outputs the §7 format).
- Automatic settle-up detection from trades.
- Live in-game notifications when a line moves.
- Teasers, props, futures.

---

## 9. Milestones

1. Skeleton: .toc, SavedVariables, `/book`, book create/pick, join code generation.
2. Odds/payout module + plain-Lua unit tests.
3. Comms layer: hidden channel, AceComm, JOIN/SYNC/PING. Test with two accounts or a friend.
4. Bookie Markets tab + MARKET broadcast; bettor Lines view.
5. Bet slip, BET_PLACE/ACK/REJECT, My Bets.
6. Settlement, ledger, balances, payments.
7. Import tab.
8. Polish, README, GitHub release for WowUp.

---

## 10. Practical notes

- Gold never moves automatically; the addon is a ledger.
- Keep stakes modest: Forever runs aggressive anti-RMT monitoring ("Temporary Economy Holds"),
  and large unexplained gold flows between characters could draw attention.
- If a friend stiffs the book, Blizzard won't recover it. Credit limits exist for a reason.

---

## 11. Casino tables

A second feature next to the sportsbook, opened with `/casino` (or the Casino button in the bettor
window). One player **hosts** a table of a game; friends **join** with its code and sit at the same
table. Roulette and blackjack are in; each game is an engine behind the same table, chips and
messages.

- **Separate balance.** A table has its own chips, in copper, and they are not the sportsbook
  balance. Joining gives no chips: the host lets a player in, then adds chips (for example after
  the player pays them in gold by trade). Chips are only a record; no gold moves through the addon.
  A bet takes its amount out of the chips at once (it sits on the table) and a win pays back the
  stake plus winnings. The host can add or take chips at any time, remove a player (open bets are
  returned) or close the table (open bets are returned; chips stay on the books for the host to pay
  out). The host sees each player's chips, what they were given (`bought`) and the result.
- **Finding a table.** Everyone with the casino open sits in one shared hidden **lobby** channel
  (`Protocol.LOBBY_CODE`). Hosts announce their open tables there (`LOBBY_TABLE`: code, game, name,
  host, seats, status, bet limits, wheel) when they create or change a table and every 15 s;
  a player's list asks with `LOBBY_ASK`. A listing counts only when announced by the host it names,
  disappears 100 s after the last announcement, and is removed at once when the table closes. The
  player picks a table from the list and clicks Join; a code can still be typed for a table that
  is not listed.
  Once a player has opened the casino or the book list they stay in the lobby channel at every login
  (`SteveBookDB.lobbyJoined`), so the list is usually already filled when they look. While the list
  is on screen it asks again every 6 s for a minute, and it says whether the lobby is connected and
  when a host was last heard, so an empty list can be told apart from a broken connection.
- **Guidance.** The windows say what to do next, and the control to press glows (a pulsing gold rim;
  `UI.IsGlowing` in tests): the host sees it on "Let in with chips" when someone waits, on "+" for a
  seated player with no chips, and on Spin/Deal once players have bet; players see it on "Place
  bets"/"Place bet" when it is time to bet and on Hit and Stand on their turn.
- **Codes and channels.** A table code looks like `RLT-K7Q2` or `BJK-K7Q2` (prefix per game). It maps to a hidden
  channel exactly like a book code, so the same `Comm` carries it. A table is hosted by the
  character that created it (`SteveBookDB.casino.tables`); players keep a cache
  (`SteveBookDB.casinoCache`). A host cannot sit at their own table (except with `/book loopback`).
- **Authority.** The host's client runs every round and draws the numbers; players only ask
  (`TBL_JOIN`, `TBL_BET`, ...). Messages are in `Protocol.lua`. Public state (seats and chips,
  limits, round, history) is broadcast as `TBL_STATE`; a player's own bets as `TBL_PLAYER`;
  results as `TBL_RESULT`. Everything addressed to one player uses the `to` field (see §5), so
  other clients can read it on the wire. Roulette has no hidden information, which is why it was
  chosen first.
- **Roulette window.** Picks go onto a bet slip (up to 7 at once, a stake for each); one click places them
  all, after the window checks the limits and the chips so a slip that cannot be covered places
  nothing. "Same as last round" reloads the previous round's bets. Blackjack shows the dealer and
  one row per seat (cards, total, bet), your decision buttons with the turn timer, the bet panel and
  a log of recent rounds.
- **Rounds (roulette).** Betting is open from the moment the table opens. The host presses
  **Spin**: betting stops, the wheel "turns" for 3 seconds, the host's client draws the pocket,
  everyone is paid, the result is broadcast and the next round opens. A bet names the round it is
  for; a stale round is refused. A host who reloads mid-spin gets the bets returned.
- **Bets** (`Roulette.lua`): straight (35:1), split (17:1), street (11:1), corner (8:1), six line
  (5:1), dozens and columns (2:1), red, black, odd, even, 1-18, 19-36 (1:1). A zero loses every
  outside bet. Bets are whole silver between the table's minimum and maximum (default 1s to 1g,
  the host may set up to 10g).
- **Wheel.** The host picks single zero (house edge 2.7%), double zero (5.3%) or no zero (a fair
  wheel for a friendly table).
- **Leaving, coming back, closing windows.** A player can **leave** and later **ask to rejoin**: their
  chips stay on the host's books, the host sees the request as "back" and lets them back in with
  their chips as they were (no new chips). A player the host **removed** cannot ask again (the host
  can still admit them by hand). Seats are limited (`Casino.MAX_SEATS`: roulette 12, blackjack 5); a
  full table keeps requests waiting. **Closing a window never leaves the table or stops anything**:
  tables, rounds, timers and the player's seat live in the addon, not in the window, and they are
  saved, so a /reload or relog keeps them (a host who reloads mid-round gets the round cancelled and
  the bets returned). A player who closes the blackjack window during their turn is still stood after
  30 s, so the addon says it in chat ("It's your turn in blackjack at ...") and when betting reopens
  ("Betting is open in ..."); no alert while the window is open. The host's client sends a heartbeat
  (the table state) every 15 s; a player's window warns "No word from the host" after 45 s of silence,
  and a bet the host never answers is reported after 20 s with the chips untouched.
- **Roulette host view.** Last spin as a coloured block with its colour, parity and dozen, the last
  twelve pockets as coloured chips, what the house risks this round (`Casino.Exposure`: the worst and
  best pocket given everyone's bets), and each player's bets.
- **Blackjack** (`Blackjack.lua` cards and payouts, `BlackjackTable.lua` the engine). Six decks held
  on the host; the dealer's hole card is never sent until it turns over, and every player card is
  face up, so there is no hidden information on the wire. Betting: one wager per round, taken back
  to change it. The host presses **Deal**; players act in seat order (who sat first): **hit, stand,
  double** (any two cards, also after a split) and **split** (a pair, or any two ten-value cards,
  once; split aces get one card each). A player who does nothing for 30 s is stood; the host can
  **Skip** a player. Blackjack pays 3:2, wins 1:1, a tie returns the bet, the dealer stands on every
  17 and peeks for blackjack (a dealer blackjack ends the round at once, a player blackjack pushes).
  After the dealer plays, the finished round stays on the table for 5 seconds (the dealer's cards and each seat's WIN / PUSH / LOSE / BUST on show, no betting, a countdown); then the next round opens and the window asks the players for a new bet.
  No insurance and no surrender. Players who sat out a round simply are not dealt in. A fresh
  shoe is shuffled when fewer than 60 cards remain. Every wager, double and split is a stack in the
  player's `bets` list, so kicking, leaving, closing or a reload returns exactly what is on the table.
- **Safety nets (v0.8.6):** bets the host has not answered are resent with the same `ref` (both engines
  already ignore a repeated ref) every 2 s up to 4 times; a seated player who never received the table,
  or has not heard the host for 40 s, sends `TBL_SYNC_REQ` every 3 s; the player window says "Sending
  your bet to the host..." until a bet is confirmed instead of claiming it is in.
- **Reliable decisions (v0.8.6):** a blackjack decision (`TBL_ACT`) carries a unique `ref`. The host
  remembers each player's last one (`member.lastAct`) and a repeat only restates the table (`TBL_PLAYER`
  + `TBL_STATE`), so a resend never acts twice. The client keeps the decision pending
  (`tc.actPending`, cleared when the table's `rev` moves past the one it was sent against or the host
  rejects it), greys Hit/Stand/Double/Split meanwhile, resends every 2 s up to 4 times, then tells the
  player. Before this a lost message did nothing and a second click took a second card.
- **Mini view (v0.8.4):** both blackjack windows have a Mini/Full button, saved in
  `SteveBookDB.casinoMini = { host, bj }`. Host mini: dealer cards, status lines, the "what next" strip
  and Deal (Skip, players, limits, Close table are hidden). Player mini: dealer cards, the player's own
  hand only, the decision buttons and a one-line bet strip (log, other seats and Leave are hidden). The
  player's mini only applies while seated, so "Ask to rejoin" is never hidden. Roulette has no mini view.
- **Automatic rounds:** a host switch on both games (`Auto: off / ON` in the host window, saved
  on the table as `t.auto`). With it on, `Casino.AUTO_SECONDS` (20) after the **first bet** of a round the
  host's client locks the bets and deals or spins as if the host had pressed the button. Later bets do not
  move the deadline; if every bet is taken back (or the bettors leave or are removed) the countdown is
  dropped and the next bet starts a new one; switching on with bets already down starts it at once; a
  manual Spin/Deal cancels it. The pure rules are `Casino.AutoTick` (returns `armed`, `cleared`, `start`
  or nil) and `Casino.SetAuto`; `CasinoNet.AutoCheck` runs after every player message and from a 1 s
  ticker, so a reload loses nothing (`Casino.Recover` clears `autoAt` and the countdown restarts when the
  bets are seen). The countdown is public: `TBL_STATE` carries `auto` and `autoAt` (server time; older
  clients ignore both and just see the round start), and the windows show "Bets lock in N s" and, in
  blackjack, "Dealing in N s". After the spin or deal the existing flow already continues by itself
  (roulette reopens after its 3 s turn; blackjack stands idle players after 30 s and reopens betting
  5 s after the results), so with this on the host never has to press anything.
- **Play against the house (§11a):** see below.
- **Not in v1:** the host playing at their own table,
  commit-and-reveal proof of fairness (players trust the host's client, as they trust the bookie's),
  insurance and surrender, re-splitting.


---

## 11a. Play against the house

A bookie can open a **house**: friends play roulette or blackjack alone against the bookie's bank at any time, even
while the bookie is offline. (`House.lua` is the pure logic; the glue is the "house" section of `CasinoNet.lua`.)

- **Only Steve runs a house.** `House.BOOKIES` (first word of the character name) lists who may. Anyone else's client
  refuses to open or announce a house (`SetHouse`, `SetHouseLimits`, `AnnounceHouse`), hides **My house**, and takes no
  `HOUSE_REPORT`s; every client ignores a `LOBBY_HOUSE` from, and refuses to play at, anyone not listed. At load
  `House.Purge` deletes houses left by versions that let anyone open one (records, tables, cache entries, the rocket's
  host). A house table's **Remove** stays disabled for a real house: its totals overwrite the player's record each round.

- **Where the game runs.** On the PLAYER's client. "Play vs <bookie>" creates a one-seat table there (`t.house` = the
  bookie's name, `maxSeats = 1`) that the player's own character both hosts and sits at (as the member `Loopback`,
  see `Comm.LoopbackActive`). `Comm.IsLocal(code)` makes `Comm.Send` hand every message of such a table straight to
  the same client's handlers: nothing goes on the wire, no channel is joined (`joinAll` skips house tables), the table
  is never announced in the lobby, and it has no heartbeat. All the existing engines, messages and windows are reused.
  Because the host side is the player's own client this is **trust-based**: a modified client could report false results.
  The bookie's client only rejects totals that cannot be true (`House.Plausible`: whole numbers, no loss beyond the amount
  wagered, no win beyond 49:1). Bet limits are enforced by the player's client.
- **Rounds.** Blackjack: `t.auto = true` with `t.autoSeconds = 0`, so `Casino.AutoTick` returns `start` as soon as a wager
  is in (the hand is dealt at once). Roulette: the player's own **Spin** button (`CasinoNet.HouseSpin`, once a bet is on
  the table). The roulette wheel has a single zero. After a roulette round betting reopens as usual. **Blackjack has no pause at a house**: the finished hand
  stays on the table (status `results`, no timer) and the player's next wager, which `Client.CanBet` allows then, first opens the
  next round (`CasinoNet.NextBlackjackRound`, from `onPlayerMessage`) and is dealt at once; the chips are topped up as soon as the
  hand is paid (`House.Refill` accepts `results`). An ordinary table keeps its `BlackjackTable.RESULTS_SECONDS` (5 s) pause.
- **Chips are credit.** Before each round (`House.Refill`) the player's chips are topped up to `House.FLOAT_BETS` (5) maximum
  bets, whole silver, by the bookie's credit (`bought` grows with it), so the result is always chips minus credit and cannot
  drift. There is no maximum loss: players may keep losing.
- **What the bookie announces.** `LOBBY_HOUSE { on, minBet, maxBet }` in the lobby channel (every 30 s while the house is
  open, once when it is switched off or its limits change, and as an answer to `LOBBY_ASK`). A player's client remembers it
  (`SteveBookDB.houses[bookie]`, with limits and when it was last heard), so the house stays playable offline; the bookie must
  have been online once. A table in play follows new limits. A closed house (`on = false`) takes no new games.
- **Reporting.** `SteveBookDB.houses[bookie].games[game] = { rounds, wagered, net }` counts the player's results (`net` is read
  from the chips). `HOUSE_REPORT { rounds, wagered, net, games }` carries the **totals** (not rounds): the latest replaces the
  earlier ones, so a lost, repeated or reordered report does no harm. It is addressed to the bookie (`to`) in the lobby channel
  and goes by guild and channel. It is sent about 3 s after a round if the bookie announced in the last 100 s, and when the
  bookie's announcement is heard while results are unacknowledged (and once per session, to hear what was settled); never more than
  every 30 s. A bookie who is offline is not pinged. The bookie answers with `HOUSE_ACK { rounds, paid }`, also on repeats.
- **The bookie's books** (`SteveBookDB.houseBook = { enabled, minBet, maxBet, players = { [name] = { rounds, wagered, net, games,
  paid, at } } }`). `net` is from the player's side. Owed = `net - paid`: positive, the bookie owes the player; negative, the player
  owes the bookie. The House window (`/casino house`) lists players with rounds, wagered, the house's result and the balance, and
  **Settle** (two clicks) sets `paid = net` and tells the player (`HOUSE_ACK`). Gold moves by trade, as everywhere.
- **Not in v1:** partial settlements, replay-verified rounds (the seed and actions are not kept), a per-player credit limit.

---

## 11b. Death Roll (roll under; internal id `dice`)

A solo game for a house (§11a): `Dice.lua` is the rules and the engine (`Casino.Engines.dice`; `Casino.GAMES.dice` is
`houseOnly`, so it cannot be hosted as a table or joined, and it appears in the casino window only as the **Play vs <bookie>**
button).

- **The bet.** The player picks a target (2 to 95) and a stake (whole silver between the house's limits). The die has 100 sides, like
  `/roll`: the bet wins when the roll is the target **or lower**. A win returns `floor(stake * (100 - 2) / target)` copper, stake
  included (`Dice.Payout`): the house keeps 2% at every target, a lower target is less likely and pays more (49 pays 2.00x, 10 pays
  9.80x, 2 pays 49x). A bet is `{ kind = "roll", amount, pick = target }`; one per roll (`pick` carries the target so that
  `TBL_PLAYER` and the result list it).
- **The round.** A house table is automatic with no delay (`t.auto`, `t.autoSeconds = 0`): the moment the bet is in the dice roll
  (`CasinoNet.Roll`, status `rolling` for `Dice.ROLL_SECONDS` = 1.2 s), then the number is drawn, the bet is paid and betting reopens.
  `TBL_RESULT.number` is the roll. The result also counts in the house report (`games.dice`). A reload mid-roll returns the stake.
- **Exposure.** The most one roll can cost the bookie is `49 * maximum bet` (target 2), so keep the house's maximum bet modest;
  `House.MAX_WIN_RATIO` (49) is the highest net-to-wagered ratio the bookie's client accepts in a report.
- **Window.** Target box with - / + and quick targets (10, 25, 50, 75, 90), stake box with quick stakes, a line with the chance and
  multiplier of the bet in the boxes, a **Roll** button (glows when ready), the last roll with WIN / LOSE, and the player's last rolls.

---

## 11c. The rocket

A shared game for a house (§11a): one rocket launches, climbs and explodes, over and over, for everyone at the house, whether
or not the bookie is online. Players bet before the launch and **bail** while it climbs; a player who has not bailed when it
explodes loses the stake. `Rocket.lua` is the pure maths, `RocketNet.lua` the glue, `UI/Rocket.lua` the window. Like dice
(`Casino.GAMES.rocket` is `houseOnly` and `noTable`) it is only a house button in the casino window.

- **Everyone sees the same rocket, with no host.** The rocket is a pure function of a **seed** and the **server clock**. The seed
  is the bookie's (`SteveBookDB.houseBook.seed`, made when the house is first announced and sent in `LOBBY_HOUSE.seed`; players
  keep it in `SteveBookDB.houses[bookie].seed`). So every client that knows the seed works out the same rocket at the same moment,
  continuously, with no messages during a round and nothing the bookie has to run. `RocketNet.Now()` turns the whole-second
  `GetServerTime()` into a fraction of a second (the offset from `GetTime()` is the largest value seen), so two clients agree to
  well under a second.
- **The schedule.** Time is cut into eras of 30 minutes (`Rocket.ERA`). In an era the rounds follow one another: a 10 s betting
  window (`Rocket.PAUSE`, which is also the pause after an explosion), the flight, the explosion, the next window. A round that
  would not be over before the era ends is not flown (the end of an era is idle: about 86 rounds fit). Round ids are
  `era * 1000 + k`. The multiplier is `e^(0.08 * t)` (2x after 8.7 s, 10x after 29 s, 50x after 49 s).
- **The crash point.** From a hash of the seed and the round id (`Rocket.Crash100`, exact integer maths so it is the same in
  every Lua): it reaches x with probability `0.98 / x` (so about 3% explode at once at 1.00x, and bailing anywhere returns about
  98% on average), and never passes 50.00x. Multipliers are integers in hundredths ("m100", 250 = 2.50x). A bail at m100 wins
  `floor(stake * m100 / 100)` (stake included) and only counts below the crash point.
- **A bet** is one per launch, in the betting window, whole silver within the house's limits, with an optional **auto bail** (a
  multiplier to bail at by itself). It lives in `SteveBookDB.rocket.bet` and survives a reload: the bet is settled when the round
  is over (`Rocket.Settle`); a player who is away without having bailed loses the stake, but an auto-bail order still works. There
  are no chips: the player's result is added to the house report (`games.rocket`, via `House.RecordPlain`) and goes to the bookie
  like the other games.
- **Seeing the others** (`ROCKET_BET {house, id, amount}`, `ROCKET_BAIL {house, id, m100}`, in the lobby channel, sent when a
  player bets and when they bail). They only decorate the board: every client checks a bail claim against the crash point it can
  compute (a claim at or past it is not believed), accepts only rounds that are recent, the first message of a player per round,
  stakes within the limits, and at most 12 players a round. The window shows **This round** (who bet, who has bailed and where) and
  **Last round** (the crash point, who bailed where and who crashed, with what they won or lost), plus a strip of the past 5 rounds under the sky (where each exploded and how long ago; `State().past` holds 12).
- **Trust.** Every client can compute the crash point of a round in advance, so a modified client could always bail just in time.
  This is the price of a rocket that needs no host; the other players' bails are public, which makes a perfect record visible. The
  bookie's client only rejects totals that cannot be true (`House.Plausible`).
- **Exposure.** A winning bail can pay up to 49.99x the stake, so the most one bet can cost the bookie is about 49x the house's
  maximum bet.

---

## 11d. Plinko

A solo game for a house (§11a), built like Death Roll: `Plinko.lua` is the rules and the engine (`Casino.Engines.plinko`;
`Casino.GAMES.plinko` is `houseOnly`, code prefix `PLK`, one seat), `CasinoNet.PlinkoBet` places the bet, `UI/Plinko.lua` is the
window. It appears in the casino window only as the **Play vs <bookie>** button and shares the dice round machinery
(`CasinoNet.Roll`/`finishRoll`, status `rolling`, `t.auto` with `t.autoSeconds = 0`).

- **The board.** 12 rows of pegs (`Plinko.ROWS`), so 13 slots (`Plinko.SLOTS`, numbered 1..13 from the left; slot = rights + 1).
  At every peg the ball goes left or right with equal chance, so slot s has chance `C(12, s - 1) / 4096` (`Plinko.Chance`); the
  middle slot is 924/4096, an edge slot 1/4096.
- **The bet** is `{ kind = "drop", amount, pick = risk }`, risk 1 low, 2 medium, 3 high; whole silver within the house's limits, one
  per drop. Risk only changes what the slots pay (`Plinko.PAYS`, hundredths of the stake, stake included, listed from the middle
  slot out): low 0.45x ... 10x, medium 0.25x ... 33x, high 0.15x ... 49x. Every table returns 97.85-97.94% of the stake over the long
  run (`Plinko.ReturnToPlayer`; a test keeps it between 97% and 98%), so the house keeps about 2% like Death Roll, and no slot pays
  more than 49x, the cap of `House.MAX_WIN_RATIO`, so the bookie's exposure is 49x the house's maximum bet.
- **The drop.** The slot is drawn the moment the bet is in (`Plinko.Finish`: 12 calls of `math.random(2)`), the bet is paid and
  betting reopens at once, `TBL_RESULT.number` is the slot, and the result counts in the house report (`games.plinko`). The window
  then plays a short picture of a ball falling (about 2 s) along `Plinko.Path(slot, round)`, a fall that depends only on the slot
  and the round number and has exactly `slot - 1` rights; it holds the payout back from the chips line until the ball lands, and
  does not allow a new drop meanwhile. There is no chat line (it would give the result away). A reload mid-drop returns the bet.
- **Window.** The board (pegs, the slots with their pays for the chosen risk, the ball), a Risk row (Low / Medium / High) with a line
  on what it means, the last drop (multiplier and win or loss), a stake box with quick stakes, **Drop the ball** (glows when ready),
  and the player's last drops. The client keeps them in `tc.drops`.

---

## 12. Settings

`Settings.lua` (pure) holds the addon's own settings in `SteveBookDB.settings = { [key] = boolean }`; a key never set has its
default, and everything is **off by default**. The window is `UI/Settings.lua`: `/book settings` (or `/book options`) or the
**Settings** button in the bet window; each setting is a row with an On / Off button.

- **Open on a flight path** (`openBookOnTaxi`: the sportsbook, `openCasinoOnTaxi`: the casino). `Taxi.lua` asks
  `UnitOnTaxi("player")` once a second (a ticker, `Taxi.Check`) and acts only when the answer turns from no to yes, so a window the
  player closes in flight stays closed, turning a setting on mid-flight opens nothing, and landing does nothing. With both on, both
  open. A client without `UnitOnTaxi` does nothing. Not verified in WoW: Forever: check with `/dump UnitOnTaxi("player")` while on a
  flight path (it should print `true`).

