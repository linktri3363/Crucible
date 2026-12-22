--------------------------------------------------------------------------------------------------
-- ui.lua - Crucible's in-game window.
-- Part of Crucible, by Linktri. MIT License.
--
-- Top: what you're testing and the two sets. Click one to pick it from a list.
-- Middle: the results (or the list you're picking from). Mouse wheel scrolls it.
--------------------------------------------------------------------------------------------------
local ui = require('linkui')   -- shared window toolkit (copy of the LinkUI library)
local res = require('resources')

local UI = {}

local PAD, GAP, ROW_H = 8, 4, 22
local W = 600
local LBL_W = 64
local Y_TITLE, Y_ACT, Y_A, Y_B, Y_BTNS = 0, 28, 54, 80, 106
local Y_PANEL = Y_BTNS + ROW_H + GAP + 2
local LINES, LINE_H = 14, 17
local PANEL_H = LINES * LINE_H + 10
local Y_HELP = Y_PANEL + PANEL_H + GAP
local HELP_H = 56
local WRAP = 70          -- characters per line that fit this window at font size 10

local C = ui.palette({
	panel = {235, 22, 27, 38},
	a     = {255, 44, 66, 104},
	b     = {255, 92, 60, 40},
	row   = {255, 28, 34, 46},
	stop  = {255, 110, 48, 48},
})
local WHITE, DIM, GOLD, GREEN, RED, BLUE = ui.WHITE, ui.DIM, ui.GOLD, ui.GREEN, ui.RED, ui.BLUE
local A_COL, B_COL = '\\cs(130,185,255)', '\\cs(255,170,110)'

local ctx
local built = false
local panel_text
-- mode: 'results', 'history', 'pick_action', 'pick_A', 'pick_B'
local state = {open = false, mode = 'results', scroll = 0, related = true, items = {}}

local function help_visible() return ctx.settings.ui.show_instructions end
local function window_h() return help_visible() and (Y_HELP + HELP_H + PAD) or Y_HELP end
local function picking() return state.mode:sub(1, 5) == 'pick_' end

local render, wheel
local win = ui.window{
	pos = function() return ctx.settings.ui.pos end,
	save = function() ctx.settings:save() end,
	width = W,
	height = function() return window_h() end,
	font = function() return ctx.settings.ui.font, ctx.settings.ui.font_size end,
	title_h = ROW_H,
	render = function() render() end,
	on_wheel = function(x, y, delta) return wheel(x, y, delta) end,
}
local by_id = win.by_id
local function add(id, x, y, w, h, opts) return win:add(id, x, y, w, h, opts) end
local set_color = ui.set_color
local short = ui.short

--------------------------------------------------------------------------------------------------
-- Results text
--------------------------------------------------------------------------------------------------
local function commas(n) return ctx.commas(n) end

local function stat_line(letter, col, s)
	if s.n == 0 and s.misses == 0 then return col .. letter .. DIM .. '  no uses yet' end
	local line = ('%s%s%s  %d use%s  avg %s%s%s'):format(col, letter, WHITE, s.n, s.n == 1 and '' or 's', GOLD, commas(s.mean), WHITE)
	if s.n > 1 then line = line .. DIM .. ('  (low %s, best %s)'):format(commas(s.min), commas(s.max)) end
	if s.misses > 0 then line = line .. RED .. ('  %d miss%s'):format(s.misses, s.misses == 1 and '' or 'es') end
	return line
end

local function verdict_line(v)
	if v.state == 'wait' then
		return DIM .. ('Need %d more use%s before a verdict (%d per set).'):format(v.need, v.need == 1 and '' or 's', ctx.engine.MIN_USES)
	elseif v.state == 'close' then
		return WHITE .. 'Too close to call so far' .. DIM .. (' (%.1f%% apart). Keep going, or they really are about the same.'):format(v.pct)
	elseif v.state == 'leaning' then
		return GOLD .. ('Leaning %s: %.1f%% more damage.'):format(v.winner, v.pct) .. DIM .. ' Keep going to be sure.'
	end
	return GREEN .. ('%s wins: %.1f%% more damage.'):format(v.winner, v.pct)
end

-- plain = no color codes (for the chat log)
function UI.result_lines(plain)
	local E = ctx.engine
	local t = E.current()
	local L = {}
	if not t or not t.action then
		L[1] = WHITE .. 'Nothing to test yet. Click ' .. GOLD .. 'Action' .. WHITE .. ' to pick a weapon skill or spell,'
		L[2] = WHITE .. 'then pick set ' .. A_COL .. 'A' .. WHITE .. ' and set ' .. B_COL .. 'B' .. WHITE .. ', then ' .. GREEN .. 'Start' .. WHITE .. '.'
		L[3] = ''
		L[4] = DIM .. 'Weapon skills: the set goes on for the weapon skill. Spells: while casting.'
		L[5] = DIM .. 'Weapons are never swapped, and nothing is swapped while a defense mode (F10) is on.'
	else
		local status = t.active and (GREEN .. 'running' .. WHITE .. ', next use in set ' .. (t.turn == 'A' and A_COL or B_COL) .. t.turn)
			or (DIM .. 'stopped')
		L[#L + 1] = GOLD .. t.action .. DIM .. (t.kind == 'ws' and '  (weapon skill, ' or '  (spell, ') .. tostring(t.job) .. ')   ' .. status
		L[#L + 1] = A_COL .. 'A' .. WHITE .. ': ' .. (t.A.label or DIM .. 'not picked')
		L[#L + 1] = B_COL .. 'B' .. WHITE .. ': ' .. (t.B.label or DIM .. 'not picked')
		L[#L + 1] = ''
		local groups
		if t.kind == 'spell' then
			groups = {{'Not bursts', function(u) return not u.mb end}, {'Magic bursts', function(u) return u.mb end}}
		else
			groups = {{nil, nil}}
		end
		local shown = 0
		for _, g in ipairs(groups) do
			local a, b = E.stats(t.A, g[2]), E.stats(t.B, g[2])
			if g[1] == nil or a.n + b.n + a.misses + b.misses > 0 then
				shown = shown + 1
				if g[1] then L[#L + 1] = BLUE .. g[1] .. ':' end
				L[#L + 1] = stat_line('A', A_COL, a)
				L[#L + 1] = stat_line('B', B_COL, b)
				L[#L + 1] = verdict_line(E.verdict(a, b))
				if t.kind == 'ws' and a.n > 0 and b.n > 0 and math.abs(a.tp - b.tp) > 150 then
					L[#L + 1] = GOLD .. 'Heads up: ' .. WHITE .. ('A averaged %s TP and B %s. More TP = more damage, so check the TP rows.')
						:format(commas(a.tp), commas(b.tp))
				end
			end
		end
		if shown == 0 then L[#L + 1] = DIM .. 'No uses yet.' end
		if t.kind == 'ws' then
			local rows = {}
			for _, band in ipairs(E.BANDS) do
				local f = E.band_filter(band)
				local a, b = E.stats(t.A, f), E.stats(t.B, f)
				if a.n > 0 or b.n > 0 then
					rows[#rows + 1] = DIM .. ('  TP %-9s '):format(band[3]) .. A_COL .. 'A ' .. WHITE .. ('%s (%d)'):format(commas(a.mean), a.n) ..
						DIM .. '   ' .. B_COL .. 'B ' .. WHITE .. ('%s (%d)'):format(commas(b.mean), b.n)
				end
			end
			if #rows > 1 then
				L[#L + 1] = ''
				L[#L + 1] = BLUE .. 'By TP:'
				for _, r in ipairs(rows) do L[#L + 1] = r end
			end
		end
		if t.active and not ctx.gs.ready then
			L[#L + 1] = ''
			L[#L + 1] = RED .. 'GearSwap hasn\'t answered yet. If this stays, see //cru help (step 1: //cru install).'
		end
	end
	if plain then
		for i, l in ipairs(L) do L[i] = (l:gsub('\\cs%(%d+,%d+,%d+%)', ''):gsub('\\cr', '')) end
	end
	return L
end

local function history_lines()
	local E = ctx.engine
	local L = {GOLD .. 'Past tests' .. DIM .. ' (newest first, last ' .. E.HISTORY_MAX .. ' kept)'}
	local h = E.history()
	if #h == 0 then L[#L + 1] = DIM .. 'None yet. A test goes here when you pick a new action.' end
	for _, t in ipairs(h) do
		local a, b = E.stats(t.A), E.stats(t.B)
		local v = E.verdict(a, b)
		local result = v.state == 'wait' and (DIM .. 'not enough uses') or v.state == 'close' and (WHITE .. 'too close')
			or ((v.winner == 'A' and A_COL or B_COL) .. v.winner .. WHITE .. (' +%.1f%%'):format(v.pct) .. (v.state == 'leaning' and DIM .. ' (leaning)' or ''))
		L[#L + 1] = DIM .. os.date('%m/%d %H:%M', t.finished or t.started or 0) .. '  ' .. GOLD .. tostring(t.action) .. DIM .. ' ' .. tostring(t.job) .. '  ' .. result
		L[#L + 1] = DIM .. '    ' .. A_COL .. 'A ' .. WHITE .. short(t.A.label or '?', 30) .. DIM .. (' %s (%d)'):format(commas(a.mean), a.n) ..
			'  ' .. B_COL .. 'B ' .. WHITE .. short(t.B.label or '?', 30) .. DIM .. (' %s (%d)'):format(commas(b.mean), b.n)
	end
	return L
end

--------------------------------------------------------------------------------------------------
-- Picking lists
--------------------------------------------------------------------------------------------------
local function related_set(keys, t)
	local label = table.concat(keys, '.'):lower()
	local action = t and t.action and t.action:lower()
	if action and label:find(action, 1, true) then return 2 end
	if t and t.kind == 'ws' then
		return (keys[1] == 'precast' and keys[2] == 'WS') and 1 or 0
	end
	if t and t.kind == 'spell' then
		local sp
		for _, s in pairs(res.spells) do if s.en == t.action then sp = s break end end
		local skill = sp and res.skills[sp.skill] and res.skills[sp.skill].en:lower()
		if skill and label:find(skill, 1, true) then return 1 end
		if label:find('burst', 1, true) or label:find('nuke', 1, true) then return 1 end
	end
	return 0
end

local function build_items()
	local items = {}
	if state.mode == 'pick_action' then
		local last = ctx.last_action()
		if last then items[#items + 1] = {text = GOLD .. 'Last used: ' .. WHITE .. last.name, action = last.name} end
		for _, a in ipairs(ctx.actions()) do
			items[#items + 1] = {text = (a.kind == 'ws' and WHITE or BLUE) .. a.name .. DIM .. (a.kind == 'ws' and '  weapon skill' or '  spell'), action = a.name}
		end
	else
		local t = ctx.engine.current()
		local list = ctx.gs.sets or {}
		local scored = {}
		for i, keys in ipairs(list) do
			local score = related_set(keys, t)
			if not state.related or score > 0 then scored[#scored + 1] = {keys = keys, score = score, i = i} end
		end
		table.sort(scored, function(x, y)
			if x.score ~= y.score then return x.score > y.score end
			return x.i < y.i
		end)
		items[#items + 1] = {text = GOLD .. 'What you are wearing right now', wear = true}
		for _, s in ipairs(scored) do
			items[#items + 1] = {text = WHITE .. short(table.concat(s.keys, '.'), WRAP - 2), keys = s.keys}
		end
		if #list == 0 then
			items[#items + 1] = {text = DIM .. (ctx.gs.sets_job and 'GearSwap sent no sets.' or 'Asking GearSwap for your sets...')}
		end
	end
	state.items = items
end

local function open_picker(mode)
	state.mode, state.scroll = mode, 0
	if mode ~= 'pick_action' and ctx.gs.sets_job ~= ctx.job() then ctx.ask_sets() end
	render()
end

local function click_row(i)
	local item = state.items[state.scroll + i]
	if not item then return end
	if state.mode == 'pick_action' and item.action then
		state.mode = 'results'
		ctx.pick_action(item.action)
		local t = ctx.engine.current()
		if t and not t.A.choice then open_picker('pick_A') return end
	elseif state.mode == 'pick_A' or state.mode == 'pick_B' then
		local letter = state.mode:sub(-1)
		if item.wear then ctx.wear(letter)
		elseif item.keys then ctx.choose(letter, {keys = item.keys}, table.concat(item.keys, '.'))
		else return end
		local t = ctx.engine.current()
		if letter == 'A' and t and not t.B.choice then open_picker('pick_B') return end
		state.mode = 'results'
	end
	state.scroll = 0
	render()
end

--------------------------------------------------------------------------------------------------
-- Build & render
--------------------------------------------------------------------------------------------------
local function build()
	if built then return end
	built = true
	add('bg', 0, 0, W, 10, {color = C.window, label = false})
	add('title', 0, Y_TITLE, W, ROW_H, {color = C.bar, text = 'Crucible'})
	add('otbtn', W - 86, Y_TITLE + 2, 30, ROW_H - 4, {text = 'Btn', on_click = function()
		UI.set_button(ctx.settings.ui.show_button == false) end})
	add('helpbtn', W - 52, Y_TITLE + 2, 22, ROW_H - 4, {text = '?', text_dy = 1, on_click = function()
		ctx.settings.ui.show_instructions = not ctx.settings.ui.show_instructions
		ctx.settings:save(); render() end})
	add('close', W - 26, Y_TITLE + 2, 22, ROW_H - 4, {text = 'X', text_dy = 1, on_click = function() UI.close() end})

	local x2 = PAD + LBL_W + GAP
	local wide = W - x2 - PAD - 90 - GAP
	add('l_act', PAD, Y_ACT, LBL_W, ROW_H, {color = C.window, text = GOLD .. 'Action'})
	add('act', x2, Y_ACT, wide, ROW_H, {text = '', on_click = function() open_picker('pick_action') end})
	add('lastbtn', x2 + wide + GAP, Y_ACT, 90, ROW_H, {text = 'Last used', on_click = function()
		local last = ctx.last_action()
		if last then ctx.pick_action(last.name); local t = ctx.engine.current(); if t and not t.A.choice then open_picker('pick_A') return end
		else ctx.err('Use a weapon skill or spell first.') end
		render() end})
	for _, l in ipairs({{'A', Y_A, A_COL}, {'B', Y_B, B_COL}}) do
		local letter, y, col = l[1], l[2], l[3]
		add('l_' .. letter, PAD, y, LBL_W, ROW_H, {color = C.window, text = col .. 'Set ' .. letter})
		add('set' .. letter, x2, y, wide, ROW_H, {text = '', on_click = function() open_picker('pick_' .. letter) end})
		add('wear' .. letter, x2 + wide + GAP, y, 90, ROW_H, {text = 'Wear now', on_click = function() ctx.wear(letter); render() end})
	end

	local btns = {
		{'b_go', '', function()
			local t = ctx.engine.current()
			if t and t.active then ctx.stop() else ctx.start() end
			state.mode = 'results'; render() end},
		{'b_swap', 'Swap A/B', function() windower.send_command('cru swap') end},
		{'b_reset', 'Reset', function() windower.send_command('cru reset') end},
		{'b_print', 'Print', function() windower.send_command('cru print') end},
		{'b_hist', 'History', function() state.mode = state.mode == 'history' and 'results' or 'history'; state.scroll = 0; render() end},
	}
	local bw = math.floor((W - 2 * PAD - (#btns - 1) * GAP) / #btns)
	for i, b in ipairs(btns) do
		add(b[1], PAD + (i - 1) * (bw + GAP), Y_BTNS, bw, ROW_H, {text = b[2], on_click = b[3],
			visible = function() return not picking() end})
	end
	-- While picking: the same row becomes the list controls
	local pbw = math.floor((W - 2 * PAD - GAP) / 2)
	add('p_filter', PAD, Y_BTNS, pbw, ROW_H, {text = '', visible = function() return picking() and state.mode ~= 'pick_action' end,
		on_click = function() state.related = not state.related; state.scroll = 0; render() end})
	add('p_cancel', PAD + pbw + GAP, Y_BTNS, pbw, ROW_H, {text = 'Cancel', visible = picking,
		on_click = function() state.mode = 'results'; state.scroll = 0; render() end})

	add('panel', PAD, Y_PANEL, W - 2 * PAD, PANEL_H, {color = C.panel, label = false})
	panel_text = win:add_text('panel_text', PAD + 6, Y_PANEL + 5).label
	for i = 1, LINES do
		add('row' .. i, PAD + 2, Y_PANEL + 4 + (i - 1) * LINE_H, W - 2 * PAD - 4, LINE_H - 1,
			{color = C.row, text = '', text_dy = 1, visible = function() return picking() and state.items[state.scroll + i] ~= nil end,
			 on_click = function() click_row(i) end})
	end

	add('help', PAD, Y_HELP, W - 2 * PAD, HELP_H, {color = C.help, size = ctx.settings.ui.font_size - 1, visible = help_visible, text =
		DIM .. 'Pick an ' .. GOLD .. 'Action' .. DIM .. ', then set ' .. A_COL .. 'A' .. DIM .. ' and set ' .. B_COL .. 'B' .. DIM ..
		' (a set from your lua, or Wear now), then Start and fight.\n' ..
		'Each use goes in the other set. Test both on the same kind of mob with the same buffs.\n' ..
		'Needs Crucible-GearSwap.lua in your lua (//cru install). Mouse wheel scrolls. ? hides this.'})
end

render = function()
	if not state.open then return end
	local t = ctx.engine.current()
	by_id.bg.box:size(W, window_h())

	local gs_txt = ctx.gs.ready and (GREEN .. 'GearSwap linked') or (DIM .. 'GearSwap: not linked yet')
	by_id.title.label:text(WHITE .. 'Crucible  ' .. DIM .. '- gear A/B tester    ' .. gs_txt)

	win:set_text('act', t and t.action and (GOLD .. t.action .. DIM .. (t.kind == 'ws' and '  weapon skill' or '  spell')) or (DIM .. 'Click to pick a weapon skill or spell'))
	set_color(by_id.act, state.mode == 'pick_action' and C.active or win:hover_color(by_id.act))
	for _, letter in ipairs({'A', 'B'}) do
		local s = t and t[letter]
		win:set_text('set' .. letter, s and s.label and (WHITE .. short(s.label, 60)) or (DIM .. 'Click to pick set ' .. letter))
		set_color(by_id['set' .. letter], state.mode == 'pick_' .. letter and C.active or
			(t and t.active and t.turn == letter) and (letter == 'A' and C.a or C.b) or win:hover_color(by_id['set' .. letter]))
	end

	local running = t and t.active
	win:set_text('b_go', running and (WHITE .. 'Stop') or (GREEN .. 'Start'))
	set_color(by_id.b_go, running and C.stop or (ctx.engine.ready() and C.go or C.disabled))
	win:set_text('p_filter', state.related and (WHITE .. 'Showing: related sets ' .. DIM .. '(click for all)') or (WHITE .. 'Showing: all sets ' .. DIM .. '(click for related)'))

	local lines
	if picking() then
		build_items()
		local maxs = math.max(0, #state.items - LINES)
		if state.scroll > maxs then state.scroll = maxs end
		for i = 1, LINES do
			local item = state.items[state.scroll + i]
			if item then
				win:set_text('row' .. i, item.text)
				set_color(by_id['row' .. i], win.hovered == ('row' .. i) and C.hover or C.row)
			end
		end
		panel_text:text('')
	else
		local raw = state.mode == 'history' and history_lines() or UI.result_lines(false)
		lines = {}
		for _, l in ipairs(raw) do
			local wrapped = ui.wrap(l, WRAP)
			for w in (wrapped .. '\n'):gmatch('(.-)\n') do lines[#lines + 1] = w end
		end
		local room = #lines > LINES and LINES - 1 or LINES
		local maxs = math.max(0, #lines - room)
		if state.scroll > maxs then state.scroll = maxs end
		local view = {}
		for i = state.scroll + 1, math.min(#lines, state.scroll + room) do view[#view + 1] = lines[i] end
		if maxs > 0 then view[#view + 1] = DIM .. ('[lines %d-%d of %d - mouse wheel for more]'):format(state.scroll + 1, state.scroll + room, #lines) end
		panel_text:text(table.concat(view, '\n'))
	end
	set_color(by_id.b_hist, state.mode == 'history' and C.active or win:hover_color(by_id.b_hist))

	win:set_text('otbtn', (ctx.settings.ui.show_button ~= false and GOLD or DIM) .. 'Btn')
	win:apply_visibility()
end

--------------------------------------------------------------------------------------------------
-- Public
--------------------------------------------------------------------------------------------------
function UI.init(c) ctx = c end

local otb = ui.launcher{
	name = 'Crucible', label = 'Cru', default_x = 710,
	pos = function() return ctx and ctx.settings.ui.button end,
	set_pos = function(p) if ctx then ctx.settings.ui.button = p end end,
	enabled = function() return (ctx and ctx.settings and ctx.settings.ui.show_button ~= false) == true end,
	on_click = function() UI.toggle() end,
	save = function() if ctx then ctx.settings:save() end end,
}
function UI.button_refresh() otb:refresh() end
function UI.button_reset() otb:reset() end
function UI.set_button(on)
	ctx.settings.ui.show_button = on
	ctx.settings:save()
	otb:refresh()
	if state.open then render() end
end

function UI.open()
	build()
	state.open = true
	win:open()
	win:place()
	render()
end
function UI.close() state.open = false; win:close() end
function UI.toggle() if state.open then UI.close() else UI.open() end end
function UI.is_open() return state.open end
function UI.render() if ctx and state.open then render() end end
function UI.state() return state end
function UI.widget(id) return by_id[id] end   -- for tests
function UI.show_history()
	if not state.open then UI.open() end
	state.mode, state.scroll = 'history', 0
	render()
end

wheel = function(x, y, delta)
	local _, oy = win:origin()
	if y >= oy + Y_PANEL and y < oy + Y_PANEL + PANEL_H then
		state.scroll = math.max(0, state.scroll + (delta > 0 and -3 or 3))
		render()
		return true
	end
	return false
end

function UI.mouse(kind, x, y, delta)
	if otb:mouse(kind, x, y, delta) then return true end
	if not state.open then return false end
	return win:mouse(kind, x, y, delta)
end

return UI
