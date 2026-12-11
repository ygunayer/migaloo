# Screenshots

The main README shows these files. They're taken by the addon itself:

1. In Settings > Debug, turn on **Hide player names** and **Randomize gold amounts**.
2. For the auction house shots, open the auction house, run a full scan and Recalculate in Flip
   Finder, and select an item in Flipper. Skip this to take only the Migaloo window's pages.
3. Settings > Debug > **Take screenshots**. Each window is shown in turn on a plain dark background
   and captured with the game's own screenshot (PNG, into `_forever_\Screenshots\`). Don't touch
   anything until the chat says "took N screenshots".
4. `/reload`, so the window positions get written to SavedVariables.
5. From the addon folder:

   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\crop-screenshots.ps1
   ```

   It crops each window (plus 10px of background) into this folder, then moves the raw game
   screenshots it used to `_forever_\Screenshots\Migaloo\` as `migaloo-<page>-<date>-<time>.png`,
   so they don't mix with your own. (The game always saves as `WoWScrnShot_...` in `Screenshots\`;
   an addon can't change that.)

| File | What it shows |
| --- | --- |
| `ledger.png` | Migaloo window > Ledger. |
| `characters.png` | Migaloo window > Characters. |
| `legend.png` | Migaloo window > Legend. |
| `settings.png` | Migaloo window > Settings. |
| `flipper.png` | Migaloo AH tab > Flipper, with whatever item is selected. |
| `flip-finder.png` | Migaloo AH tab > Flip Finder, with the first flip opened in the live-listings panel. |

Turn the two debug options off again afterwards; they only change what's displayed.
