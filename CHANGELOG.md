# Changelog

## 2.1.0

- **Roll buttons for everyone:** when the loot master opens rolls on an item, guild members get a small frame like Blizzard's loot roll with **MS**, **OS** and **Pass**. MS and OS roll the guild's ranges (1-100 and 1-99 by default), so nobody rolls the wrong number. It shows the item, your own +1s and, for Gargul's roll calls, the time left. It goes away when you roll or pass, when Gargul says "Stop your rolls!" or when the time runs out
- It reacts to Gargul's roll calls and to raid warnings like "roll MS/OS [item]". Award announcements, lists of drops and rerolls for named players don't bring it up. In raid chat only the master looter's calls count
- People with Gargul or LootReserve get those addons' own roll windows, so they don't get this one as well. `/po buttons always|never|auto` changes that for yourself, `/po buttons test` shows a preview that doesn't roll, and right-clicking the frame offers the same choices. Officers also find it under Settings
- It only appears in raids run by your own guild

## 2.0.1

- The Settings tab and the Export buttons only show for those who can change +1s (Guild Master, the chosen ranks and the "Also allowed" list). Everyone else sees Standings, Loot and History

## 2.0.0

Everyone needs 2.0: it can't sync with 1.x (PlusOne says so when it meets an older or newer version).

- **Loot log:** every item a guild member receives is logged, with or without a +1. The new Loot tab shows the day, item, player, MS/OS and +1 for everyone in the guild, with search, date and +1 filters, item tooltips, links and CSV export
- Raids that don't count +1s now log their items too, without a +1
- **Add Item** for officers: log an item for today or any past raid day, MS or OS, with or without a +1, plus a note. Shift-click or drag an item in, or type its ID or a Wowhead link. Stays open for entering a whole raid. Also `/po item [name]`
- Officers can switch an item between "+1" and "no +1", or remove it, from the Loot tab
- Players outside the guild are ignored completely: their rolls aren't listed and their Gargul +1s are left alone
- New look built from Blizzard's own frames: portrait window with tabs along the bottom, sortable column headers, Blizzard scroll lists, dropdowns and right-click menus. The roll window shows the item's icon and name
- Settings say plainly who can change +1s (Guild Master and chosen ranks, plus an "Also allowed" list) and that everyone else can only view
- `/po loot [name]` opens the loot log

## 1.6.0

- Only guild members get +1s: Gargul awards to pugs aren't logged, moving an award to a pug takes the +1 back, and pugs can't be given +1s by hand, from the roll window or with Gargul's arrows
- Roll window: pugs' rolls are listed greyed out after every guild member's roll, with no +1s; Post to raid leaves them out
- Standings: the Raid filter shows guild members only, and says how many in your group aren't in the guild
- In a group led by someone outside the guild, the roll window doesn't pop up by itself (/po roll still opens it), unless the master looter is in the guild

## 1.5.0

- Gargul and PlusOne now stay in sync both ways: changing a +1 with the arrows in Gargul's +1 window logs it in PlusOne (MS, or OS for someone who rolled OS) and syncs it to the other officers
- Gargul's +1 tickbox when awarding isn't counted twice: the award already gives the +1
- If Gargul's +1s get cleared, imported or replaced by data someone shares, PlusOne puts its numbers back instead of resetting anything
- With "Log +1s from the Gargul awards I hand out" turned off, awards with Gargul's +1 tickbox ticked still count
- Settings: the Gargul option is now "Keep Gargul's +1s in sync with PlusOne"

## 1.4.0

- Gargul's +1 column now shows PlusOne's numbers: MS +1s for MS rolls, OS +1s for OS rolls, so Gargul's sort by +1 ranks rolls like PlusOne does (Settings > Fill in Gargul's +1 column)

## 1.3.0

- Taking master loot asks whether this raid counts +1s. If not, Gargul awards aren't logged and the roll window ranks by roll only. The answer is shared with the raid (people joining later too) and can be changed with /po raid yes|no or the button on the roll window
- Items handed to Gargul's disenchanter don't count unless that player rolled on them and won (the Disenchant button was already skipped)

## 1.2.0

- Officer notes removed again: Blizzard doesn't let addons write them, so 1.1.0 only got the action blocked
- Officers now also get every change by whisper, and hellos go to an online officer by whisper, so officers stay in sync even if guild addon messages don't get through
- /po who says whether guild addon messages get through

## 1.1.0

- +1s are kept in officer notes as MS:2,OS:1 (other text in the note is kept), so officers stay in sync through the guild roster even without addon messages
- Officer notes edited by hand are picked up as the new count
- Settings > Write to officer notes (and /po notes) for notes that fell behind
- Members who caught up from someone say hello again, so everyone online converges faster
- Needs everyone on 1.1.0: 1.0.0 clients don't sync with it

## 1.0.0

- MS +1 and OS +1 standings for the whole guild, synced between members
- Officers (chosen guild ranks plus a trusted list) can give, take back, undo and reset +1s
- Gargul awards logged automatically, following edits and deletions
- Roll window that ranks main spec before off spec, fewer +1s first, then the highest roll
- History with notes and undo, CSV export
- Changes made during boss fights are sent after the fight
