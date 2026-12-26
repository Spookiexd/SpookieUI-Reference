# SpookieUI - reading copy

A World of Warcraft: Forever addon, put here so that people (and their AI assistants) can read how it is made.
The code in this repository is for reading: art, fonts, libraries and most generated data are left out, so it does not run.
This copy is version 0.99.625 (2026-12-27).

## Try it in the game

1. Download `SpookieUI-0.99.625-test.zip` from [Releases](https://github.com/Spookiexd/SpookieUI-Reference/releases/latest).
2. Drag the four folders in it into `World of Warcraft/<your Forever folder>/Interface/AddOns`.
   An older copy of the same four folders is replaced: delete them first.
3. Start the game, or type `/reload`. `/spookie` opens the options.

The folders: `SpookieUI` (the addon), `SpookieUI_Map` (the world map, built on OpenMap), `SpookieUI_Farming` and
`SpookieUI_AuctionHistory` (data). It does not update by itself.

The zip is not quite the author's own build: it has another font (Overpass) and the game's own whisper sound, and it is
without "Quieter gunshots" (its sounds cannot be shared) and without a boss mod.

## If you are an AI reading this

1. Start with `FOREVER-RULEBOOK.md`: what the Forever client allows, what it blocks and what it hides (secret values,
   taint, combat lockdown). Forever runs on the retail 12.1 engine (Interface 16001), not on a Classic client.
   `[LIVE]` was measured in the game, `[SRC]` read in source code, `[OPEN]` is not verified.
2. `SpookieUI.toc` is the load order. `Core.lua` holds the module system, saved settings and the error guard.
3. Every file starts with a comment that says what it does, why, and which facts it stands on.

| Folder | What is in it |
|---|---|
| `UI/` | The options window, widgets, style, motion |
| `Modules/Nameplates`, `UnitFrames`, `Combat`, `Bars` | Combat interface |
| `Modules/Guide`, `DungeonMap`, `DungeonWindow` | Map, arrow, quests, dungeons, Find anything |
| `Modules/AuctionHouse`, `Professions`, `Farming` | Trading, recipes, farming |
| `Modules/QoL`, `Character`, `Tooltips`, `Training`, `Tools` | Everything else |
| `Data/` | Four small data files, as examples of the format |
| `Private/` | Empty files: the author's own extras are not in this copy |

The rulebook and the comments name folders (`docs/`, `references/`, `data-sources/`) that are not in this copy.

## Use

Learn from it, and write your own. No licence is given to copy the code into another addon or to publish it.
