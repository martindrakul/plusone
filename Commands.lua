-- Slash commands: /po and /plusone.

local _, ns = ...

local function help()
	ns.print("Commands:")
	local lines = {
		"/po - open or close the window",
		"/po loot [name] - who received what",
		"/po item [name] - add an item someone received, now or for a past raid (officers)",
		"/po roll [item] - open the roll window and start watching rolls",
		"/po stop - stop watching rolls",
		"/po buttons auto|always|never|test - MS / OS / Pass buttons when an item is up",
		"/po wishlist [name or item] - TMB wishlists: who is next in line",
		"/po wishlist update - share the TMB wishlists from Gargul (officers)",
		"/po tmb - paste a TMB export to share its wishlists (officers)",
		"/po session [start|stop] - loot session: hand out master loot with PlusOne",
		"/po lootbutton [show|hide] - the floating loot session button (officers)",
		"/po minimap [show|hide] - the minimap button",
		"/po de <name> - the loot session's disenchanter",
		"/po add <name> ms|os [note] - give a +1 (officers)",
		"/po remove <name> ms|os [note] - take a +1 back (officers)",
		"/po reset ms|os|all - reset +1s for everyone (officers)",
		"/po raid [yes|no] - does this raid count +1s? (officers)",
		"/po data - export or import PlusOne data by hand (officers)",
		"/po who - see who in the guild has PlusOne",
		"/po sync - compare with the guild now",
		"/po status - your role and sync state",
	}
	for _, l in ipairs(lines) do ns.print("  " .. l) end
end

-- "Moorwyn Stormgaard os for the cloak" -> "Moorwyn Stormgaard", "O", "for the cloak"
local function nameKindNote(rest)
	local words = {}
	for w in rest:gmatch("%S+") do words[#words + 1] = w end
	for i, w in ipairs(words) do
		local lw = w:lower()
		if (lw == "ms" or lw == "os") and i > 1 then
			local name = table.concat(words, " ", 1, i - 1)
			local note = table.concat(words, " ", i + 1)
			return ns.normalizeTyped(name), lw == "ms" and "M" or "O", note ~= "" and note or nil
		end
	end
	return nil
end

local function status()
	local role = ns.iAmEditor() and "an officer (you can change +1s)" or "a member (you can view, not change)"
	ns.print(("You are %s in %s."):format(role, ns.Guild.name or "no guild"))
	if not ns.Ledger.ready() then
		ns.print("Your guild hasn't loaded yet.")
		return
	end
	local n = ns.Ledger.digest()
	ns.print(("Ledger: %d entries, %d items logged. Messages waiting to send: %d."):format(n, #ns.Ledger.loot(), ns.Comm.pending()))
	local ms, os = ns.Ledger.counts(ns.myKey())
	ns.print(("Your own +1s: MS +%d, OS +%d."):format(ms, os))
	ns.print("Roll buttons: " .. ns.RollPopup.modeText() .. ".")
	local wl = ns.Wishlist.info()
	if not ns.Wishlist.enabled() then
		ns.print("Wishlists: turned off in the guild settings.")
	elseif wl and wl.entries > 0 then
		ns.print(("Wishlists: %d entries from %d players, shared by %s on %s."):format(
			wl.entries, wl.players, ns.UI.nameOf(wl.by), date("%d %b %Y", wl.at)))
	else
		ns.print("Wishlists: none yet.")
	end
	if ns.Comm.waitingForLockdown then ns.print("Addon messages are paused during this fight.") end
end

SLASH_PLUSONE1 = "/plusone"
SLASH_PLUSONE2 = "/po"
SlashCmdList["PLUSONE"] = function(input)
	input = ns.readable(input) and ns.trim(input) or ""
	local cmd, rest = input:match("^(%S+)%s*(.-)$")
	cmd = cmd and cmd:lower() or ""
	if cmd == "" then
		ns.UI.toggle()
	elseif cmd == "loot" then
		local key = rest ~= "" and ns.key(ns.normalizeTyped(rest)) or nil
		ns.UI.showLoot(key)
	elseif cmd == "item" or cmd == "additem" then
		local key = rest ~= "" and ns.key(ns.normalizeTyped(rest)) or nil
		ns.AddItem.open(key)
	elseif cmd == "roll" then
		local link = rest:match("|c[^|]*|Hitem:[^|]+|h%[[^%]]*%]|h|r") or rest:match("|Hitem:[^|]+|h%[[^%]]*%]|h")
		ns.Rolls.start(link, "manual")
		ns.RollWindow.show()
	elseif cmd == "stop" then
		ns.Rolls.stop()
	elseif cmd == "minimap" then
		local v = rest:lower()
		local show
		if v == "show" or v == "on" then show = true elseif v == "hide" or v == "off" then show = false
		else show = not ns.Buttons.minimapShown() end
		ns.Buttons.setMinimap(show)
	elseif cmd == "lootbutton" then
		local v = rest:lower()
		local show
		if v == "show" or v == "on" then show = true elseif v == "hide" or v == "off" then show = false
		else show = not ns.Buttons.lootButtonShown() end
		ns.Buttons.setLootButton(show)
	elseif cmd == "buttons" or cmd == "rollbuttons" then
		ns.RollPopup.command(rest)
	elseif cmd == "tmb" or cmd == "import" then
		if ns.Wishlist.enabled() then ns.UI.showTMBImport() else ns.print(ns.Wishlist.OFF) end
	elseif cmd == "data" then
		if ns.iAmEditor() then
			ns.UI.show()
			ns.UI.selectTab("data")
		else
			ns.print("Only those who can change +1s can export and import PlusOne data.")
		end
	elseif cmd == "session" or cmd == "ml" then
		local v = rest:lower()
		if v == "start" then
			ns.Session.start(ns.Session.disenchanter())
		elseif v == "stop" or v == "end" then
			ns.Session.stop()
		else
			ns.LootWindow.show()
		end
	elseif cmd == "de" or cmd == "disenchanter" then
		if rest == "" then
			local de = ns.Session.disenchanter()
			ns.print(de and ("Disenchanter: " .. ns.UI.nameOf(de) .. ".") or "No disenchanter picked.")
		elseif not ns.Session.isLootMaster() then
			ns.print("Start a loot session first (/po session).")
		else
			ns.Session.setDisenchanter(ns.key(ns.normalizeTyped(rest) or rest))
		end
	elseif cmd == "wishlist" or cmd == "wishlists" or cmd == "wl" then
		local v = rest:lower()
		if v == "update" then
			ns.Wishlist.updateFromGargul()
		elseif v == "clear" then
			ns.Wishlist.clear()
		else
			ns.UI.showWishlists(rest)
		end
	elseif cmd == "add" or cmd == "remove" then
		local name, kind, note = nameKindNote(rest)
		if not name then
			ns.print(("Usage: /po %s <name> ms|os [note]"):format(cmd))
			return
		end
		if cmd == "remove" then
			local ms, os = ns.Ledger.counts(ns.key(name))
			if (kind == "M" and ms or os) <= 0 then
				ns.print(("%s has no %s +1s to take back."):format(name, ns.kindLabel(kind)))
				return
			end
		end
		if ns.Actions.adjust(name, kind, cmd == "add" and 1 or -1, { note = note }) then
			local ms, os = ns.Ledger.counts(ns.key(name))
			ns.print(("%s now has MS +%d, OS +%d."):format(name, ms, os))
		end
	elseif cmd == "reset" then
		local which = rest:lower()
		local kind = (which == "ms" and "M") or (which == "os" and "O") or (which == "all" and "*") or nil
		if not kind then ns.print("Usage: /po reset ms|os|all") return end
		ns.UI.confirmReset(kind)
	elseif cmd == "raid" then
		local answer = rest:lower()
		if answer == "yes" or answer == "on" or answer == "count" then
			ns.Raid.choose(true)
		elseif answer == "no" or answer == "off" or answer == "free" then
			ns.Raid.choose(false)
		elseif ns.iAmEditor() and ns.inGroup() then
			ns.Raid.ask()
		elseif ns.inGroup() then
			ns.print(ns.Raid.counting() and "This raid counts +1s." or "This raid doesn't count +1s.")
		else
			ns.print("You're not in a group.")
		end
	elseif cmd == "who" then
		ns.Sync.who()
	elseif cmd == "sync" then
		ns.Sync.now()
	elseif cmd == "status" then
		status()
	elseif cmd == "debug" then
		ns.db.settings.debug = not ns.db.settings.debug
		ns.print("Debug messages " .. (ns.db.settings.debug and "on." or "off."))
	else
		help()
	end
end
