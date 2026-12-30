# ValSynth

A crafting addon for [Ashita v4](https://www.ashitaxi.com/): recipe lookup, attended repeat crafting, a craft queue,
profit and skill-up planning, and per-recipe statistics. Written for the Valhalla server.

**Use it only while you are at the keyboard watching.** It sends game packets (synths, and auction bids and listings
when you confirm them), so check your server's rules before you use it.

## Features

- **Recipe browser** with search by name or ingredient, craft and level filters, favorites, item icons and NQ / HQ1-3
  results.
- **Attended crafting** that stops if you move, zone, get a tell or GM message, fill your inventory or run out.
- **Chain synths** (make the parts, then the item) and a **craft queue** with one combined shopping list.
- **Odds, Calendar, day, moon and facing**, anti-HQ rings and skill gear swapping, food and Kupo Masque upkeep.
- **Skill-up planner** and a **Profit** tab: what to craft to make money, from auction stock and sale history.
- **Statistics** for every synth, with estimated gil used and made.

## Download

Get `ValSynth-vX.Y.Z.zip` from the [latest release](https://github.com/sarthax/ValSynth/releases/latest) and follow
`HOW-TO-USE.txt` inside it.

## Feedback and bug reports

Open an [issue](https://github.com/sarthax/ValSynth/issues). Include the ValSynth version, what you did, what you
expected, what happened, and any chat or log lines. Remove character names or anything else you would rather not share.

Auction house selling and the category scan have not yet been confirmed on a live server. Reports on those are
especially welcome.

## Requirements

- Ashita v4.
- Optional: the **Bellhop** plugin (fetch materials from other bags) and **AuctionHistoryBridge** (auction sale
  history). Neither is included.

## Install

Copy `addons/valsynth` into your Ashita `addons` folder, then in game:

    /addon load valsynth

## Use

| Command | Does |
|---|---|
| `/vs` | Show or hide the window |
| `/vs craft <result name or #id> [count]` | Craft that recipe |
| `/vs chain <name or #id> [count]` | Craft the parts first, then this |
| `/vs last [count]` | Repeat your last synth |
| `/vs stop` | Stop |
| `/vs day any\|hq\|safe\|<day name>` | Which day to craft on |
| `/vs moon any\|hq\|safe [percent]` | Which moon |
| `/vs face any\|best\|<n, ne, e, se, s, sw, w, nw>` | Which way to face |
| `/vs rings on\|off` | Wear anti-HQ rings while crafting |
| `/vs rings restore on\|off` | Put your own gear back when crafting stops |
| `/vs gear on\|off` | Wear your best skill gear while crafting |
| `/vs price <item name> <gil>` | Your own price for an item (buying and selling); 0 removes it |
| `/vs check` | Say whether the packet check byte matches your client |
| `/vs icons [item id]` | Say how far loading an item icon gets |
| `/vs reload` | Reload the recipe and price files |

Before the first automatic craft, start one synth from the game menu. ValSynth compares the check byte
it would have sent with the one your client sent, and refuses to craft if they differ.

Crafting stops when the count is reached, you move, change zones, get a tell or a GM message, your inventory
is full, materials run out, the server refuses a synth, or no result arrives. It never resends blind.
Use it only while you are at the keyboard watching.

## Window

The recipe list has one row per recipe, with columns for the NQ, HQ1, HQ2 and HQ3 results, so a search for an HQ item
shows where it comes from; matching names are coloured. Point at a row for the full names and ingredients, and drag
the window or a column edge to make room. **(D)** marks a desynth.

Item icons come from your own client's item data. **Add favorite** marks a recipe; favorites are listed
first and **Favorites only** shows just those. **Hide desynths** is on by default, and also applies to
`/vs craft <name>`.

A recipe's page has **BG Wiki**, **FFXIclopedia** and **Valhalla DB** buttons, and each material has **wiki**
and **db** buttons (the database page lists where an item comes from). They open your web browser; the addon
itself fetches nothing. Recipes ValSynth learned itself have no Valhalla DB recipe page.

Under the list, the picked recipe shows materials and results on the left and the count, buttons and settings on the
right. **Timing** and **Gear** are one-line summaries that open when clicked. **make** beside a crafted ingredient
jumps to its recipe, with a **Back to** button.

While anything is crafting, a status line above the tabs says what and how far, with a **Stop** button. The window
remembers its filters, last tab and picked recipe.

**Add to queue** lines up recipes. The **Queue** tab has one shopping list for all of them (what an earlier one
makes counts for a later one), a Bellhop fetch button and **Start queue**. The queue is not kept after a reload.

A sound plays when crafting finishes or stops by itself; it can be turned off on the Options tab. The chat log
shows each synth's start and result in a spaced, coloured format like craftmon's.

The **Options** tab has every setting, including day, moon and facing; those three are also on each
recipe's page, with the days and facing that suit it.

## Profit

The **Profit** tab answers "what can I craft to make money?". Pick **Money makers**, narrow it with **Craft**,
**AH category** (the category of what you would sell) or **Search**, and press **Scan the auction house**.

A recipe is listed when it earns gil after its ingredients, and either an NPC pays that much or the result is
scarce on the auction house (at most 2 listed, adjustable) or a fast seller (at least 3 sales a week,
adjustable, however many are listed) and has sold there for that much. Recipes that lose
gil, sell only to a well stocked market or are above your skill are left out and counted under the list; boxes
let you include the last, and items with only 1 or 2 sales. A search shows every recipe by that name, earning
or not. Sort by most profit, sells fastest (sales a week) or least listed.

**Cheapest skill-up** instead lists the gil paid for each whole level of one craft. Figures are averages from
your skill, gear, food and anti-HQ ring option, counting HQ results and the ingredients lost on breaks. Day,
moon and facing are left out.

### Scanning

A scan first counts what is listed in each category the filtered recipes use, then asks the sale history of
what they make (scarce and within your skill first), then of the materials of what has sold. It only reads.
Each press asks about at most 100 results and 100 materials and skips history less than 12 hours old, so scan again when it says there is more. **Stop** ends it.

- The search server says **how many** of an item are listed, never the asking price. Prices come from recent
  sales, so look at the auction house before buying or selling a lot.
- ValSynth makes its own read-only connection to the search server (port 54002) for the counts. The
  **search server** box is filled in with the server the game was started with, else the one in the launcher's
  boot file, else Valhalla's public address; type over it for another server.
- History needs the **AuctionHistoryBridge** plugin (below).
- The search key in `lib/searchkey.lua` comes from the DarkStar server source (GPL v3).

Each ingredient uses the cheapest of the NPC shop, guild and auction house price, or, for materials you
already hold, what an NPC would pay you for them (untick that box to price them as bought). Each result sells
for what an NPC pays or what the auction house pays after its fee, whichever is more. Type **my price** under
an item (or `/vs price`) to replace both: your price is used for buying and selling, even when it is higher
than the NPC one. 0 removes it. NPCs sell no crystals, so get their AH history or price yours (or the
cluster); until then a crystal counts at what an NPC pays for it. A **~** marks another ingredient with no
buying price.

### Auction house history

**Get AH history** asks the search server what the items of the picked recipe (when skill-up is shown, also
of the top 10 listed) sold for, through the **AuctionHistoryBridge** plugin (the one Auctioneer uses; not included, and ValSynth loads it
if it is not loaded). It only reads: nothing is bought, listed or bid on. Requests go one at a time, two seconds
apart, only when you press a button; **Stop** ends them. What was fetched is kept in
`config\addons\valsynth\ah.lua` for all your characters, so press the button again to refresh it.

- The price is the middle one of the sales in the last 90 days, for a single or a stack, whichever suits.
- Buying counts from one sale; selling needs 3, since a single odd sale could put a recipe at the top.
- The AH fee is taken off sales (1 gil + 1% single, 4 gil + 0.5% stack, at most 10,000).
- **(AH)** marks recipes whose income depends on someone buying. A past sale does not promise the next one.
- Untick **Use AH history** to see NPC and guild figures alone.
- With "every ingredient priced" ticked, a recipe with an AH-only ingredient appears once its history is
  fetched. Untick it, or search its name, to pick such a recipe and fetch.

If it says the search server cannot be reached, open the auction house or use `/sea` once and retry.

### Buying and selling

Pick a recipe on the Profit tab. **Buy on AH** sits under each ingredient and **Sell on AH** under each
result; either opens the auction house window. Nothing is sent until you press **Review** and then **Confirm**, and each batch needs its own Confirm.

- Open the auction house menu first and stay by it. The batch stops if you move, change zones, get a tell
  (with "stop on a tell") or a GM message, or type `/vs stop`.
- **Buying:** set how many, a first bid and the highest price for each single or stack. You pay what you bid,
  even if it was listed for less, so a low first bid can save gil. After a failed bid it raises the bid, at
  most 5 bids per purchase, never above your highest price. It stops when nothing sells at that price. The
  Confirm button shows the most the whole batch can cost. Up to 99 purchases in a batch.
- **Selling:** set how many and the price of each. Your listings are read first, because there are only 7
  slots, then one item is listed at a time. It stops if the listing fee is higher than the one shown. The fees
  are not returned if something does not sell. Collect gil and unsold items at the auction house yourself.
- Requests go one at a time, 3 seconds apart, and each waits for the server's answer. With no answer it stops
  and sends nothing again. That bid or listing may still go through: closing the auction menu can bring the
  answer, which is then counted. No new batch starts until it arrives, or you check your inventory or sales
  status and press **Clear**.
- A note says when an NPC would be cheaper to buy from, or pays more than your price.

Buying and selling have been tested offline against the server code, not yet on the live server. Try one
cheap single first.

The prices are the DSP server's, built with `py -3 tools/build_prices.py path/to/dsp`, and Valhalla may differ:

- shop prices are before the fame markup (up to 20% more), and some stock needs a conquest rank;
- guild prices are the price at a restock; they rise as others buy;
- selling to a guild is not counted, only selling to any NPC;
- the Stats tab's gil figures are estimates from your own prices, known auction sales and NPC prices.

## Odds and Calendar

**Odds** shows the chance of NQ, HQ1, HQ2, HQ3 and a break for the recipe picked on the Recipes tab. Change your skill,
the bonus from gear, guild support, food, moghancement, extra success, anti-HQ rings, day, moon and facing; it also lists all eight days side by
side and how many of each result to expect from a number of synths. It starts from your skill and what you would wear.

**Calendar** lists the coming Vana'diel days with the time they start on your clock, the moon, and that recipe's chances
with the Odds settings. Filter to HQ days, fewer-break days, one day, or near a new or full moon; click a time to open
it on the Odds tab.

The numbers follow DSP's `synthutils.cpp`. A server can switch the day, moon and facing effects off separately
(`craft_day_matters`, `craft_moonphase_matters`, `craft_direction_matters`); untick **The server applies** on the Odds
tab to match. If they are off, waiting for a day or turning does nothing. Desynths are rolled like synths there, which
is not how retail does it.

## Food, support and other bonuses

The Odds tab takes all of these, and lists every food side by side with its break, HQ and ingredient-loss chances.

| Source | Effect | Where the number comes from |
| --- | --- | --- |
| Cherry / Coffee / Kitron Macaron | success +3 / +5 / +7%, skill-up the same | DSP server code |
| Sugar / Chocolate, Tiny / Coconut Rusk | HQ chance x1.01 / x1.02 / x1.03, ingredient loss x0.98 / x0.96 / x0.94 | BG Wiki (retail); DSP's rusk scripts are empty |
| Free guild support / advanced support or craft belt | skill +1 / +3 | DSP server code |
| Elemental Moghancement / Moglification / Mega Moglification | ingredient loss -5 / -7.5 / -10 points, in your Mog House | DSP server code |
| Artisan's Advantage (needs +3 support) | ingredient loss x0.8 | DSP server code |
| Skill gear, Hocho, Caduceus | skill | DSP item tables |
| Anti-HQ rings, Orvail Ring, Artificer's Ring | no HQ, success +1% | DSP item tables |

The HQ part of a rusk is small: a 10% HQ chance with a Coconut Rusk is 10.3%. The Stats tab does not record
which food was up, so test a rusk on your server by noting your HQ counts with and without it.

DSP has no effect for the Confectioner's Ring, Craftmaster's Ring, escutcheon HQ bonuses or HQ crystals on
ingredient loss, and they are not counted. A server may differ.

**Options > Eat before crafting** eats the chosen food when no food is up, and stops when you run out. It never
replaces food that is already active, whatever it is. With **Use the Kupo Masque**, it puts the masque on, waits
10 seconds (its use delay is 8), eats, uses the masque to double the duration, then puts your head gear back.
The masque has a 30 minute recast; ValSynth does not use it again within that time since it last saw it work,
and says so if it cannot confirm it worked. DSP has no script for the masque, so this relies on your server's.

## Skill-up planner

The **Skill-up** tab works on one craft at a time:

* **Next rank test**: the item that lifts your cap (10, 20 ... 100), the level you can hand it in from and how many
  you have materials for. Hand in the normal quality one.
* **Guide path**: the way up from the Valhalla forum guide "Crafting all to 110" (taterz), condensed. It shows the
  band you are in; tick the box for all of it. Click a line to see that recipe below. A few lines name something the
  recipe list does not have and say so.
* **Recipes up to 15 levels above you**, with success rate, average skill and EXP per 100 synths and materials (bags
  included), fastest first. Tick the box to see only what you can make now. Desynths, recipes of unknown level and
  ones whose key item you lack are left out of this list.

The figures are estimates: DSP's skill-up code with Valhalla's published rates (2.5x skill-up, 100 EXP per 0.1) and
macaron food. The 2.5x is applied to the size of each skill-up, everywhere; a custom skill-up zone may differ. Breaks
are counted as teaching at any level, as the guide says (stock DSP stops past 5 levels). 4x fast crafting is not used:
auto-crafting still leaves 11 seconds between synths. The guide is from 2016 and says skill-ups were 3x then.

`lib/guide.lua` is generated: edit `tools/make_guide.py` and run it with DSP's `item_basic.sql`.

## Materials in other bags

A recipe's page, the Chain tab and the planner also count your Satchel, Sack and Case, and show what is at home
(Safe, Storage, Locker, Safe 2). Crafting itself still uses only the inventory.

With the **Bellhop** plugin loaded, a **Fetch ... with Bellhop** button appears when something needed is in another
bag. It sends `/bh get <item id> <count>` for the shortfall only, one item a second, then says whether it arrived.
Bellhop can only move what the game lets you reach: home storage needs your Mog House. Nothing is dropped or sold.

## Clusters

With **Use clusters when the crystals run out** on (Options tab), you only need to carry clusters. When the loose
crystals for a recipe are gone, ValSynth uses one cluster (`/item "Fire Cluster" <me>`), waits for the 12 crystals,
then carries on. It opens them one at a time, only when the ingredients are there, and before falling back to HQ
crystals. Opening one needs two free inventory slots (one if it is the last cluster in that slot). If no crystals
appear it stops rather than use another. The material counts, planner and chain treat each cluster as 12 crystals,
and the Bellhop button fetches clusters first.

## Chain synths

For things made in stages (coffee beans, roasted, ground, brewed). Open a recipe on the Recipes tab, press **Set as
chain**, then go to the **Chain** tab; or type `/vs chain imperial coffee 6`.

Set **Times to make it** and press **Start chain**, just below it. The button only appears when you carry enough for
at least one; otherwise the shopping list says what is missing.

The tab first shows the whole chain from scratch: each part with what it is made of, the craft and level, and how many
synths, even for parts you already carry or cannot make yet. Below that are the steps to craft now, a shopping list,
and how many you can finish with what you carry.

The shopping list is every material and crystal those steps use for the full number, with how many you need, how many
are in your inventory and how many are missing. What is in other bags is noted beside each item. Parts you already have are
used first. For each part you can untick **Craft** (you will buy it instead), and pick another recipe when there is
more than one. **Times to make it** counts synths of the final recipe, breaks included.

Before each step the plan is worked out again from your inventory, so breaks and extra yield are allowed for. An HQ
part that turns out to be a different item does not count towards the next step; the anti-HQ rings avoid that. Anything
that would stop ordinary crafting ends the chain, as do `/vs stop` and moving (with stop-on-move on).

## Days

**Craft on** (or `/vs day`) holds crafting until a chosen Vana'diel day, and pauses it again when that day
ends. It stays on until you set it back to **Any day**. Moving, a tell or zoning still stops it while it
waits, but if you walk away it will start without you.

| Choice | Days, for the recipe's crystal | Effect in DSP |
|---|---|---|
| Best HQ days | Darksday, and the day strong against the crystal | HQ rate x4/3, recipe 1 level harder |
| Fewest breaks days | The crystal's own day, the day weak to it, Lightsday | recipe 1 level easier, HQ rate x2/3 |

Where two rules fit, the server takes the first, so light and dark crystals differ. A level easier only
lowers breaks when the recipe is above your skill. DSP can switch day effects off (`craft_day_matters`).

## Moon and facing

Both work with the day setting: crafting waits until day, moon and facing are all as chosen.

- **Moon:** near new raises the HQ rate (up to x4/3) but makes the recipe up to a level harder; near full
  is the reverse. "Near" is within 25% unless you set it (5-50). A day and moon together can be days of
  real time apart; the window shows how long.
- **Face:** **Turn me automatically** (on by default) turns your character while crafting waits, and checks
  from your next position update that it took. If it does not after three tries, turn yourself. DSP only changes difficulty by facing
  (crystal's own element half a level easier, the element strong against it half a level harder), not the
  HQ rate. Fire NW, Earth S, Water W, Wind SE, Ice E, Lightning SW, Light NE, Dark N.

DSP has its own switch for each (`craft_moonphase_matters`, `craft_direction_matters`).

## Anti-HQ rings

For sub-craft materials, **Wear anti-HQ rings** (off by default) equips the guild rings of the recipe's
primary and secondary craft in ring1 and ring2 before the first synth: Carpenter's, Smith's, Goldsmith's,
Tailor's, Tanner's, Bonecrafter's, Alchemist's, Chef's. One matching ring is enough to stop HQ. With
neither, an Artificer's or Orvail ring is used; with none at all, it will not craft.

**Put my own gear back when crafting stops** (on by default) returns what you had on, once you are idle.
It does not act after a GM message. Whether or not that is on, a new run takes off any anti-HQ ring its
synth does not call for. Synths you start yourself are left alone.

Rings must be in your inventory or a wardrobe. Another gear addon that swaps rings can fight this.

## Skill gear

**Wear skill gear** (off by default) equips, for each slot, the best item you own for the recipe's crafts,
favouring the main craft: guild aprons or smocks, torques, gloves, specs or chef's hat, and escutcheons.
The Caduceus and Hocho count while you hold them but are never swapped in, because changing weapon loses TP. An item that will not equip
(level, or a two-handed weapon blocking the shield slot) is reported and left off; crafting goes on. The
shown success and HQ figures, and the "too low" refusal, use your skill without gear. The list comes from
DSP's tables (`lib/geardb.lua`).

## Statistics

**This session** shows what you made since the addon loaded or you pressed **Start a new session**, **All time**
everything, and **Past sessions** the totals of up to 100 sessions. Each view has a totals line. You can delete one
recipe's figures from the current session or all time, delete a past session, or **Reset all** time figures; each
asks first and cannot be undone. Deleting from one view leaves the others, and `history.csv` is never changed.
Sessions start being recorded with this version.

The Stats tab counts NQ, HQ1, HQ2, HQ3 and breaks for each recipe. The server does not say which HQ
tier a synth was; it is worked out from the item and number made, so tiers that give the same thing
are counted as the lowest of them.

Each view's totals line is followed by the estimated gil of materials used and goods made.

Every synth is recorded, including ones you start yourself: attempts, NQ and HQ1-3, breaks, items lost,
crystals used, skill gained and profit. Files are per character in `config/addons/valsynth/<name>_<id>/`
(`stats.lua`, `sessions.lua`, `history.csv`, `prices.lua`, `favorites.lua`).

## Recipe data

`data/recipes.txt` is generated from the DSP server's `sql/synth_recipes.sql`:

    py -3 tools/build_recipes.py path/to/synth_recipes.sql

Recipes are loaded in four layers, later ones winning:

1. `data/recipes.txt`, from DSP.
2. `data/valhalla.txt`, recipes from [db.valhalla.group](https://db.valhalla.group/) that are new or
   differ from DSP. Refresh it with the command below (one request a second; pages are cached in the
   folder you name, so delete it to read the site again).
3. `config\addons\valsynth\learned.txt`, learned from your synths and shared by all characters.
4. `config\addons\valsynth\overrides.txt`, your corrections.

```
python tools/fetch_valhalla.py CACHE_DIR --keyitems <dsp>/scripts/globals/keyitems.lua --sql <dsp>/sql
```

Only recipes whose skill levels differ are compared in full; add `--all` to also find changed
ingredients and results.

### Learning from synths

Craft an unlisted combination once from the game menu and ValSynth saves it when it succeeds. It also
corrects a listed recipe that gave something else. The server says which crafts a recipe uses but not
the levels, so these show `?`. HQ results appear as you get them, and the server does not say which
HQ tier it was. A recipe you learn can then be repeated from the window.

### Your own corrections

ValSynth creates two files in `config\addons\valsynth` the first time it loads. It never changes them
afterwards, and updating the addon does not replace them. All your characters share them.

- `overrides.txt`: recipes to replace, add or remove.
- `prices.txt`: NPC, shop and guild prices that differ on your server.

Each file explains its format at the top. Type `/vs reload` after editing. Corrections you had in
`data\overrides.txt` are copied over if that file is still there.

Success and HQ percentages
are estimates from DSP's rules without gear, day, moon or facing.

## Tests

    py -3 -m pip install lupa
    py -3 tests/run.py

The tests run the addon against a fake game. They do not prove it works in the client.

## Credits and license

- Recipe, item and price data and the search protocol come from the DarkStar / DSP server project (GPL v3,
  Copyright (c) 2010-2015 Darkstar Dev Teams).
- Custom Valhalla recipes come from [db.valhalla.group](https://db.valhalla.group/).
- The skill-up guide path is condensed from the Valhalla forum guide "Crafting all to 110" by taterz.
- Not affiliated with or endorsed by Square Enix, Ashita or Valhalla.

ValSynth is released under the [GNU GPL v3](LICENSE).
