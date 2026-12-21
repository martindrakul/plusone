# CurseForge project page

Copy these into the project form at authors.curseforge.com.

## Project name

PlusOne

If that name is already taken, use **PlusOne Loot Tracker**. The addon folder stays `PlusOne` either way.

## Summary

Long-term MS +1 and OS +1 tracking and a shared loot log for your guild, synced between members and kept in step with Gargul.

## Category and game version

- Main category: **Guild**
- Game: World of Warcraft, file game version **WoW Forever 1.60.1** (newer Forever versions are fine too)
- License: **MIT**
- Avatar: `plusone-avatar-400.png`
- Source: https://github.com/martindrakul/plusone

## Description

Paste everything below the line into the description editor.

---

# PlusOne

**Long-term +1 loot tracking for your guild, with a loot log everyone can see.**

Running a +1 loot system means keeping track of who got what, raid after raid. PlusOne does it inside the game: officers log items as they hand them out, each with an MS or OS +1, and every member of the guild with the addon sees the same standings and the same loot log. No spreadsheet to keep up to date, no arguing about who already got an upgrade.

## Features

- **MS +1 and OS +1 standings** for the whole guild: search, filter by your group, online members, max level or the whole guild, and sort by any column.
- **Loot log:** every item a guild member received, newest first: the day, the item, who got it, MS or OS, and whether it came with a +1. Search, filter by date and by +1, and link items in chat.
- **Move data by hand:** an officer who won't be online with the others can export everything as one block of text, and another officer imports it. Nothing is ever doubled.
- **Gargul integration:** items you hand out with Gargul are logged automatically, with a +1 only when you tick Gargul's +1 box (OS +1 with its offspec box too). Edit or delete the award in Gargul and PlusOne follows. Disenchants are never counted. PlusOne also fills in Gargul's own +1 column, so Gargul's roll table ranks rolls the same way.
- **Add items for past raids:** pick a player, shift-click or drag in the item (or paste its ID or a Wowhead link), choose the raid day, MS or OS, and whether it counts as a +1. Enter a whole raid in one go.
- **Loot sessions, no Gargul needed:** in guild raids the master looter hands out loot with PlusOne, all in one window. Loot a corpse, roll each item off (with a chat countdown and Stop roll to end it early) or send it to the disenchanter, and Award gives it straight to the winner from the corpse, with an MS or OS +1 only when you tick one. You see who rolled, who passed and who you're still waiting on; the raid is told who's first; ties get a reroll for the tied players only; a second copy of an item goes to the runner-up. Loot everything for yourself and roll it later: those items wait on the list, sorted by the time left to trade them. Nothing is logged until the game has handed it out. The disenchanter's items are logged without a +1, and a trade helper puts items you took yourself in the trade window for the winner.
- **TMB wishlists for the whole guild:** paste TMB's (ThatsMyBis) export into PlusOne, or import it in Gargul as usual, and PlusOne shares the wishlists with everyone. Raiders with an item on their wishlist go first for a main spec roll: a higher place on their own list wins, then fewer MS +1s, then the roll. A Wishlists tab shows who is next for every item, tooltips list the first few in line, and items are crossed off as soon as they're received. Wishlists are optional: one setting turns them off and ranks by +1s only.
- **A roll window for everyone:** when the loot master opens rolls on an item, guild members get a window with the item, the time left, their +1s, whether it's on their wishlist and their place in line, and Main spec / Off spec / Pass buttons. Each button rolls the right range, so nobody rolls the wrong number; typed /rolls count too. It skips items you can't use, like plate on a cloth wearer or another class's tier token. People with Gargul or LootReserve get those addons' windows instead (except during a PlusOne loot session).
- **Roll window:** when an item is up, rolls are ranked wishlist first, then main spec by fewest MS +1s, then off spec by fewest OS +1s, then the highest roll. Give the +1 with one click or post the ranking to raid chat.
- **Raids that don't count:** when you take master loot, PlusOne asks whether this raid counts +1s. Farm runs still get their items logged, without +1s.
- **Officers edit, everyone views:** only the Guild Master, the ranks you choose and an "Also allowed" list (for raid leaders) can add items or change +1s. Everyone else sees Standings, Loot and History.
- **Full history with undo:** every change shows who made it and when, and can be undone.
- **Guild only:** players outside the guild are ignored completely.
- **Stays in sync:** changes go out to the guild straight away, and anyone who was offline catches up a few seconds after logging in. Officers stay in sync even when guild addon messages don't get through, and nothing is lost during boss fights.
- **Looks like the game:** built from Blizzard's own window, tab and list styles.

## Getting started

1. Everyone in the guild installs PlusOne. Everyone needs the same major version (2.x).
2. The Guild Master or an officer opens `/po`, goes to **Settings** and picks which ranks can change +1s, plus any raid leaders of a lower rank.
3. Hand out loot with a PlusOne loot session (master loot), or with Gargul as usual. PlusOne logs it.
4. For loot from earlier raids, use **Add Item...** on the Standings or Loot tab.

## Commands

- `/po` opens or closes the window.
- `/po loot [name]` shows who received what.
- `/po item [name]` adds an item someone received, now or for a past raid (officers).
- `/po roll [item]` opens the roll window, `/po stop` stops watching rolls.
- `/po wishlist [name or item]` shows the TMB wishlists, `/po tmb` imports a TMB export, `/po wishlist update` shares a new TMB import from Gargul (officers).
- `/po session` opens the loot session window, `/po de <name>` picks the disenchanter (officers).
- `/po minimap` shows or hides the minimap button, `/po lootbutton` the floating loot session button (officers).
- `/po buttons auto|always|never` chooses when the MS / OS / Pass buttons show up, `/po buttons test` shows a preview.
- `/po add <name> ms|os [note]` and `/po remove <name> ms|os` change +1s by hand (officers).
- `/po raid yes|no` says whether this raid counts +1s (officers).
- `/po reset ms|os|all` resets +1s for everyone, for example at a new raid tier (officers).
- `/po who` shows who in the guild has PlusOne and whether their data matches yours.

Source and issues: https://github.com/martindrakul/plusone
