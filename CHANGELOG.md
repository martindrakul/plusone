# Changelog

## 3.10.2

- **Guild median: max level only.** **Bring up to the guild median...** counts raiders and trials at max level (with or without +1s), so characters still levelling don't pull the median down. The popup says "the middle of the N raiders and trials at max level"

## 3.10.1

- **Guild median from raiders and trials.** **Bring up to the guild median...** now takes the median from everyone whose rank counts as a raider or a trial (the Rank priority setting), with or without +1s. Alts don't count, and neither does level. Before, it was everyone at max level who had any +1s
- **Rank priority's starting point:** without a rank called Trial, the rank just below Raider (often Member) now starts as Trial instead of Alt

## 3.10.0

- **Rank priority on rolls.** Officers can make raiders go first, then trials, then alts (Settings → **Rank priority on rolls**, off to start with). Each guild rank is set as a raider, a trial or an alt, guild master and officers included. Turning it on starts the rank called Raider and every rank above it as raiders, a rank with "trial" in its name as trials, and the rest as alts. Main spec still comes before off spec, so an alt's MS roll beats a raider's OS roll; within the same group it's fewer +1s, then the higher roll. Roll lists, **Post to raid** and the "who's first" line show "(Trial)" or "(Alt)" next to the name, and the roll buttons' place in line counts rank too. Only in raids that count +1s. The setting syncs with the other guild settings; older versions ignore it
- **Starting +1s at the guild median.** Right-click someone in Standings → **Bring up to the guild median...** shows the guild's median MS and OS +1s, from everyone at max level who has any (halves round up, so a newcomer never starts ahead of the middle), what they have and what they'd get. **Give** tops them up, with a note in History, without announcing it in raid chat

## 3.9.0

- **Counting +1s starts the loot session.** When you take master loot and PlusOne asks whether this raid counts +1s, **Count +1s** now also starts your loot session. **No +1s** doesn't, so you can still use Gargul for a farm run
- **Give MS +1 / Give OS +1 after a Gargul award works.** An item awarded in Gargul without its +1 box ticked is logged without a +1. Clicking **Give OS +1** (or MS) in the roll window afterwards said the winner "already got this item" and gave nothing. Now that entry becomes the +1, of the kind you clicked, and it's announced like any other. The item is still logged once, and still tied to the Gargul award. Clicking again says they already got a +1 for this item
- **Loot log: pick MS or OS.** Right-clicking an item logged without a +1 now offers **Count as an MS +1** and **Count as an OS +1**, instead of one "Count as a +1" that kept whatever Gargul had it down as. A +1 can also be switched to the other kind with **Make it an OS (or MS) +1**

## 3.8.0

- **Won but still on the corpse? A reminder.** When someone won an item and it's still on the corpse (Award was clicked away from the corpse, or the roll ended with a clear winner and nobody clicked Award), the loot master gets a reminder after a minute, and every two minutes until it's handed out: "Rai won [item], but it's still on the corpse: loot it to hand it out!" It shows in the middle of the screen with the raid warning sound, only for the loot master
- **Raid warnings:** starting a loot session now says whether roll calls go out as raid warnings or, if you're not raid lead or assist, to raid chat. If the game refuses a raid warning, the roll call goes to raid chat instead, and PlusOne says why

## 3.7.0

- **No roll window for items you can't use:** armor you can't wear (like plate on a mage), weapons your class can't use, other classes' tier tokens, or a level or profession you don't have. PlusOne reads the red text in the item's tooltip, the same way the game shows it. In a loot session your PlusOne tells the loot master you pass, so they aren't left waiting on you. You can still /roll for it yourself. Turn it off under Settings → Skip items I can't use, or by right-clicking the roll window

## 3.6.1

- **Max level filter in Standings**, and it's the default outside a group (instead of the whole guild). In a group it still shows your group first. Max level is the highest level in the guild

## 3.6.0

- **Raid chat without the "PlusOne:" label**, and the winner line now says the roll: "Rai won [item] with 38 (MS +1)."
- **Quiet raid chat** (guild setting, off by default): only the roll call, a tie reroll and who won are posted, for players without the addon. Everything else (countdown, Stop your rolls!, who's first, disenchants, +1 changes) stays in PlusOne's own windows. Stopping a roll early still closes raiders' roll windows

## 3.5.0

- **Minimap button:** left-click opens PlusOne; right-click opens the loot window or shows/hides the loot session button. Drag it around the minimap. `/po minimap` hides or shows it
- **Loot it now, roll it later:** an item the master looter loots for themselves (from the game's own loot window too) is no longer treated as handed out. It stays on the list as in your bags, not awarded: roll it and Award it whenever you like, and it goes by trade. The list shows what's still on a corpse first, then what's in your bags by the time left to trade it, with that time. Ending the session reminds you of anything still in your bags. Items given to someone else from the game's window say who got them
- **Loot session button** (officers): a small floating button you can drag anywhere. Left-click opens or closes the loot window; it glows green while a session runs, with the number of items still to hand out. It can't start or end a session, so a stray click can't end one. Right-click or `/po lootbutton` hides it

## 3.4.0

- **Loot sessions in one window, like Gargul.** The items are on the left; the picked item is on the right with its rolls, ranked by wishlist and +1s as they come in, Start roll / **Stop roll** (ends it early), the MS +1 / OS +1 boxes, Award and Disenchant. After each item it moves on to the next one. The separate Rolls window no longer opens for the loot master
- **Rolls run 30 seconds** by default (a time you picked yourself is kept), and the last 5 seconds are counted down in chat
- **The raid is told who's first** when a roll ends (or that it's a tie, or that nobody rolled). You still click Award, so the +1 is yours to pick
- **Who's answered:** the loot window shows who rolled, who passed and who you're still waiting on, so you know when to stop early. Pass in PlusOne's roll window tells the loot master; rolls typed by hand (`/roll`, `/roll 100`, `/roll 99`) count as usual
- **Reroll tie:** when players tie for first, only they roll again. Their PlusOne opens the roll window for it; the higher reroll wins
- **Two of the same item:** the second copy takes the same rolls without the first winner, so the runner-up is first, and the raid is told
- **New roll window for raiders**, replacing the small loot-roll frame whose text got cut off: the item, who called it, a timer, your +1s, your wishlist place and where you stand for main and off spec, all readable, with Main spec / Off spec / Pass buttons
- **The disenchanter:** Start session asks who disenchants when nobody is picked, and remembers them for next time. Disenchant asks too if nobody is picked yet

## 3.3.0

- **Data tab: move PlusOne data by hand.** For an officer who won't be online with the rest of you for a while. **Create export** turns everything their PlusOne has (items, +1 changes, undos, resets, guild settings) into one block of text to send, for example in Discord. Another officer pastes it into **Bring in data** and presses **Import**: PlusOne adds only what it doesn't have yet, with every change exactly as it was made, so importing twice or syncing with that officer later never doubles anything. Only changes made by officers are taken; an export from another guild, or a cut-off one, is refused. The rest of the guild gets the new data by syncing. Only those who can change +1s see the tab. Also `/po data`

## 3.2.1

- **Fixed: syncing could stop completely.** PlusOne fingerprints its data to compare it with other players. When a fingerprint was above about 2.1 billion (it can go up to 4.3 billion), the game's number formatting refused it and PlusOne errored instead: no syncing, no "Who has PlusOne?" answer, and an empty Status on the Settings page. Anyone whose data happened to hit this stopped sending and receiving changes, including guild settings. Update and everyone catches up the next time they're online together

## 3.2.0

- **A +1 only when you pick one.** Quest items, recipes and anything else nobody should pay a +1 for were counted as MS +1s. Now:
  - **Loot sessions:** the roll window has **MS +1** and **OS +1** boxes above Award. Tick one for a +1; with nothing ticked, the winner gets the item without a +1. They start unticked for every item, and the loot window's **Award...** opens the roll window to pick
  - **Gargul:** an award counts as a +1 only when Gargul's **+1** box is ticked in its award window (an OS +1 with its offspec box ticked too). Unticked awards are still logged, without a +1. This works with "Keep Gargul's +1s in sync" turned off too

## 3.1.0

- **Loot sessions check the raid's +1 data first.** Starting a session (or reloading during one) asks every raider's PlusOne whether their data matches the master looter's, syncs with anyone whose data differs, and checks again. Changes you haven't seen yet, for example from another officer's raid, come in before the first roll. The loot window shows the check, and warns if someone's data still differs
- The README no longer links to the GitHub repository

## 3.0.0

- **Loot sessions: hand out master loot with PlusOne, no Gargul needed.** In a guild group the master looter starts a session from the new **PlusOne Loot** window (Loot tab → Loot session, or `/po session`). If you lead the group and aren't the master looter yet, PlusOne sets master loot with you as master looter
- Loot a corpse and everything the game leaves to the master looter (the loot threshold and up: uncommon, rare and epic, trash BoEs included) shows up in the window. For each item: **Roll** or **DE**
- **Roll** opens rolls with a raid warning and a timer ("Stop your rolls!" at the end). The roll window ranks them: wishlist first, then MS by fewest MS +1s, then OS by fewest OS +1s, then the roll. **Award** gives the item straight from the corpse to the winner, logged with the +1 of the spec they rolled
- **Disenchanter:** pick one when starting the session. **DE** (in the loot window or the roll window) gives an item to them, logged as disenchanted, without a +1 (and not crossed off their wishlist)
- An item is only logged once the game has handed it out. Full bags, someone too far away or not eligible: you're told why and nothing is logged. If the loot window closed before the game answered, the award waits until you loot the corpse again (or you confirm it from the item's menu)
- Right-click an item to give it to anyone, with or without a +1, or take it yourself and award it later: then it goes on the **trade list**, and when the winner opens a trade, PlusOne puts the item in
- Items handed out from the game's own loot window instead are marked, and not logged
- **Roll buttons show where you stand:** under MS / OS / Pass, raiders see whether the item is on their wishlist, their +1s, and their place in line for main spec and off spec
- Raiders don't need anything new for loot to reach them; with PlusOne 3 they get the roll buttons with their place in line during a session, Gargul installed or not
- Loot sessions are for guild groups only: with pugs in the group, use Gargul
- **Wishlists are optional:** a new guild setting, **Use TMB wishlists** (Settings, officer ranks). Turned off, rolls are ranked by +1s only, the Wishlists tab and wishlist lines are hidden, and TMB imports (in PlusOne or Gargul) aren't shared. The lists are kept, so turning it back on brings them back
- **Import TMB straight into PlusOne:** Wishlists tab → **Import TMB...** (or `/po tmb`), paste TMB's export as it is. Gargul isn't needed for wishlists any more ("From Gargul" still works)
- Disenchanted items show as **DE** in the loot log, its export and History
- PlusOne now includes LibStub and LibDeflate (to read TMB's compressed export)
- +1s, the loot log and wishlists still sync with 2.x

## 2.2.0

- **TMB wishlists:** when the loot master imports TMB (ThatsMyBis) in Gargul, PlusOne shares the wishlists with the whole guild. Members who log in later catch up by themselves. Works with 2.0 and 2.1 too: they simply don't see the wishlists
- **Wishlists come first for main spec:** raiders with the item on their wishlist go ahead of other MS rolls. A higher place on their own list wins, then fewer MS +1s, then the roll. They still roll MS to claim it, and winning still gives an MS +1. Off spec rolls and raids that don't count +1s are unchanged
- An item is crossed off a wishlist as soon as the player has received it (undoing the award puts it back)
- Only the Raider rank and above get wishlist priority. Officers can choose other ranks on the Wishlists tab
- New **Wishlists** tab: who is next in line for each item, by item or by player, with search and Show received
- Item tooltips list who is next in line, and the roll buttons show your own place ("Wishlist: #2 in line")
- The roll window has a **List** column and ranks wishlisters first. **Post to raid** includes their list place
- Off-spec wishes and TMB's officer prio lists aren't used. A TMB list that's mostly players from outside the guild isn't shared
- `/po wishlist [name or item]`, `/po wishlist update` and `/po wishlist clear`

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
