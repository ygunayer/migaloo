<p align="center"><img src="docs/logo.png" width="128" alt="Migaloo logo: a white humpback whale"></p>

# Migaloo

An auction house flipping addon for **WoW Forever** (`## Interface: 16001`).
Named after Migaloo, the white humpback whale.

**Last tested on:** WoW Forever client **1.60.1** (build 71346), December 2026.

Migaloo finds items listed below what they reliably sell for, tells you how many to buy and at what
price to relist them, buys them for you on your click, and keeps a profit ledger across all your
characters. It never posts or sells anything by itself.

![The Flip Finder sub-tab](docs/screenshots/flip-finder.png)

## Contents

- [Installing](#installing)
- [The idea](#the-idea)
- [Quick start](#quick-start)
- [The Migaloo AH tab](#the-migaloo-ah-tab)
  - [Flipper](#flipper)
  - [Flip Finder](#flip-finder)
- [The Migaloo window](#the-migaloo-window)
- [Minimap button](#minimap-button)
- [Settings](#settings)
- [Slash commands](#slash-commands)
- [Saved data](#saved-data)
- More: [How the numbers are worked out](docs/how-it-works.md) - [Development notes](docs/development.md)

## Installing

| | |
| --- | --- |
| Game | WoW Forever, client 1.60.1 (build 71346) |
| Interface | `16001` |
| Optional | Auctionator (recommended), TradeSkillMaster, Auctioneer |

The addon's folder **must be named `Migaloo`** (capital M), or the game won't load it.

**With git** (easy to update with `git pull`):

```powershell
cd "C:\Games\World of Warcraft\_forever_\Interface\AddOns"
```

```powershell
git clone https://github.com/ygunayer/migaloo.git Migaloo
```

Change the first path to wherever your game is installed.

**Without git:**

1. On the [GitHub page](https://github.com/ygunayer/migaloo), click **Code > Download ZIP**.
2. Extract it into `World of Warcraft\_forever_\Interface\AddOns\`.
3. Rename the extracted `migaloo-main` folder to `Migaloo`. You should end up with
   `AddOns\Migaloo\Migaloo.toc`, not `AddOns\Migaloo\migaloo-main\...`.

**Then:**

1. Restart the game completely if it was running (a new addon needs a full restart; `/reload` isn't
   enough the first time).
2. On the character screen, open **AddOns** and make sure **Migaloo** is ticked. If it says
   "out of date", tick **Load out of date AddOns**.

**Updating:** `git pull` in the `Migaloo` folder (or download the ZIP again and replace the folder),
then `/reload`. Your settings and ledger are kept; they live in `WTF`, not in the addon folder.

[Auctionator](https://www.curseforge.com/wow/addons/auctionator) is optional but recommended: its
price history is Migaloo's main source of market value. TSM and Auctioneer are used as fallbacks if
installed.

## The idea

Commodities pile up at a few price points ("walls" or **peaks**) where most sellers list. Units listed
well below a peak are underpriced. Buy them, relist at the peak, and once they sell you keep the
difference minus the auction house's 5% cut.

- **Break-even** = relist price x 0.95. Anything below it is profit potential.
- **Realism check**: a relist price far above the item's market value (from price history) probably
  won't sell, so it's never picked as a target.
- **Units ahead**: if lots of units would still be cheaper than yours after you buy, they sell first.
  Too many and it isn't counted as a flip.
- **Deposits** come back when an auction sells or expires; you only lose them if you cancel. Migaloo
  checks you can afford them, but only counts them as lost when you cancel.

## Quick start

1. Open the auction house and click the **Migaloo** tab (the last one, after Auctionator's).
2. Open **Flip Finder**, press **Scan AH** and wait for "Finding flips..." to finish.
3. Pick a filter (Stackable is the default), tick **Only affordable** if you like, and click a row.
4. The live listings open beside the auction house. Check the numbers and press **Buy Now**
   (for commodities, press it again to **Confirm** the quoted price).
5. Chat tells you what to sell and at what price. Post them on the Sell tab yourself.
6. See how it went in the ledger: left-click the minimap button.

## The Migaloo AH tab

One tab on the auction house with two sub-tabs along its top.

### Flipper

Analyse one item at a time.

![Flipper](docs/screenshots/flipper.png)

- **Search** any item, or keep **favorites** (the star) and press **Scan favorites** to check them all.
  Items with a real flip turn green, with the profit and when they were checked.
- **Price list** (right): every price level with quantity and running total. Colours show what you'd
  buy and whether you can afford it; peaks are tagged **PEAK**, and a `+` means relisting there is a
  real flip. Coloured lines mark the market **min**, **mean**, **median** and **max**. Click any row to
  make it your target; hover for the details. See the Legend page for every colour.
- **Detail** (middle): the flip for the selected target (what you spend, deposit, profit and ROI),
  the competition left cheaper than you, and the market section with price history stats. It scrolls
  when there's more than fits.
- **Own target price**: type a price to plan around your own relist price instead of a peak
  (market manipulation). Clear removes it.
- **Buy** buys the planned quantity. Commodities show the server's price quote for you to confirm;
  other items buy one auction per click.
- Blizzard's own **Buy** tab gets the same colours and tags (can be turned off in Settings).

### Flip Finder

Find flips across the whole auction house.

![Flip Finder](docs/screenshots/flip-finder.png)

| Control | What it does |
| --- | --- |
| **Scan AH** | Downloads every listing in one go. The server allows this once every 15 minutes; the button counts down, and the last scan time is saved (a full scan started by Auctionator is read too and counts). When the scan is read, flips are recalculated automatically. |
| **Recalculate** | Runs the analysis again on the saved scan, e.g. after changing settings. |
| **Quick Rescan** | Searches each item in the current (filtered) list one by one and updates its row. These are ordinary searches, so the 15-minute limit doesn't apply. Click again to stop. |
| **Filters** | All, Stackable (default), Non-stackable, Trade Goods, Consumables, Recipes. Remembered. |
| **Only affordable** | Hides flips this character can't pay for in full, deposit included. Remembered. |
| **Column headers** | Sort by Item, Buy, Cost, Sell at, Profit or ROI (default: ROI). |

- **Cost** turns red when the current character can't afford it.
- The status line shows the scan's age and size, and how many flips the filters show (e.g.
  "12 of 40 flips").
- Banners warn when there's no scan yet, the scan is older than your limit (default 24 hours), or
  there's a newer scan than the list.
- Weapons, armour and battle pets are skipped (their item levels and breeds vary), and so are items
  with no market price.
- **Clicking a row** opens the live listings in a panel beside the auction house, with the most
  profitable bracket selected. The fresh listings also update that row: **Checked** shows when, and a
  flip that's gone turns grey and sinks to the bottom.
- **Buy Now** in the panel:
  - Commodities: the first click asks the server for the real price. If it's no worse than planned
    (within 2%) and still profitable, the button turns into **Confirm: N for X**; click again to buy.
    Otherwise the purchase is called off and the listings refresh.
  - Other items: each click buys one auction of the plan.
  - After a purchase, an emote-coloured line in chat (only you see it) says what you bought and what
    to sell it at, e.g. *Migaloo bought 120 x Copper Ore for 24s. Sell 120 at 25s each (break-even
    23s 75c) for about 1g profit.*

## The Migaloo window

One window with tabs on the left: **Ledger**, **Characters**, **Legend** and **Settings**.

![Ledger](docs/screenshots/ledger.png)

- **Ledger**: realized profit, **committed** gains (sold, waiting in the mailbox), **tentative** gains
  (still listed), account gold, a per-item table and your characters by gold. Pick Today, 7 days,
  30 days or All time.
- **Characters**: a card per character with level, race, class, zone, when last seen, gold, listed
  auctions, sold-but-uncollected and flip profit. The buttons at the top right sort by gold, level,
  name or last seen. Each character's details update when it logs in.
- **Legend**: every colour, tag and line used in the price list, next to real examples.
- **Settings**: see [below](#settings).

The footer under the tab list shows the current character and their gold.

![Characters](docs/screenshots/characters.png)

![Legend](docs/screenshots/legend.png)

## Minimap button

The whale on the minimap ring. Drag it to move it around the minimap.

| Click | Opens |
| --- | --- |
| Left-click | Ledger |
| Shift + left-click | Legend |
| Right-click | Settings |

Clicking the same one again closes the window.

## Settings

Hover any setting in game for a longer explanation.

![Settings](docs/screenshots/settings.png)

| Section | Setting | Default | Meaning |
| --- | --- | --- | --- |
| Buying | Buy strategy | Profitable only | *Profitable only*: buy units under break-even. *Clear the way*: buy everything cheaper than your relist price, some at a loss, as long as the whole plan profits. |
| | Allowed cheaper units | 10% of buy | Units still cheaper than you after buying, as a share of what you buy. More than this and it isn't a flip. |
| | Min profit per unit | 1c | Only buy units that earn at least this each. |
| | Keep in reserve | 0 | Gold never counted as available. |
| Selling | Relist at most | 1.25 x market | Relist prices above this are unrealistic. |
| | Undercut peak by | 0 | Relist this much below the peak. |
| | AH cut | 5% | The auction house's share of a sale. |
| | Deposit | 5% of vendor | Deposit per unit when posting. |
| Market price | Market price is the | Median | Which statistic of the price history is the market value: Median, Mean, Min, Max or Latest. |
| | Ignore prices older than | 30 days | Price history freshness. |
| Flip Finder | Scan is stale after | 24 hours | Flip Finder warns after this. |
| | Min profit per flip | 1g | Flip Finder lists only flips earning at least this in total. |
| Peaks | Min share of listings | 10% | A price level holding at least this share of all listed units is a peak... |
| | Min units | 100 | ...with at least this many units (commodities). |
| | Peaks to mark | 6 | At most this many peaks. |
| Display | Mark rows on Blizzard's Buy tab | On | Colours and tags on the AH's own Buy tab. |
| Debug | Hide player names | Off | Shows "<Class> Alt" instead of your characters' names. |
| | Randomize gold amounts | Off | Shows made-up gold per character (the same amount every time). Display only. |
| | Take screenshots | - | Captures each Migaloo window on a plain background; see [docs/screenshots](docs/screenshots/README.md). |

## Slash commands

`/flip` and `/migaloo` are the same.

| Command | Does |
| --- | --- |
| `/flip` or `/flip ledger` | Open the ledger |
| `/flip panel` | Show or hide the Migaloo AH tab |
| `/flip config` | Open settings |
| `/flip list` | Print all settings to chat |
| `/flip set <key> <value>` | Change a setting, e.g. `/flip set reserve 50g`, `/flip set peakShare 0.15` |
| `/flip reset settings` | Back to the defaults |
| `/flip reset ledger confirm` | Wipe the ledger |

## Saved data

Everything is saved per WoW account in `WTF\Account\<ACCOUNT>\SavedVariables\Migaloo.lua`:
settings, favorites, your own target prices, price history, the ledger, character details (keyed by
name and realm), the last Flip Finder scan and results, and the window positions from the last
Take screenshots run. It isn't part of this folder or the repo.

## Licence

Personal project. Migaloo uses Auctionator's public API but contains no code from Auctionator or any
other addon.
