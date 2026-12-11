# How the numbers are worked out

All amounts are in copper. Settings are named as they appear in the Settings page.

## Listings

Migaloo reads an item's listings and merges them by unit price into **price levels**, cheapest first.
Your own auctions are kept apart: shown as *yours*, never counted as buyable.

- **Commodities** (ores, herbs, cloth...): any quantity can be bought; the server picks the cheapest.
- **Items that can't stack** (bags, recipes...): this client groups identical auctions into one row
  whose quantity is the number of auctions and whose price is for **one**. Each purchase buys one.
- **Other items**: a row is one auction; its price per unit is buyout / stack size, and it's bought
  whole.

## Peaks

A price level is a **peak** when it holds at least *Min share of listings* (10%) of everything
listed and, for commodities, at least *Min units* (100). At most *Peaks to mark* (6) are kept,
cheapest first. If nothing qualifies, the level with the most units is the peak.

## The plan for one relist price

For a relist price (a peak, or your own target):

```
sell price  = relist price - Undercut              (no undercut for your own target)
you receive = sell price x (1 - AH cut)            = break-even buy price
max buy     = break-even - Min profit per unit
deposit     = vendor price x Deposit rate, per unit
```

Then, cheapest first:

- *Profitable only*: buy every unit priced at or under *max buy*.
- *Clear the way*: also buy units above break-even but under your relist price (shown orange).

Buying stops when your gold runs out (purchase price plus deposit, minus *Keep in reserve*).

```
profit = units bought x break-even - what you pay
ROI    = profit / what you pay
```

The plan is **blocked** (not a flip) if the units still cheaper than you after buying are more than
*Allowed cheaper units* x units bought.

## Market value and the realism check

Market value comes from price history with one price per day: the lowest buyout seen that day.
Days older than *Ignore prices older than* (30) are dropped. The statistic picked in *Market price
is the* (median by default) of those days is the market value. Sources, in order:

1. Auctionator's price history.
2. TSM's or Auctioneer's market value, if installed (one value, no history).
3. Auctionator's last seen price, if fresh enough.
4. Migaloo's own history from your searches.

A relist price above market value x *Relist at most* (1.25) is **unrealistic** and never picked
automatically. You can still pick it by clicking the row or typing a target.

## Choosing the target

1. Your own target price for the item, if you've set one.
2. Otherwise the most profitable realistic peak that's a flip.
3. Otherwise the first realistic peak (so you can see why it isn't a flip).

## Flip Finder

**Scan AH** asks the server for every listing at once (a "replicate" scan). Migaloo keeps each item's
50 cheapest price levels and its total quantity. Listings by the character scanning are left out.

**Recalculate** runs the same analysis on each scanned item with one difference: your gold isn't a
limit, so each row shows the whole profitable bracket. The **Cost** column turns red when your
current character can't afford it (deposit included). An item is listed when:

- it isn't a weapon, armour or battle pet,
- it has a market value,
- its best plan is a realistic flip, and
- it earns at least *Min profit per flip* (1g) in total.

The 500 most profitable are kept.

Opening a row searches the item live. The live listings are analysed the same way (gold still not a
limit) and replace the row's numbers, or grey it out if the flip is gone. **Quick Rescan** does this
for every listed row in turn.

## Ledger

| Event | Recorded as |
| --- | --- |
| Buying (any way: Migaloo, Blizzard's UI, other addons) | purchase: units and total paid |
| Posting | the deposit per unit, remembered (not a cost) |
| Cancelling an auction | the deposit for those units, now lost |
| Sale mail in the mailbox | sale: what you receive after the cut |

- **Realized profit** = sales - purchases - lost deposits, in the chosen period.
- **Committed** = sold auctions whose gold hasn't been collected from the mailbox yet.
- **Tentative** = what your listed auctions would bring if they all sell.

Gold per character is read a few seconds after login and whenever it changes (never at logout, when
the game reports 0).
