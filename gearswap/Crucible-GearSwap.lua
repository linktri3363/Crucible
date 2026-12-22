--[[
Crucible-GearSwap.lua - the GearSwap half of Crucible (gear A/B testing).
Part of Crucible, by Linktri. MIT License.

HOW TO SET IT UP
  1. In game:  //cru install   (copies this file into Windower/addons/GearSwap/libs)
  2. Add this line near the top of your job lua (or a globals file every job uses):
         include('Crucible-GearSwap.lua')
  3. //gs reload
Works with Selindrile, Mote or no framework at all.

WHAT IT DOES
  While a Crucible test is running, the weapon skill or spell you're testing is done in set A or set B
  (Crucible says which one, and switches after every result). It goes on last, after all your normal
  gear rules. Everything else is left alone.
  * Weapons are never swapped (main, sub, range): changing them would cost you TP.
  * Nothing is swapped while a defense mode is on (Sel's F10 and friends), so your safety gear wins.
  * Weapon skills: the set goes on before the weapon skill. Spells: while casting (midcast).

Crucible talks to this file with  gs crucible <word>; this file answers with  cru <word>.
]]

local CRU = {test = nil, turn = 'A', wrapped = {}, slots = {}}
local SLOTS = {'ammo', 'head', 'neck', 'ear1', 'ear2', 'left_ear', 'right_ear', 'body', 'hands', 'ring1', 'ring2',
    'left_ring', 'right_ring', 'back', 'waist', 'legs', 'feet'}
local WEAPONS = {main = true, sub = true, range = true, ranged = true}
for _, s in ipairs(SLOTS) do CRU.slots[s] = true end
local ALL_SLOTS = {main = true, sub = true, range = true, ranged = true}
for _, s in ipairs(SLOTS) do ALL_SLOTS[s] = true end

local function say(text) add_to_chat(207, '[Crucible] ' .. text) end

local DATA = windower.windower_path .. 'addons/Crucible/data/'

-- Read the test Crucible wrote (data/test.lua in the Crucible folder)
local function read_test()
    local f = io.open(DATA .. 'test.lua', 'r')
    if not f then return nil end
    local text = f:read('*a')
    f:close()
    local chunk = loadstring(text)
    if not chunk then return nil end
    local ok, t = pcall(chunk)
    if not ok or type(t) ~= 'table' then return nil end
    return t
end

-- A set chosen in Crucible: {keys = {'precast', 'WS', 'Savage Blade'}} (a set in your lua) or {gear = {head = ...}}
local function resolve(choice)
    if type(choice) ~= 'table' then return nil end
    local set
    if choice.gear then
        set = choice.gear
    elseif choice.keys then
        set = sets
        for _, k in ipairs(choice.keys) do
            if type(set) ~= 'table' then return nil end
            set = set[k]
        end
    end
    if type(set) ~= 'table' then return nil end
    -- Copy without the weapon slots
    local out = {}
    for slot, item in pairs(set) do
        if CRU.slots[slot] and not WEAPONS[slot] then out[slot] = item end
    end
    -- set_combine'd sets keep their pieces in the table itself; plain tables too.
    return out
end

local function defense_on()
    local dm = state and state.DefenseMode
    return dm and dm.value and dm.value ~= 'None'
end

local function matches(spell)
    local t = CRU.test
    if not (t and t.active and spell) then return false end
    if t.job and player and player.main_job and t.job ~= player.main_job then return false end
    return spell.english == t.action or spell.name == t.action
end

-- Put the current set on. report = tell Crucible this use counts.
local function apply(spell, report)
    if not matches(spell) or defense_on() then return end
    local letter = CRU.turn == 'B' and 'B' or 'A'
    local set = resolve(CRU.test[letter])
    if not set then
        if report then say('Set ' .. letter .. ' was not found in this lua. Pick it again in Crucible.') end
        return
    end
    equip(set)
    if report then
        send_command('cru used ' .. letter .. ' ' .. tostring(player and player.tp or 0) .. ' ' .. tostring(spell.id or 0))
    end
end

local function is_ws(spell) return spell and (spell.type == 'WeaponSkill' or spell.action_type == 'Ability' and spell.prefix == '/weaponskill') end

-- Run after the lua's own precast / midcast, whatever framework it uses
local function wrap(name, after)
    local current = rawget(_G, name)
    if type(current) ~= 'function' or CRU.wrapped[name] == current then return end
    local w = function(spell, ...)
        local r = current(spell, ...)
        local ok, err = pcall(after, spell)
        if not ok then say('error: ' .. tostring(err)) end
        return r
    end
    CRU.wrapped[name] = w
    rawset(_G, name, w)
end

local function wrap_all()
    wrap('precast', function(spell) if is_ws(spell) then apply(spell, true) end end)
    wrap('midcast', function(spell)
        if is_ws(spell) then apply(spell, false)      -- some luas equip again at midcast; keep the test set on
        elseif spell and spell.action_type == 'Magic' then apply(spell, true) end
    end)
end

-- Every set in the lua, for Crucible's picker: data/sets_<JOB>.lua
local function dump_sets()
    local list, count = {}, 0
    local function is_gear(t)
        for k in pairs(t) do if ALL_SLOTS[k] then return true end end
        return false
    end
    local function walk(t, keys, depth, on_path)
        if depth > 7 or count > 4000 then return end
        local names = {}
        for k, v in pairs(t) do
            if type(k) == 'string' and type(v) == 'table' and not ALL_SLOTS[k] and k:sub(1, 1) ~= '_' then names[#names + 1] = k end
        end
        table.sort(names)
        for _, k in ipairs(names) do
            local v = t[k]
            if not on_path[v] then
                local path = {}
                for i, key in ipairs(keys) do path[i] = key end
                path[#path + 1] = k
                if is_gear(v) then
                    list[#list + 1] = path
                    count = count + 1
                end
                on_path[v] = true
                walk(v, path, depth + 1, on_path)
                on_path[v] = nil
            end
        end
    end
    walk(sets, {}, 1, {[sets] = true})
    local job = player and player.main_job or 'JOB'
    local f = io.open(DATA .. 'sets_' .. job .. '.lua', 'w')
    if not f then say('Could not write the set list. Is Crucible in Windower/addons/Crucible?') return end
    f:write('return {\n')
    for _, path in ipairs(list) do
        local parts = {}
        for i, k in ipairs(path) do parts[i] = string.format('%q', k) end
        f:write('{' .. table.concat(parts, ',') .. '},\n')
    end
    f:write('}\n')
    f:close()
    send_command('cru sets ' .. job .. ' ' .. #list)
end

local function load_test(quiet)
    wrap_all()
    CRU.test = read_test()
    if CRU.test then CRU.turn = CRU.test.turn == 'B' and 'B' or 'A' end
    if not quiet then
        send_command('cru gsready ' .. tostring(player and player.main_job or '') .. ' ' .. (CRU.test and CRU.test.active and 'on' or 'off'))
    end
end

register_unhandled_command(function(cmd, ...)
    if not cmd or cmd:lower() ~= 'crucible' then return false end
    local args = {...}
    local word = (args[1] or 'status'):lower()
    if word == 'load' then
        load_test(false)
    elseif word == 'turn' then
        CRU.turn = (args[2] or 'A'):upper() == 'B' and 'B' or 'A'
    elseif word == 'stop' then
        if CRU.test then CRU.test.active = false end
        send_command('cru gsready ' .. tostring(player and player.main_job or '') .. ' off')
    elseif word == 'sets' then
        dump_sets()
    else
        local t = CRU.test
        say(t and t.active and ('testing ' .. tostring(t.action) .. ', next use in set ' .. CRU.turn) or 'no test running')
    end
    return true
end)

-- Wrap now if precast/midcast already exist, and again once the lua has finished loading.
wrap_all()
if coroutine and coroutine.schedule then
    coroutine.schedule(function() load_test(true) end, 2)
end
