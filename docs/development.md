# Development notes

## Files

Load order is the order in `Migaloo.toc`. Every file starts with `local _, FF = ...` and shares the
`FF` table (also global as `_G.Migaloo`).

| File | What's in it |
| --- | --- |
| `Core.lua` | Defaults, event dispatch (`FF.On`), money/number formatting (`FF.Money`, `FF.MoneyShort`), debug display helpers (`FF.DisplayName`, `FF.CharMoney`), item names, scroll bar helper (`FF.CreateScrollBar`), window chrome (`FF.StyledFrame`), scroll areas, character keys, saved-data setup, slash commands. |
| `Window.lua` | The Migaloo window and its left tab list. Pages register with `FF.RegisterPage(key, {label, icon, order, build})`; open with `FF.ShowPage` / `FF.TogglePage`. Must load before the files that register pages. Also the screenshot taker (`FF.TakeScreenshots`). |
| `Analysis.lua` | Market stats and reference (`FF.MarketStats`, `FF.MarketReference`), reading search results (`FF.Analyze`), the analysis on any rows (`FF.AnalyzeRows`), plans (`FF.Plan`, `FF.BestPlan`, `FF.UnlimitedPlan`), own price history. |
| `Panel.lua` | The Flipper detail view (info column + price list, `FF.CreateDetail` / `FF.UpdateDetail`), market lines, buying (`FF.BuyPlan`, `FF.BuyNow`), marks on Blizzard's Buy tab, the refresh pipeline, the Legend page. `FF.MoveDetail` moves the detail view into Flip Finder's side panel. |
| `Tab.lua` | The Migaloo AH tab (via LibAHTab from Auctionator, or a title-bar button), its sub-tabs, the Flipper search and favorites lists, and the search queue (`FF.ScanKeys`, used by Scan favorites and Quick Rescan). |
| `Finder.lua` | Flip Finder: full-scan capture, Recalculate, the list with filters and sorting, the side panel, live row updates (`FF.FinderLive`). |
| `Ledger.lua` | Recording purchases, deposits, cancels and sales; gold per character; the Ledger and Characters pages. |
| `Settings.lua` | The Settings page, built from the `DEFS` table. |
| `Minimap.lua` | The minimap button. |
| `media/` | Logo textures (128x128 32-bit TGA): `logo` (addon list), `logo-round` (minimap), `portrait` (window). |
| `tools/whale.py` | Draws the logo. Pure Python, no dependencies. |
| `tools/crop-screenshots.ps1` | Cuts the windows out of the screenshots taken by Settings > Debug > Take screenshots. |

## Adding a setting

1. Add the default to `FF.defaults` in `Core.lua` (and to `moneyKeys` if it's an amount of copper).
2. Add a row to `DEFS` in `Settings.lua`: `type` is `money`, `number`, `percent`, `choice` or `bool`
   (or `action`, a button that runs `def.run`, with no saved value).
3. Read it as `FF.cfg.<key>`.

## Redrawing the logo

```powershell
python tools/whale.py tools/out/logo.png media/logo.tga
$env:MODE = "disc";   python tools/whale.py tools/out/round.png media/logo-round.tga
$env:MODE = "square"; python tools/whale.py tools/out/square.png media/portrait.tga
```

`SIZE` changes the size (textures must stay a power of two).

## Showing names and gold

Anything that shows a character's name or gold goes through `FF.DisplayName(charKey, class)` and
`FF.CharMoney(charKey, copper)`, so the debug options (Hide player names, Randomize gold amounts)
cover it. Use the real values for anything that isn't display, such as affordability checks.

## Screenshots

See [screenshots/README.md](screenshots/README.md): Settings > Debug > Take screenshots in game,
`/reload`, then `tools\crop-screenshots.ps1`.

## WoW Forever quirks

Tested on client 1.60.1 (build 71346).


Things that differ from what you'd expect on this client, found the hard way:

- `UnitFullName` returns the character's **last name** where the realm should be. Character keys use
  `UnitName` + `GetNormalizedRealmName()` instead.
- The global `GetItemInfo` doesn't exist; use `C_Item.GetItemInfo`.
- Item searches group identical one-item auctions: `quantity` is the number of auctions and
  `buyoutAmount` is the price of **one**.
- `GetMoney()` returns 0 at `PLAYER_LOGOUT` and sometimes right after login.
- Replicate (full scan) indices start at 0. `C_AuctionHouse.ReplicateItems` is allowed once every
  15 minutes.
- Buying needs a click for each server call (`StartCommoditiesPurchase`, `ConfirmCommoditiesPurchase`,
  `PlaceBid`), which is why Buy Now confirms commodities with a second click.

## Checking changes

There's no Lua interpreter in this setup, so before testing in game:

- Count block openers (`function`, `do`, `then`, minus `elseif`) against `end`, ignoring comments and
  strings, per file.
- Check every called `FF.Name(` is defined somewhere.
- Remember: a new file in the TOC needs a full game restart; edits only need `/reload`.

## Third-party code

Migaloo calls Auctionator's public API (`Auctionator.API.v1`, `Auctionator.Database:GetPriceHistory`)
and uses LibAHTab through LibStub when Auctionator provides it. It contains no code copied from
Auctionator or any other addon.
