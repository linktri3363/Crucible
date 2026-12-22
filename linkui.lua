--[[
LinkUI: a small window toolkit for Windower 4 addons.
Shared by MacroBuilder, bluGuide, AutoControl and Forge, so their windows look and act the same:
a draggable title bar, buttons and boxes that light up under the mouse, click and right-click,
mouse-wheel scrolling, an on/off help panel, and typing into a box.

Each addon ships its own copy of this file. The master copy lives in the LinkUI repo; copy it over
when it changes. VERSION below says which copy you have.

Quick start:
	local ui = require('linkui')
	local win = ui.window{
		pos = function() return settings.pos end,        -- a table with x, y; dragging moves it
		save = function() settings:save() end,           -- called after a drag
		width = 400,
		height = function() return 300 end,              -- number or function
		font = function() return settings.font, settings.font_size end,
		render = render,                                 -- your draw function; called when the hovered widget changes
	}
	win:add('title', 0, 0, 400, 22, {color = ui.C.bar, text = 'My Addon'})
	win:add('close', 374, 2, 22, 18, {text = 'X', text_dy = 1, on_click = function() win:close() end})

	windower.register_event('mouse', function(kind, x, y, delta, blocked)
		if blocked then return end
		return win:mouse(kind, x, y, delta)
	end)
]]

local texts = require('texts')
local images = require('images')

local ui = {VERSION = '1.5.0'}

-- The small launcher buttons (Hub, EB2, SB, Trust, DI...) all use this size
ui.BUTTON_W, ui.BUTTON_H = 46, 20

--------------------------------------------------------------------------------------------------
-- Colors: {alpha, red, green, blue}
--------------------------------------------------------------------------------------------------
ui.C = {
	window   = {225, 16, 20, 28},
	bar      = {255, 34, 42, 60},
	button   = {255, 46, 56, 78},
	hover    = {255, 72, 88, 120},
	active   = {255, 74, 96, 140},
	slot     = {255, 28, 34, 46},
	filled   = {255, 40, 52, 72},
	focus    = {255, 62, 82, 112},
	header   = {255, 38, 48, 66},
	entry    = {255, 30, 37, 50},
	track    = {255, 26, 32, 44},
	thumb    = {255, 80, 96, 128},
	help     = {230, 26, 32, 44},
	disabled = {255, 36, 40, 48},
	go       = {255, 52, 96, 64},
}

-- The shared colors plus your own: local C = ui.palette({drop = {255, 70, 110, 60}})
function ui.palette(extra)
	local t = {}
	for k, v in pairs(ui.C) do t[k] = v end
	for k, v in pairs(extra or {}) do t[k] = v end
	return t
end

-- Text color codes
ui.WHITE = '\\cs(235,235,235)'
ui.DIM   = '\\cs(150,158,172)'
ui.GOLD  = '\\cs(255,215,120)'
ui.GREEN = '\\cs(120,220,140)'
ui.RED   = '\\cs(255,120,120)'
ui.BLUE  = '\\cs(120,195,255)'

--------------------------------------------------------------------------------------------------
-- Text helpers
--------------------------------------------------------------------------------------------------
-- Cut to n characters, marking the cut with ~
function ui.short(s, n) s = s or ''; return #s <= n and s or (s:sub(1, n - 1) .. '~') end

-- Cut or pad with spaces to exactly n characters
function ui.pad(s, n) s = ui.short(s, n); return s .. string.rep(' ', n - #s) end

-- About how many characters fit in a box this wide at this font size. Measured in-game: Consolas
-- runs about 0.76 x the font size per character; 0.82 leaves a little room so lines never spill out.
ui.CHAR_W = 0.82
function ui.chars(width, font_size) return math.floor((width - 8) / (ui.CHAR_W * font_size)) end

local CODE = '\\cs%(%d+,%d+,%d+%)'

-- Length without color codes
function ui.visible_len(s) return #(s:gsub(CODE, ''):gsub('\\cr', '')) end

-- The color that is active at the end of s (starting from `current`)
function ui.last_color(s, current)
	for code in s:gmatch('(\\c[sr][^\\]*)') do
		current = code:match('^' .. CODE) or (code:sub(1, 3) == '\\cr' and '' or current)
	end
	return current
end

-- Word-wrap text with color codes to n visible characters per line, at most max_lines lines.
-- Each new line starts with the color that was active where it broke. \n starts a new line.
function ui.wrap(s, n, max_lines)
	local lines, color = {}, ''
	for para in (s .. '\n'):gmatch('(.-)\n') do
		local cur, len = color, 0
		for gap, word in para:gmatch('( *)([^ ]+)') do
			local wlen = ui.visible_len(word)
			local sep = len > 0 and gap or ''
			if len > 0 and len + #sep + wlen > n then
				lines[#lines + 1] = cur
				cur, len, sep = color, 0, ''
			end
			cur, len = cur .. sep .. word, len + #sep + wlen
			color = ui.last_color(word, color)
		end
		lines[#lines + 1] = cur
	end
	if max_lines and #lines > max_lines then
		lines[max_lines] = lines[max_lines] .. '~'
		for k = #lines, max_lines + 1, -1 do lines[k] = nil end
	end
	return table.concat(lines, '\n')
end

--------------------------------------------------------------------------------------------------
-- Key sets saved in settings: "a|b|c", or "none" when empty.
-- (An empty string can't be used: Windower's settings file reads an empty value back as a table.)
--------------------------------------------------------------------------------------------------
function ui.keyset_decode(raw)
	local t = {}
	if type(raw) ~= 'string' then return t end
	for key in raw:gmatch('[^|]+') do if key ~= 'none' then t[key] = true end end
	return t
end

function ui.keyset_encode(t)
	local keys = {}
	for k in pairs(t) do keys[#keys + 1] = k end
	table.sort(keys)
	return #keys > 0 and table.concat(keys, '|') or 'none'
end

--------------------------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------------------------
local Window = {}
Window.__index = Window

local function value(v, ...) if type(v) == 'function' then return v(...) end return v end

local windows = setmetatable({}, {__mode = 'k'})   -- every window, for re-centering labels

function ui.window(o)
	local win = setmetatable({o = o, list = {}, by_id = {}, open_ = false, hovered = nil,
		drag = nil, pressed = false}, Window)
	win.title_h = o.title_h or 22
	windows[win] = true
	return win
end

function Window:origin() local p = value(self.o.pos); return p.x, p.y end
function Window:width() return value(self.o.width) end
function Window:height() return value(self.o.height) end
function Window:font() local f, s = value(self.o.font); return f or 'Consolas', s or 10 end

function Window:text_settings(x, y, size)
	local font, fsize = self:font()
	return {
		pos = {x = x, y = y},
		bg = {visible = false},
		flags = {draggable = false},
		text = {font = font, size = size or fsize, red = 235, green = 235, blue = 235,
			stroke = {width = 1, alpha = 160, red = 0, green = 0, blue = 0}},
	}
end

-- Box opacity: window option `opacity` (0.2-1, number or function) scales every box's alpha. Text stays solid.
function Window:alpha(a)
	local o = value(self.o.opacity)
	if not o then return a end
	return math.floor(a * math.max(0.2, math.min(1, o)) + 0.5)
end

-- Add a box with an optional text label.
-- opts: color, text, size (font size), text_dy (label offset from the top, default 3), label = false (no text),
--       on_click, on_right, visible (bool or function(wdg)), data and kind (anything you want back later)
function Window:add(id, x, y, w, h, opts)
	opts = opts or {}
	local ox, oy = self:origin()
	local c = opts.color or ui.C.button
	local wdg = {id = id, x = x, y = y, w = w, h = h, color = c, on_click = opts.on_click, on_right = opts.on_right,
		visible = opts.visible, data = opts.data, kind = opts.kind, text_dy = opts.text_dy or 3,
		center = opts.center, text = opts.text or '', size = opts.size}
	wdg.box = images.new({pos = {x = ox + x, y = oy + y}, size = {width = w, height = h}, draggable = false,
		color = {alpha = self:alpha(c[1]), red = c[2], green = c[3], blue = c[4]}, texture = {fit = false}})
	if opts.label ~= false then
		wdg.label = texts.new(opts.text or '', self:text_settings(ox + x + 4, oy + y + wdg.text_dy, opts.size))
	end
	self.list[#self.list + 1] = wdg
	self.by_id[id] = wdg
	return wdg
end

-- A text with no box (for long multi-line areas)
function Window:add_text(id, x, y, opts)
	opts = opts or {}
	local ox, oy = self:origin()
	local wdg = {id = id, x = x, y = y, w = 0, h = 0, visible = opts.visible, text_only = true, text_dy = 0}
	wdg.label = texts.new(opts.text or '', self:text_settings(ox + x, oy + y, opts.size))
	self.list[#self.list + 1] = wdg
	self.by_id[id] = wdg
	return wdg
end

function Window:get(id) return self.by_id[id] end
function Window:widgets() return self.list end

function ui.set_color(wdg, c)
	if not wdg.box then return end
	wdg.box:color(c[2], c[3], c[4])
	wdg.box:alpha(c[1])
end
function Window:set_color(wdg, c)
	if not wdg.box then return end
	wdg.box:color(c[2], c[3], c[4])
	wdg.box:alpha(self:alpha(c[1]))
end

-- `base` normally; the hover color when the mouse is over this widget
function Window:hover_color(wdg, base) return self.hovered == wdg.id and ui.C.hover or (base or ui.C.button) end

function Window:set_text(id, s)
	local w = self.by_id[id]
	if w and w.label then
		w.label:text(s); w.text = s
		if w.center then w.measured = nil; self:move(w, w.x, w.y) end
	end
end

-- Size of a label's text in pixels. Windower only knows it once the text has been drawn, so until
-- then it's estimated from the length (color codes don't count).
local function label_size(win, wdg)
	local tw, th
	if wdg.label.extents then tw, th = wdg.label:extents() end
	if tw and tw > 0 and th and th > 0 then return tw, th, true end
	local _, fsize = win:font()
	fsize = wdg.size or fsize
	local plain = tostring(wdg.text or ''):gsub('\\cs%b()', ''):gsub('\\cr', '')
	return #plain * fsize * 0.75, fsize * 1.6, false
end

-- Move or resize a widget (positions are relative to the window)
function Window:move(wdg, x, y)
	wdg.x, wdg.y = x, y
	local ox, oy = self:origin()
	if wdg.box then wdg.box:pos(ox + x, oy + y) end
	if wdg.label then
		if wdg.center and not wdg.text_only then
			-- centered both ways in the box (opts.center = true)
			local tw, th, real = label_size(self, wdg)
			wdg.measured = real
			wdg.label:pos(ox + x + math.floor((wdg.w - tw) / 2 + 0.5), oy + y + math.floor((wdg.h - th) / 2 + 0.5))
		else
			wdg.label:pos(ox + x + (wdg.text_only and 0 or 4), oy + y + wdg.text_dy)
		end
	end
end

-- Centered labels placed from an estimate get re-placed once Windower has drawn them
function Window:recenter()
	if not self.open_ then return end
	for _, wdg in ipairs(self.list) do
		if wdg.center and not wdg.measured and wdg.label then self:move(wdg, wdg.x, wdg.y) end
	end
end

local next_recenter = 0
if windower and windower.register_event then
	windower.register_event('prerender', function()
		local t = os.clock()
		if t < next_recenter then return end
		next_recenter = t + 0.2
		for win in pairs(windows) do win:recenter() end
	end)
end
function Window:resize(wdg, w, h) wdg.w, wdg.h = w, h; if wdg.box then wdg.box:size(w, h) end end

-- Put every widget where it belongs after the window moved
function Window:place()
	for _, wdg in ipairs(self.list) do self:move(wdg, wdg.x, wdg.y) end
	if self.nav_refresh then self:nav_refresh() end
end

function Window:is_shown(wdg)
	if not self.open_ then return false end
	local v = wdg.visible
	if v == nil then return true end
	return value(v, wdg) ~= false
end

-- Show the widgets that should be visible, hide the rest. Call at the end of your render.
function Window:apply_visibility()
	for _, wdg in ipairs(self.list) do
		local show = self:is_shown(wdg)
		if wdg.box then if show then wdg.box:show() else wdg.box:hide() end end
		if wdg.label then if show then wdg.label:show() else wdg.label:hide() end end
	end
	if self.nav_refresh then self:nav_refresh() end
end

-- Remove every widget (to rebuild the layout)
function Window:clear()
	for _, wdg in ipairs(self.list) do
		if wdg.box then wdg.box:destroy() end
		if wdg.label then wdg.label:destroy() end
	end
	self.list, self.by_id, self.hovered = {}, {}, nil
	if self.nav_ring then for _, b in ipairs(self.nav_ring) do b:destroy() end; self.nav_ring = nil end
end

function Window:open() self.open_ = true; self:place() end
function Window:close()
	self.open_, self.drag, self.pressed, self.hovered = false, nil, false, nil
	for _, wdg in ipairs(self.list) do
		if wdg.box then wdg.box:hide() end
		if wdg.label then wdg.label:hide() end
	end
	if self.nav_ring then for _, b in ipairs(self.nav_ring) do b:hide() end end
end
function Window:is_open() return self.open_ end

function Window:inside(x, y)
	local ox, oy = self:origin()
	return x >= ox and x <= ox + self:width() and y >= oy and y <= oy + self:height()
end

-- The topmost clickable widget under the mouse
function Window:widget_at(x, y)
	local ox, oy = self:origin()
	for k = #self.list, 1, -1 do
		local wdg = self.list[k]
		if (wdg.on_click or wdg.on_right) and self:is_shown(wdg) and x >= ox + wdg.x and x <= ox + wdg.x + wdg.w
			and y >= oy + wdg.y and y <= oy + wdg.y + wdg.h then
			return wdg
		end
	end
	return nil
end

-- Center of a widget on screen (for tests)
function Window:center(id)
	local w = self.by_id[id]
	if not w then return nil end
	local ox, oy = self:origin()
	return ox + w.x + w.w / 2, oy + w.y + w.h / 2
end

local function redraw(self) if self.o.render then self.o.render() end end

-- Feed Windower's mouse event here. Returns true when the window used it (so the game ignores it).
-- Optional window options used here:
--   on_wheel(x, y, delta)  return true if you scrolled something
--   on_right(x, y)         right-click anywhere in the window that isn't on a widget with on_right
--   on_moved()             after the window was dragged (default: o.save)
function Window:mouse(kind, x, y, delta)
	if not self.open_ then return false end

	if kind == 0 then   -- move
		if self.drag then
			local p = value(self.o.pos)
			p.x, p.y = x - self.drag.dx, y - self.drag.dy
			self:place()
			if self.o.redraw_on_drag then redraw(self) end
			return true
		end
		local w = self:inside(x, y) and self:widget_at(x, y)
		local id = w and w.id or nil
		if id ~= self.hovered then
			local old = self.hovered
			self.hovered = id
			if self.o.on_hover then self.o.on_hover(id, old) end
			-- Optional: redraw_on_hover(new_id, old_id) returns false to skip a costly redraw
			if not self.o.redraw_on_hover or self.o.redraw_on_hover(id, old) then redraw(self) end
		end
		return false
	end

	if kind == 1 then   -- left down
		if not self:inside(x, y) then return false end
		self.pressed = true
		local ox, oy = self:origin()
		if y <= oy + self.title_h and not self:widget_at(x, y) then
			self.drag = {dx = x - ox, dy = y - oy}
		end
		return true
	end

	if kind == 2 then   -- left up
		if not self.pressed then return false end
		self.pressed = false
		if self.drag then
			self.drag = nil
			if self.o.on_moved then self.o.on_moved() elseif self.o.save then self.o.save() end
			return true
		end
		local w = self:widget_at(x, y)
		if w and w.on_click then w.on_click(w) end
		return true
	end

	if kind == 4 or kind == 5 then   -- right down / up
		if not self:inside(x, y) then return false end
		if kind == 4 then
			local w = self:widget_at(x, y)
			if w and w.on_right then w.on_right(w)
			elseif self.o.on_right then self.o.on_right(x, y, w) end
		end
		return true
	end

	if kind == 10 then   -- wheel
		if self:inside(x, y) and self.o.on_wheel then
			return self.o.on_wheel(x, y, delta) == true
		end
	end
	return false
end

--------------------------------------------------------------------------------------------------
-- Controller navigation: a gold ring shows which widget is "focused"; arrows move it, a press clicks it.
-- LinkUI doesn't read keys itself. One addon (the Hub) owns the controller and calls these, so a
-- press never clicks buttons in several addons at once.
--
--   win:nav_focus(id)      put the ring on a widget (any widget, even one with no click); nil removes it
--   win:nav_focused()      the focused widget's id, or nil
--   win:nav_first()        focus the top-left clickable widget
--   win:nav_move(dir)      'up' / 'down' / 'left' / 'right': move to the nearest clickable widget that way
--   win:nav_press()        click the focused widget (its on_click); returns true if it had one
-- Optional window option:
--   on_nav(dir, wdg)       called before moving; return true if you handled it (e.g. scrolled a list)
-- If the focused widget gets hidden (say Load turns into Unload), the ring moves to the nearest one.
--------------------------------------------------------------------------------------------------
ui.C.ring = {255, 255, 215, 120}
ui.NAV_RING = 2   -- ring thickness in pixels

function Window:nav_focusable(wdg)
	return wdg.on_click ~= nil and not wdg.text_only and self:is_shown(wdg)
end

function Window:nav_focused() return self.nav_id end

local function nav_ring(self)
	if self.nav_ring then return self.nav_ring end
	local c = ui.C.ring
	self.nav_ring = {}
	for k = 1, 4 do
		self.nav_ring[k] = images.new({pos = {x = 0, y = 0}, size = {width = 1, height = 1}, draggable = false,
			color = {alpha = c[1], red = c[2], green = c[3], blue = c[4]}, texture = {fit = false}})
	end
	return self.nav_ring
end

local function wcenter(w) return w.x + w.w / 2, w.y + w.h / 2 end

-- The nearest clickable widget to a point (window coordinates)
function Window:nav_nearest(cx, cy)
	local best, best_d
	for _, w in ipairs(self.list) do
		if self:nav_focusable(w) then
			local x, y = wcenter(w)
			local d = (x - cx) ^ 2 + (y - cy) ^ 2
			if not best_d or d < best_d then best, best_d = w, d end
		end
	end
	return best
end

-- Draw the ring where the focused widget is (or hide it). Called by place() and apply_visibility().
function Window:nav_refresh()
	local wdg = self.nav_id and self.by_id[self.nav_id]
	if self.nav_id and self.open_ and (not wdg or (not self:is_shown(wdg))) then
		-- it went away: move to the nearest one still shown
		local cx, cy = self.nav_cx or 0, self.nav_cy or 0
		wdg = self:nav_nearest(cx, cy)
		self.nav_id = wdg and wdg.id or nil
	end
	if not wdg or not self.open_ then
		if self.nav_ring then for _, b in ipairs(self.nav_ring) do b:hide() end end
		return
	end
	self.nav_cx, self.nav_cy = wcenter(wdg)
	local ox, oy = self:origin()
	local t = ui.NAV_RING
	local x, y, w, h = ox + wdg.x - t, oy + wdg.y - t, wdg.w + 2 * t, wdg.h + 2 * t
	local r = nav_ring(self)
	r[1]:pos(x, y);         r[1]:size(w, t)        -- top
	r[2]:pos(x, y + h - t); r[2]:size(w, t)        -- bottom
	r[3]:pos(x, y);         r[3]:size(t, h)        -- left
	r[4]:pos(x + w - t, y); r[4]:size(t, h)        -- right
	for _, b in ipairs(r) do b:show() end
end

function Window:nav_focus(id)
	-- a new ring each time, so it is drawn on top of widgets added since
	if self.nav_ring then for _, b in ipairs(self.nav_ring) do b:destroy() end; self.nav_ring = nil end
	self.nav_id = id
	local wdg = id and self.by_id[id]
	if wdg then self.nav_cx, self.nav_cy = wcenter(wdg) end
	self:nav_refresh()
end

function Window:nav_first()
	local best
	for _, w in ipairs(self.list) do
		if self:nav_focusable(w) and (not best or w.y < best.y or (w.y == best.y and w.x < best.x)) then best = w end
	end
	self:nav_focus(best and best.id or nil)
	return best ~= nil
end

-- Nearest widget in a direction: mostly that way, little sideways drift
function Window:nav_move(dir)
	if not self.open_ then return false end
	local cur = self.nav_id and self.by_id[self.nav_id]
	if not cur then return self:nav_first() end
	if self.o.on_nav and self.o.on_nav(dir, cur) then self:nav_refresh(); return true end
	local cx, cy = wcenter(cur)
	local best, best_s
	for _, w in ipairs(self.list) do
		if w ~= cur and self:nav_focusable(w) then
			local x, y = wcenter(w)
			local dx, dy = x - cx, y - cy
			local main, side
			if dir == 'up' then main, side = -dy, dx
			elseif dir == 'down' then main, side = dy, dx
			elseif dir == 'left' then main, side = -dx, dy
			else main, side = dx, dy end
			-- left/right stays in the same row: the other widget must overlap this one top-to-bottom
			local same_row = w.y < cur.y + cur.h and w.y + w.h > cur.y
			if main > 1 and (same_row or dir == 'up' or dir == 'down') then
				local s = main + 3 * math.abs(side)
				if not best_s or s < best_s then best, best_s = w, s end
			end
		end
	end
	if best then self:nav_focus(best.id); return true end
	return false
end

function Window:nav_press()
	local wdg = self.nav_id and self.by_id[self.nav_id]
	if wdg and wdg.on_click and self:is_shown(wdg) then wdg.on_click(wdg); return true end
	return false
end

--------------------------------------------------------------------------------------------------
-- Scroller: keeps a scroll position (one per key, e.g. per tab) and sizes a scroll bar thumb.
--   local sc = ui.scroller{count = function() return #rows end, visible = 24, step = 3, key = function() return tab end}
--------------------------------------------------------------------------------------------------
local Scroller = {}
Scroller.__index = Scroller

function ui.scroller(o)
	return setmetatable({o = o, pos = {}}, Scroller)
end

function Scroller:key() return value(self.o.key) or 1 end
function Scroller:visible() return value(self.o.visible) end
function Scroller:max() return math.max(0, value(self.o.count) - self:visible()) end
function Scroller:get() return math.min(self.pos[self:key()] or 0, self:max()) end
function Scroller:set(v) self.pos[self:key()] = math.max(0, math.min(self:max(), v)) end
function Scroller:reset() self.pos[self:key()] = 0 end
-- One wheel notch (Windower's delta: positive = up)
function Scroller:wheel(delta) self:set(self:get() + (delta > 0 and -1 or 1) * (self.o.step or 3)) end

-- Thumb position inside a track: returns y offset from the track top and height
function Scroller:thumb(track_h, min_h)
	min_h = min_h or 10
	local total, vis = value(self.o.count), self:visible()
	if total <= vis then return 0, track_h end
	local h = math.max(min_h, math.floor(track_h * vis / total))
	return math.floor((track_h - h) * self:get() / self:max()), h
end

--------------------------------------------------------------------------------------------------
-- Typing into a box. Feed Windower's keyboard event to input:key(dik, down).
--   local input = ui.text_input{max = 40, on_enter = function(text) ... end, on_change = render}
--   input:start('')   -- begin typing; input.text holds what's typed; input:active()
--------------------------------------------------------------------------------------------------
local KEYS = {[2] = {'1', '!'}, [3] = {'2', '@'}, [4] = {'3', '#'}, [5] = {'4', '$'}, [6] = {'5', '%'},
	[7] = {'6', '^'}, [8] = {'7', '&'}, [9] = {'8', '*'}, [10] = {'9', '('}, [11] = {'0', ')'},
	[12] = {'-', '_'}, [13] = {'=', '+'}, [26] = {'[', '{'}, [27] = {']', '}'}, [39] = {';', ':'},
	[40] = {"'", '"'}, [41] = {'`', '~'}, [51] = {',', '<'}, [52] = {'.', '>'}, [53] = {'/', '?'}, [57] = {' ', ' '},
	-- number pad
	[71] = {'7', '7'}, [72] = {'8', '8'}, [73] = {'9', '9'}, [75] = {'4', '4'}, [76] = {'5', '5'}, [77] = {'6', '6'},
	[79] = {'1', '1'}, [80] = {'2', '2'}, [81] = {'3', '3'}, [82] = {'0', '0'}}
for dik, ch in pairs({[16] = 'q', [17] = 'w', [18] = 'e', [19] = 'r', [20] = 't', [21] = 'y', [22] = 'u', [23] = 'i',
	[24] = 'o', [25] = 'p', [30] = 'a', [31] = 's', [32] = 'd', [33] = 'f', [34] = 'g', [35] = 'h', [36] = 'j', [37] = 'k',
	[38] = 'l', [44] = 'z', [45] = 'x', [46] = 'c', [47] = 'v', [48] = 'b', [49] = 'n', [50] = 'm'}) do
	KEYS[dik] = {ch, ch:upper()}
end
ui.KEYS = KEYS

local Input = {}
Input.__index = Input

function ui.text_input(o) return setmetatable({o = o, text = nil, shift = false}, Input) end
function Input:start(initial) self.text = initial or '' end
function Input:stop() self.text = nil end
function Input:active() return self.text ~= nil end

-- Returns true when the key was used (so the game doesn't get it)
function Input:key(dik, down)
	if dik == 42 or dik == 54 then self.shift = down end
	if self.text == nil then return false end
	if not down then return true end
	local o = self.o
	if dik == 1 then                                  -- Esc
		self.text = nil
		if o.on_cancel then o.on_cancel() end
	elseif dik == 28 or dik == 156 then               -- Enter
		local t = self.text
		self.text = nil
		if o.on_enter then o.on_enter(t) end
	elseif dik == 14 then                             -- Backspace
		self.text = self.text:sub(1, -2)
	elseif KEYS[dik] and #self.text < (o.max or 40) then
		self.text = self.text .. KEYS[dik][self.shift and 2 or 1]
	elseif dik ~= 42 and dik ~= 54 then
		return true
	end
	if o.on_change then o.on_change(self.text) end
	return true
end


--------------------------------------------------------------------------------------------------
-- Button dock: the launcher buttons of different addons (Hub, EB2, SB, Trust, DI...) snap to each
-- other's sides, tops and bottoms when you drop one near another. Addons can't see each other, so
-- each one writes where its button is to a small shared file next to the addon folders.
--
--   ui.dock.set(name, x, y, w, h)     record your button (call after building or moving it)
--   ui.dock.set(name)                 forget it (hidden, logout, unload)
--   x, y = ui.dock.snap(name, x, y, w, h)   where to put a button just dropped at x, y
--------------------------------------------------------------------------------------------------
ui.dock = {SNAP = 12, GAP = 4}

local function dock_file()
	return (windower and windower.addon_path or '') .. '../linkui_buttons.txt'
end

function ui.dock.read()
	local list = {}
	local f = io.open(dock_file(), 'r')
	if not f then return list end
	for line in f:lines() do
		local name, x, y, w, h = line:match('^(%S+)%s+(%-?%d+)%s+(%-?%d+)%s+(%d+)%s+(%d+)')
		if name then list[#list + 1] = {name = name, x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h)} end
	end
	f:close()
	return list
end

function ui.dock.set(name, x, y, w, h)
	if not name then return end
	local out, found = {}, false
	for _, b in ipairs(ui.dock.read()) do
		if b.name == name then
			found = true
			if x then out[#out + 1] = {name = name, x = x, y = y, w = w, h = h} end
		else
			out[#out + 1] = b
		end
	end
	if x and not found then out[#out + 1] = {name = name, x = x, y = y, w = w, h = h} end
	local f = io.open(dock_file(), 'w')
	if not f then return end
	f:write('-- LinkUI button dock: where each addon\'s button is, so they can snap together. Safe to delete.\n')
	for _, b in ipairs(out) do
		f:write(('%s %d %d %d %d\n'):format(b.name, math.floor(b.x + 0.5), math.floor(b.y + 0.5), b.w, b.h))
	end
	f:close()
end

-- The nearest snap within SNAP pixels (both ways): flush (GAP apart) beside another button with the tops lined up,
-- or above/below it with the left edges lined up. No snap in range = where it was dropped.
function ui.dock.snap(name, x, y, w, h, list)
	local T, G = ui.dock.SNAP, ui.dock.GAP
	local best, best_d
	local function consider(nx, ny)
		local d = math.abs(nx - x) + math.abs(ny - y)
		if math.abs(nx - x) <= T and math.abs(ny - y) <= T and (not best_d or d < best_d) then
			best, best_d = {nx, ny}, d
		end
	end
	for _, b in ipairs(list or ui.dock.read()) do
		if b.name ~= name then
			-- beside it (rows): tops lined up
			consider(b.x + b.w + G, b.y)
			consider(b.x - w - G, b.y)
			-- above / below it (columns): left edges lined up
			consider(b.x, b.y + b.h + G)
			consider(b.x, b.y - h - G)
		end
	end
	if best then return best[1], best[2] end
	return x, y
end

--------------------------------------------------------------------------------------------------
-- One-Touch Button: a ready-made launcher button (the same look as Hub, EB2, SB, Trust and DI).
-- Click to run on_click, drag to move it, drop it near another one-touch button to snap to it.
--
--   local otb = ui.launcher{
--       name = 'Forge', label = 'Forge',               -- dock name and the gold text on it
--       default_x = 510,                                -- starting spot in the row (y: above the compass)
--       pos = function() return settings.ui.button end, -- a table with x, y (or nil: start at default_x)
--       set_pos = function(p) settings.ui.button = p end,
--       enabled = function() return settings.ui.show_button ~= false end,
--       on_click = function() UI.toggle() end,
--       on_right = function() ... end,                 -- optional: right-click
--       save = function() settings:save() end,
--   }
--   otb:refresh()                       -- on load/login and after the setting changes (shown only in game)
--   if otb:mouse(kind, x, y, delta) then return true end   -- first thing in your mouse event
--   otb:reset()                         -- back to its starting spot
-- It hides itself on logout and leaves the dock on unload.
--------------------------------------------------------------------------------------------------
function ui.default_button_pos(x)
	local ws = windower and windower.get_windower_settings and windower.get_windower_settings() or {}
	return {x = x or 360, y = math.max(100, (ws.ui_y_res or 1080) - 340)}
end

-- Where a new button goes: at the end of the row most of your other buttons are in (wherever you've
-- moved them), or at its default spot if there are no others yet. A full row wraps to a new one below.
function ui.dock.free_spot(name, default_x)
	local d = ui.default_button_pos(default_x)
	local rows = {}
	for _, b in ipairs(ui.dock.read()) do
		if b.name ~= name then
			local r = rows[b.y] or {y = b.y, n = 0, right = -1e9, left = 1e9}
			r.n, r.right, r.left = r.n + 1, math.max(r.right, b.x + b.w), math.min(r.left, b.x)
			rows[b.y] = r
		end
	end
	local best
	for _, r in pairs(rows) do
		if not best or r.n > best.n or (r.n == best.n and r.y > best.y) then best = r end
	end
	if not best then return d end
	local x, y = best.right + ui.dock.GAP, best.y
	local ws = windower and windower.get_windower_settings and windower.get_windower_settings() or {}
	if ws.ui_x_res and x + ui.BUTTON_W > ws.ui_x_res then x, y = best.left, best.y + ui.BUTTON_H + ui.dock.GAP end
	return {x = x, y = y}
end

function ui.launcher(o)
	local L = {o = o, hover = false}
	local BW, BH = ui.BUTTON_W, ui.BUTTON_H
	local press
	local function pos()
		local p = o.pos and o.pos()
		local d = ui.default_button_pos(o.default_x)
		-- no spot yet, or still on its untouched default: join the end of your button row (once)
		if type(p) ~= 'table' or not tonumber(p.x) or p.x < -5000
		or (p.x == d.x and p.y == d.y and not p.placed) then
			p = ui.dock.free_spot(o.name, o.default_x)
			p.placed = true
			if o.set_pos then o.set_pos(p) end
			if o.save then o.save() end
		end
		return p
	end
	local function save() if o.save then o.save() end end
	local win
	win = ui.window{
		pos = pos, width = BW, height = BH, title_h = BH,
		font = function() return 'Consolas', 10 end,
		on_right = o.on_right and function() o.on_right() end or nil,
		on_moved = function()
			local p = pos()
			if press and math.abs(p.x - press.x) < 3 and math.abs(p.y - press.y) < 3 then
				p.x, p.y = press.x, press.y   -- a click, not a drag
				win:place()
				if o.on_click then o.on_click() end
			else
				p.x, p.y = ui.dock.snap(o.name, p.x, p.y, BW, BH)
				p.placed = true
				win:place()
				ui.dock.set(o.name, p.x, p.y, BW, BH)
				save()
			end
		end,
	}
	L.win = win

	function L:show()
		if win:is_open() then return end
		win:clear()
		win:add('b', 0, 0, BW, BH, {color = self.hover and ui.C.hover or ui.C.bar, text = ui.GOLD .. (o.label or o.name), center = true})
		win:open()
		win:apply_visibility()
		local p = pos()
		ui.dock.set(o.name, p.x, p.y, BW, BH)
	end

	function L:hide()
		if win:is_open() then win:close() end
		self.hover = false
		ui.dock.set(o.name)
	end

	function L:refresh()
		local info = windower and windower.ffxi and windower.ffxi.get_info and windower.ffxi.get_info()
		if (not o.enabled or o.enabled() ~= false) and info and info.logged_in then self:show() else self:hide() end
	end

	function L:is_shown() return win:is_open() end

	function L:reset()
		-- back to the end of your button row (or the default spot if there's no row)
		local p, d = pos(), ui.dock.free_spot(o.name, o.default_x)
		p.x, p.y, p.placed = d.x, d.y, true
		if win:is_open() then win:place(); ui.dock.set(o.name, p.x, p.y, BW, BH) end
		save()
	end

	function L:mouse(kind, x, y, delta)
		if not win:is_open() then return false end
		if kind == 1 then local p = pos(); press = {x = p.x, y = p.y} end
		if kind == 0 then
			local over = win:inside(x, y) or false
			if over ~= self.hover then
				self.hover = over
				local b = win:get('b')
				if b then win:set_color(b, over and ui.C.hover or ui.C.bar) end
			end
		end
		return win:mouse(kind, x, y, delta) == true
	end

	if windower and windower.register_event then
		windower.register_event('logout', function() L:hide() end)
		windower.register_event('unload', function() ui.dock.set(o.name) end)
	end
	return L
end

return ui
