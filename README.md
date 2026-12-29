# PlusOne

Long-term **MS +1** and **OS +1** tracking and a **loot log** for a WoW Forever guild.

In guild raids PlusOne can also hand out master loot itself, without Gargul: in a **loot session** the master looter loots a corpse, rolls each item off (or sends it to the disenchanter), and PlusOne gives it straight to the winner. Officers log the items people receive automatically that way, or when they hand out loot with Gargul, or by hand (also for past raids). Each item can come with an MS or OS +1. Everyone in the guild with the addon sees the same standings and who won what, kept in sync over guild addon messages and whispers. When an item is up, a roll window ranks the rolls: raiders with the item on their TMB wishlist first, then main spec before off spec, fewer +1s first, then the highest roll.

Only guild members take part. Anyone outside the guild (pugs) is ignored everywhere: no +1s, no items logged, their rolls aren't listed.

## Install

Get it from CurseForge: search for PlusOne in the CurseForge app, or download the zip from PlusOne's CurseForge page and unzip it into `World of Warcraft/_forever_/Interface/AddOns`. +1s, the loot log and wishlists sync between 2.x and 3.x. Only the master looter needs 3.0 to run a loot session; raiders need it for the roll buttons that show their place in line.

## For everyone

**Minimap button:** left-click opens PlusOne; right-click for the loot window (and, for officers, the loot session button). Drag it around the minimap. `/po minimap` hides or shows it.

`/po` opens the window. It's built from Blizzard's own frames, with tabs along the bottom:

- **Standings:** everyone's MS and OS +1s, rank and the last item they got. Search by name, filter by your group, online members, max level characters (the default outside a group), the whole guild or only people with +1s. Click a column header to sort. Double-click a name to see their loot.
- **Loot:** every item logged, newest first: the day it was received, the item, who got it, MS or OS, and whether it came with a +1. Search by player or item, filter by date and by +1. Shift-click an item to link it.
- **History:** every change, with who made it and when, including undone entries (greyed out).
- **Settings**, **Data** and the **Export** buttons only show for those who can change +1s (see below).

**Roll window:** when the loot master opens rolls on an item (PlusOne's or Gargul's "You have 30 seconds to roll on [item]", or a raid warning like "roll MS/OS [item]"), a window pops up with the item, who called it and the time left, your +1s, whether it's on your wishlist, and your place in line for main spec and off spec. **Main spec** and **Off spec** roll the guild's ranges for you, so nobody rolls the wrong number; **Pass** closes it (and tells the loot master in a loot session). It goes away by itself when the roll ends. Drag it where you like. Typing `/roll`, `/roll 100` or `/roll 99` yourself works just as well. It doesn't come up for items you can't use (armor you can't wear, weapons your class can't use, other classes' tier tokens): in a loot session PlusOne tells the loot master you pass. Turn that off under Settings → **Skip items I can't use**.

People with Gargul or LootReserve get those addons' own roll windows, so they don't get this one as well. `/po buttons always` shows it anyway, `/po buttons never` turns it off, `/po buttons auto` goes back to the default, and `/po buttons test` shows a preview that doesn't roll. Right-clicking the window offers the same choices. It only appears in raids run by your own guild.

**Loot sessions:** when the master looter runs one, roll with PlusOne's roll window when an item is up. When the roll ends the raid is told who's first. If you tie for first, the window opens again for the tied players only: roll again, the higher reroll wins. If you win, the item goes straight into your bags.

**Wishlists (TMB):** an officer imports TMB (ThatsMyBis), pasted straight into PlusOne or through Gargul, and PlusOne shares the wishlists with the whole guild. The **Wishlists** tab shows who is next in line for each item: search by item or player, click a column header to sort by item or by player, and tick **Show received** to also see crossed-off wishes. Item tooltips list the first few in line, and the roll buttons tell you your own place. `/po wishlist [name or item]` opens the tab.

How it decides a main spec roll:

1. Raiders with the item on their wishlist go first. A higher place on their own list wins (their #1 beats someone's #3). Same place: fewer MS +1s, then the higher roll. You still roll MS to claim it.
2. Then everyone else who rolled MS: fewer MS +1s, then the higher roll.
3. Off spec rolls as before.

Wishlists are optional: officers can turn them off in Settings (**Use TMB wishlists**). Then rolls are ranked by +1s only, the Wishlists tab and the wishlist lines are hidden, and TMB imports aren't shared; the lists are kept for when they're turned back on.

Winning an item still gives an MS +1, and the item is crossed off your wishlist as soon as it's in the loot log (undoing the award puts it back). Only the Raider rank and above get wishlist priority, unless officers choose other ranks. Off-spec wishes and TMB's officer prio lists aren't used. In a raid that doesn't count +1s, wishlists don't count either: rolls are ranked by roll only.

**Rank priority** (off to start with): officers can make raiders go first, then trials, then alts. In Settings, **Rank priority on rolls** sets each guild rank as a raider, a trial or an alt, guild master and officers included. Main spec still comes before off spec, so an alt's main spec roll beats a raider's off spec roll. Within the same group it's fewer +1s, then the higher roll. Roll lists and **Post to raid** show "(Trial)" or "(Alt)" next to the name. In a raid that doesn't count +1s, rank doesn't count either.

`/po loot [name]` jumps to the loot log. The list updates by itself; if you were offline, you catch up a few seconds after logging in. `/po who` shows who else has PlusOne and whether their data matches yours.

## Who can change things

Only the Guild Master and the ranks chosen in Settings ("Who can add and change +1s"), plus anyone on the "Also allowed" list (say a raid leader of a lower rank), can add items and change +1s. They also get the Settings and Data tabs and the Export buttons (CSV of the loot log or the standings, for a spreadsheet). Everyone else only sees Standings, Loot and History. Only officer ranks can change the guild settings; raid leaders on the list see them read-only.

## For officers

- **Loot sessions** (Loot tab → **Loot session**, or `/po session`): hand out master loot with PlusOne in a guild group, instead of Gargul. Everything happens in one window: the items on the left, the picked item and its rolls on the right. The group uses master loot with you as master looter; if you lead the group, **Start session** sets that for you. Everyone in the group must be in the guild (use Gargul for pugs). **Start session** asks who disenchants if nobody is picked yet, and remembers them for next time.
  - Starting the session checks the raid's +1 data: anyone in the raid with changes you haven't seen (for example from another officer's raid) sends them over before the first roll. The loot window shows the check and warns if someone's data still differs.
  - Loot a corpse: everything the game leaves to the master looter (the loot threshold and up, so uncommon, rare and epic by default) shows up on the left, still to hand out first. Click one to see it on the right.
  - **Start roll** opens rolls with a raid warning and a timer (**Roll time**, 30 seconds to start with), counted down in chat for the last 5 seconds. **Stop roll** ends it early. The rolls are ranked as they come in (wishlist, then MS by fewest MS +1s, then OS by fewest OS +1s, then the roll), and rolls typed by hand count too: `/roll` or `/roll 100` is main spec, `/roll 99` off spec. Above the list you see who rolled, who passed (from PlusOne's Pass button) and who you're still waiting on, so you know when to stop. When the roll ends, the raid is told who's first.
  - **Award** gives the item straight from the corpse to the first (or the clicked) roll. Tick **MS +1** or **OS +1** under the rolls for a +1; with nothing ticked there's no +1 (quest items, recipes). The boxes start unticked for every item. **Disenchant** gives it to the disenchanter, logged as disenchanted with no +1. After each item the window moves on to the next one.
  - **Reroll tie:** when two or more are tied for first, only they roll again (15 seconds); their PlusOne opens the roll window for it, and the higher reroll wins.
  - **Loot session button:** a small floating button (drag it anywhere) opens and closes the loot window, and glows green while a session runs, with the number of items left. It doesn't start or end sessions. Hide it with a right-click or `/po lootbutton`, and bring it back from the minimap button.
  - **Forgot it on the corpse?** When someone won an item that's still on the corpse (you clicked Award away from it, or never clicked Award), PlusOne reminds you after a minute, and every two minutes until it's handed out, in the middle of your screen.
  - **Raid warnings:** roll calls go out as raid warnings when you're raid lead or assist, otherwise to raid chat. Starting a session tells you which.
  - **Two of the same item:** after the first copy is awarded, the second takes the same rolls without the winner, so the runner-up is first. The raid is told who's next.
  - An item is only logged once the game has handed it out. If it can't (full bags, too far away, not eligible), you're told why. If you closed the loot window first, the award waits until you loot the corpse again, or right-click the item to say whether it arrived.
  - Right-click an item to give it to anyone (with or without a +1) or to take it yourself: award it later and it goes on the **trade list**, and when the winner opens a trade with you, PlusOne puts the item in (bound items can be traded for two hours to anyone who could loot them).
  - **Loot now, roll later:** items you loot for yourself, with right-click → Take it myself or from the game's own loot window, aren't awarded: they stay on the list as in your bags. Roll and Award them whenever you like (they go on the trade list). The list shows what's still on a corpse first, then what's in your bags by the time left to trade it. If the session ends with items still in your bags, PlusOne reminds you.
  - Items you give to someone else from the game's own loot window are marked (with who got them) and not logged. Making someone else master looter, or `/po session stop`, ends the session.
- **TMB import:** Wishlists tab → **Import TMB...** (or `/po tmb`), paste the export from TMB (the Gargul export, as it is) and **Import**: the wishlists are shared with the guild. No Gargul needed.
- **TMB wishlists through Gargul:** importing TMB in Gargul shares its wishlists with the guild straight away (if you can change +1s). If Gargul got the data some other way, or PlusOne was off, use **From Gargul** on the Wishlists tab or `/po wishlist update`. The dropdown next to it chooses which ranks get priority (Raider and above to start with). PlusOne won't share a TMB list that's mostly players from outside the guild, for example one Gargul received in another guild's raid. `/po wishlist clear` removes the wishlists for everyone. Members who log in later catch up by themselves.
- **Gargul:** every item you award to a guild member is logged. It counts as a +1 only when you tick the **+1** box in Gargul's award window: an OS +1 when you also tick its offspec box, MS otherwise. Nothing ticked (a quest item, a recipe): logged without a +1. In a raid that doesn't count +1s, nothing gets a +1. Disenchants and bonus rolls are skipped, and so are items below the chosen quality. Editing an award in Gargul moves the item (and its +1) to the new winner; deleting it removes both.
- **Add Item** (Standings or Loot tab, right-click a name, or `/po item [name]`): pick a guild member, then shift-click or drag in the item, or type its ID or paste a Wowhead link. Pick the raid day (the arrows go back day by day), MS or OS, whether it counts as a +1, and an optional note. The window stays open after **Add**, so a whole past raid can be entered item after item. Items for a past day are filed under that day.
- **Starting +1s for someone new:** right-click them in Standings → **Bring up to the guild median...** shows the guild's median MS and OS +1s (the middle of everyone at max level whose rank counts as a raider or a trial, with or without +1s, so an unlucky raider on 0 counts too; alts don't count; halves rounded up), what they have now and what they'd get. **Give** adds it, with a note in History. Not announced in raid chat.
- **Change an item:** right-click it in the Loot tab: **Count as an MS +1** / **Count as an OS +1**, **Make it an OS (or MS) +1**, **Don't count as a +1**, or **Remove from the log**. Every change shows in History and can be undone there.
- **+1s by hand:** right-click a name in Standings (or select it and use **Change +1s...**) to give or take away an MS or OS +1, with or without a note. Or type `/po add <name> ms|os [note]` and `/po remove <name> ms|os`.
- **Roll window:** opens when Gargul starts a roll or a raid warning links an item, or with `/po roll [item]`. Pick a row and use **Give MS +1** / **Give OS +1**. If you then also award the item in Gargul, it isn't counted twice. Awarded it in Gargul first without ticking its +1 box? **Give MS +1** / **Give OS +1** turns that into the +1. **Post to raid** posts the top of the ranking. In a group led by someone outside the guild it doesn't pop up by itself, unless the master looter is in the guild.
- **Data tab: moving data by hand.** For an officer who won't be online with the rest of you. **Create export** turns everything their PlusOne has (items, +1 changes, undos, resets, guild settings) into one block of text; copy it and send it, for example in Discord (long text becomes a file there). Another officer pastes it into **Bring in data** and presses **Import**. Every change travels exactly as stored, so PlusOne adds only what it doesn't have yet: importing twice, or syncing with that officer later, never doubles anything. Only changes made by officers are taken, and an export from another guild is refused. Everyone else gets the new data by syncing. Also `/po data`.
- **Undo:** right-click any entry in History.
- **Reset:** History → **Reset +1s...** resets MS, OS or both for everyone, for example at a new raid phase. Items stay in the loot log. A reset can be undone too.
- **Raids that don't count:** when you take master loot, PlusOne asks whether this raid counts +1s. **Count +1s** also starts your loot session. Answer **No +1s** for a farm run or an alt raid: items are still logged, without +1s, and the roll window ranks by roll only. Everyone in the raid with PlusOne is told. Change it any time with `/po raid yes|no` or the dropdown on the roll window.
- **Disenchanting:** items sent with Gargul's Disenchant button are never logged. Neither are items handed to the player set as Gargul's disenchanter, unless they rolled on the item and won it.
- **Gargul's +1s, kept in sync:** PlusOne fills in Gargul's own +1 numbers for guild members, so Gargul's roll table shows them too (MS +1s for an MS roll, OS +1s for an OS roll). Changing a +1 with the arrows in Gargul's +1 window logs it in PlusOne. Ticking Gargul's +1 box when awarding doesn't count twice. If Gargul's +1s get cleared or replaced, PlusOne puts its numbers back. Turn this off in Settings if you'd rather manage Gargul's +1s yourself.

If you hand out loot with Gargul but can't change +1s in PlusOne, your awards aren't logged. An officer can add you to the "Also allowed" list.

## Guild settings

Shared with everyone, changed by officer ranks only:

- which ranks can add and change +1s, and who else is allowed
- the MS and OS roll ranges (default 1-100 and 1-99, the same as Gargul)
- the lowest item quality logged from Gargul
- whether TMB wishlists are used (on to start with)
- **Rank priority on rolls** (off to start with): each rank as a raider, trial or alt. Turning it on starts the rank called Raider and every rank above it as raiders, a rank with "trial" in its name as trials (or, without one, the rank just below Raider, like Member), and the rest as alts
- **Quiet raid chat** (off to start with): PlusOne posts only what players without the addon need: the roll call ("You have 30 seconds to roll on [item]"), a tie reroll, and who won ("Rai won [item] with 38 (MS +1)."). No countdown, Stop your rolls!, who's first, disenchants, +1 changes or raid +1 mode. Raiders with PlusOne still see it all in their own windows, and their roll window still closes when you stop a roll early

## How sync works

Every change is an entry in a shared log. Entries are never edited; an undo or reset is a new entry. Everyone ends up with the same standings and loot log whatever order entries arrive in.

- New entries go out on GUILD (and RAID) straight away, and by whisper to every online officer, so officers stay in sync even if guild addon messages don't get through.
- On login, and every 20 minutes, each client says hello with a short digest of its log. A member whose digest differs swaps the missing weeks with them by whisper.
- During boss fights the server holds back addon messages, so changes wait and go out after the fight.
- Entries only count when an officer made them, or when an officer passes them on.
- When officers can't be online at the same time, the Data tab moves the log as text (see For officers).
- Everyone needs the same major version: 2.x can't sync with 1.x. PlusOne tells you when someone has an older or newer one.

## Development

`lua5.1 tests/sim.lua .` runs an offline simulation of a guild of clients (sync, Gargul, rolls, roll buttons, TMB wishlists and import, loot sessions with master loot and trades, loot log, Add Item, the windows, lockdown, commands).

PlusOne includes [LibStub](https://www.wowace.com/projects/libstub) (public domain) and [LibDeflate](https://github.com/SafeteeWoW/LibDeflate) (zlib license, by Haoqian He) to read TMB's compressed export. Both are in `Libs/`, unchanged.

PlusOne doesn't use officer notes: Blizzard only lets its own interface write them.

Releases are built by GitHub Actions when a `v*` tag is pushed; see [docs/RELEASING.md](docs/RELEASING.md).
