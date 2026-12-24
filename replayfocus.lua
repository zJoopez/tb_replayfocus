-- Created by joopez
-- Project: ReplayFocus v.1.1.0
-- Built for Toribash v.5.76
-- /ls replayfocus.lua
-- /ls replay_focus/replayfocus.lua (dev)

require("toriui.uielement")

-- Variables

local tempReplayName = "replayfocus-tmp"
local hookName = "replayfocus"
local fitHook = "replayfocus_fit" -- one draw2d after a replay loads (the cut has hookName's draw2d)
local minRange = 100

local ws = get_world_state()
local modname = get_game_rules().mod
local edited = false
local smc = nil
local waitingForModDownload = false

local replayBounds = {
    startFrame = 0,
    endFrame = minRange
}

-- UI toggles
local autoModLoading = false
local autoDefaultTextures = false
local autoRewinding = true
local autoSmc = false

-- Functions

---Atmo Play's props need the replay cache off: while it runs the cache is left to it
local function atmoPlayRuns()
    return ATMOPLAY ~= nil
end

---Where Focus and Cut are blocked, nil when they work: they need the replay cache, and rooms have none
---@return string?
local function blockedWhere(state)
    if state.game_type ~= 0 then return "in multiplayer" end
    if atmoPlayRuns() then return "with Atmo Play" end
end

---The last frame Focus can start at, 0 in replays shorter than minRange
local function lastStart()
    return math.max(0, ws.game_frame - minRange)
end

local function custom_echo(msg, color)
    if color < 10 then color = "0" .. color end
    echo("^" .. COLORS.BLOSSOM .. "[ReplayFocus] ^" .. color .. msg)
end

local function createTempReplay()
    runCmd("savereplay " .. tempReplayName)
end

-- the path under replay/: savereplay writes to my replays/ (the bare name failed: "Unable to open
-- replay/replayfocus-tmp.rpl")
local function openTempReplay()
    custom_echo("Opening temp replay: " .. tempReplayName, COLORS.ORANGE)
    open_replay("my replays/" .. tempReplayName .. ".rpl", 2)
end

local function setDefaultTextures()
    custom_echo("Auto-setting default textures", COLORS.GREEN)
    runCmd("lp 0 Tori")
    runCmd("lp 1 Uke")
end

local function customFindMod()
    modname = get_game_rules().mod
    return modname == "classic" or modname == "classic.tbm" or find_mod(modname)
end
local function customDownloadMod()
    waitingForModDownload = true
    local shortName = modname:match("([^/]+)$")
    custom_echo("Mod file not found, trying to load mod: " .. shortName, COLORS.RED)
    runCmd("dl " .. shortName:lower())
end

local function modCheck()
    if autoModLoading and not customFindMod() then
        customDownloadMod()
        return false
    end
    return true
end

local function textureCheck()
    if autoDefaultTextures then
        setDefaultTextures()
    end
end

local function setSmc(x)
    if (not autoSmc or smc == x) then return end
    smc = x
    runCmd("smc " .. x)
end

local function rewindIfOutOfBounds()
    if edited then
        createTempReplay()
        openTempReplay()
        edited = false
        return
    end
    local startFrame = math.min(replayBounds.startFrame, lastStart()) -- extra protection
    local currentFrame = ws.match_frame or 0
    if currentFrame < startFrame or currentFrame > replayBounds.endFrame then
        if get_replay_cache() == 0 then return end -- does nothing uncached
        rewind_replay_to_frame(startFrame)
        -- custom_echo("Replay out of bounds at frame " .. currentFrame .. ", rewinding to " .. startFrame,
        --     COLORS.VIOLET)
    end
end

-- Cut (docs/cut-plan.md): a replay file cut to a frame range, pure Lua. Frames renumbered from 0; the first frame gets
-- the state so far, since replays write only changes (joints, grips) and write a player's bodies only at some frames:
-- joints and grips merged, gone joints united, bodies from the file or the game (`bodies`). matchframes = length
local RplCut = {}

local CHANGES = { JOINT = true, XJOINT = true } -- joint / state pairs, only the changed joints
local SETS = { CRUSH = true, XCRUSH = true, FRACT = true, XFRACT = true } -- joints gone or broken: the union so far
local LAST = { EOBJ = true, EPOS = true, EQAT = true, ELINVEL = true, EANGVEL = true } -- objects: the last line
local RELAX = "4" -- a joint's state after its player loses a joint
-- a player's body state, written only at some frames
local BODY = { POS = true, QAT = true, LINVEL = true, ANGVEL = true, XPOS = true, XQAT = true, XLINVEL = true,
    XANGVEL = true }
RplCut.BODY = BODY

---@return string? keyword
---@return integer? index player, object or frame (CAM)
---@return string? data
local function split(line)
    local kw, idx, data = line:match("^(%S+) (%-?%d+);%s?(.*)$")
    return kw, tonumber(idx), data
end
RplCut.split = split

---@class RplBlock
---@field n integer frame
---@field data string the FRAME line after its ";" (scores)
---@field lines string[] the frame's other lines

---@class Rpl
---@field header string[]
---@field frames RplBlock[]
---@field cams { n: integer, data: string }[] camera keys, by frame
---@field players integer[] player indices (BOUT and body lines)

---@param lines string[]
---@return Rpl
function RplCut.parse(lines)
    local header, frames, cams, seen = {}, {}, {}, {}
    local block
    for _, line in ipairs(lines) do
        line = line:gsub("\r$", "")
        local kw, idx, data = split(line)
        if kw == "FRAME" then
            block = { n = idx, data = data, lines = {} }
            frames[#frames + 1] = block
        elseif kw == "CAM" then
            cams[#cams + 1] = { n = idx, data = data }
        elseif line:match("^#ENDFRAME") then
            -- the original's end, not the cut's
        else
            if (kw == "BOUT" or kw == "POS") and idx then seen[idx] = true end
            if block then block.lines[#block.lines + 1] = line else header[#header + 1] = line end
        end
    end
    table.sort(cams, function(a, b) return a.n < b.n end)
    local players = {}
    for p in pairs(seen) do players[#players + 1] = p end
    table.sort(players)
    return { header = header, frames = frames, cams = cams, players = players }
end

---Players whose body positions and turns the block writes
local function bodiesIn(block)
    local pos, has = {}, {}
    for _, line in ipairs(block.lines) do
        local p = tonumber(line:match("^POS (%d+);"))
        if p then pos[p] = true end
    end
    for _, line in ipairs(block.lines) do
        local p = tonumber(line:match("^QAT (%d+);"))
        if p and pos[p] then has[p] = true end
    end
    return has
end

---Keys like "JOINT 1" in a fixed order
local function sortedKeys(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b)
        local ka, ia = a:match("^(%S+) (%-?%d+)$")
        local kb, ib = b:match("^(%S+) (%-?%d+)$")
        if ka ~= kb then return ka < kb end
        return tonumber(ia) < tonumber(ib)
    end)
    return keys
end

local function sortedNumbers(t)
    local list = {}
    for n in pairs(t) do list[#list + 1] = n end
    table.sort(list)
    return list
end

---@class RplState
---@field joints table<string, table<integer, string>> "JOINT 0" -> joint -> state
---@field sets table<string, table<integer, boolean>> "CRUSH 1" -> joints
---@field grips table<integer, string[]> player -> { left, right } ("0": never set)
---@field lasts table<string, string> "EOBJ 3" -> line

---@return RplState
function RplCut.newState()
    return { joints = {}, sets = {}, grips = {}, lasts = {} }
end

---Adds a frame's lines to a state. A newly gone joint relaxes all the player's joints (the game does it unwritten)
---@param state RplState
function RplCut.apply(state, block)
    for _, line in ipairs(block.lines) do
        local kw, idx, data = split(line)
        if kw and CHANGES[kw] then
            local key = kw .. " " .. idx
            local t = state.joints[key] or {}
            state.joints[key] = t
            for j, s in data:gmatch("(%-?%d+)%s+(%-?%d+)") do t[tonumber(j)] = s end
        elseif kw and SETS[kw] then
            local key = kw .. " " .. idx
            local t = state.sets[key] or {}
            state.sets[key] = t
            local gone = false
            for j in data:gmatch("%-?%d+") do
                if not t[tonumber(j)] then gone = true end
                t[tonumber(j)] = true
            end
            if gone and (kw == "CRUSH" or kw == "XCRUSH") then
                local classic = state.joints["JOINT " .. idx] or {}
                state.joints["JOINT " .. idx] = classic
                for j = 0, 19 do classic[j] = RELAX end
                for j in pairs(state.joints["XJOINT " .. idx] or {}) do state.joints["XJOINT " .. idx][j] = RELAX end
            end
        elseif kw == "GRIP" then
            -- GRIP p; left right: 0 keeps the hand, 1 grips, 2 lets go
            local g = state.grips[idx] or { "0", "0" }
            state.grips[idx] = g
            local i = 0
            for v in data:gmatch("%d+") do
                i = i + 1
                if i <= 2 and v ~= "0" then g[i] = v end
            end
        elseif kw and LAST[kw] then
            state.lasts[kw .. " " .. idx] = line
        end
    end
end

---The state at the end of frames[1..last]
---@return RplState
function RplCut.stateAt(frames, last)
    local state = RplCut.newState()
    for i = 1, last or 0 do RplCut.apply(state, frames[i]) end
    return state
end

---Where a cut can start: the last recorded frame at or before `from` with every player's bodies (0 if none)
---@param rpl Rpl
---@return integer
function RplCut.startFor(rpl, from)
    local start = 0
    for _, block in ipairs(rpl.frames) do
        if block.n > from then break end
        local has = bodiesIn(block)
        local all = true
        for _, p in ipairs(rpl.players) do if not has[p] then all = false end end
        if all then start = block.n end
    end
    return start
end

---@param rpl Rpl
---@param from integer the first frame wanted
---@param to integer the first frame not wanted
---@param bodies (fun(player: integer): string[])? a player's body lines at `from` (from the game): the cut starts
---exactly there, the file's own body lines used where its frame at `from` has them. Without: from RplCut.startFor
---@param objects (fun(id: integer, line: string, own: boolean): string?)? an object's EOBJ line for the first frame,
---given its last written one; own: the file's frame at `from` has it (else it's from an earlier frame)
---@return string[]? lines
---@return integer|string start the frame the cut starts at, or why there's no cut
function RplCut.cut(rpl, from, to, bodies, objects)
    local frames = rpl.frames
    if #frames == 0 then return nil, "no frames" end
    for i = 2, #frames do
        if frames[i].n < frames[i - 1].n then return nil, "the frames go back partway (a restart)" end
    end
    local startN = bodies and from or RplCut.startFor(rpl, from)
    local length = to - startN
    if length <= 0 then return nil, "the end is before the start" end

    local out = {}
    for _, line in ipairs(rpl.header) do
        if line:match("^NEWGAME ") then
            line = line:gsub("^(NEWGAME %-?%d+;%s*)%d+", "%1" .. length, 1)
        end
        out[#out + 1] = line
    end

    local first = 0 -- blocks folded into the start frame
    if startN > 0 then
        for i, block in ipairs(frames) do
            if block.n <= startN then first = i end
        end
        local state = RplCut.stateAt(frames, first)
        -- the file's block at the start itself, if it has one
        local start = first > 0 and frames[first].n == startN and frames[first] or { lines = {} }
        local scores = first > 0 and frames[first].data or frames[1].data:gsub("%-?%d+", "0")
        out[#out + 1] = "FRAME 0; " .. scores
        -- gone joints before the joint states: a relax the game may do on them can't undo the states
        for _, key in ipairs(sortedKeys(state.sets)) do
            out[#out + 1] = key .. "; " .. table.concat(sortedNumbers(state.sets[key]), " ")
        end
        for _, key in ipairs(sortedKeys(state.joints)) do
            local pairs_ = {}
            for _, j in ipairs(sortedNumbers(state.joints[key])) do pairs_[#pairs_ + 1] = j .. " " .. state.joints[key][j] end
            out[#out + 1] = key .. "; " .. table.concat(pairs_, " ")
        end
        for _, p in ipairs(sortedNumbers(state.grips)) do
            local g = state.grips[p]
            if g[1] ~= "0" or g[2] ~= "0" then out[#out + 1] = "GRIP " .. p .. "; " .. g[1] .. " " .. g[2] end
        end
        local ownObjects = {}
        for _, line in ipairs(start.lines) do
            local id = line:match("^EOBJ (%-?%d+);")
            if id then ownObjects[tonumber(id)] = true end
        end
        for _, key in ipairs(sortedKeys(state.lasts)) do
            local line = state.lasts[key]
            local id = tonumber(key:match("^EOBJ (%-?%d+)$"))
            if objects and id then line = objects(id, line, ownObjects[id] == true) or line end
            out[#out + 1] = line
        end
        if bodies then
            -- line by line: a frame can write a player's QAT without the POS
            for _, p in ipairs(rpl.players) do
                local own = {}
                for _, line in ipairs(start.lines) do
                    local kw, idx = split(line)
                    if kw and BODY[kw] and idx == p then own[kw] = true end
                end
                for _, line in ipairs(bodies(p)) do
                    local kw = split(line)
                    if kw and not own[kw] then out[#out + 1] = line end
                end
            end
        end
        for _, line in ipairs(start.lines) do
            local kw = split(line)
            if not (kw and (CHANGES[kw] or SETS[kw] or LAST[kw] or kw == "GRIP")) then out[#out + 1] = line end
        end
    end

    for i = first + 1, #frames do
        local block = frames[i]
        if block.n >= to then break end
        out[#out + 1] = "FRAME " .. (block.n - startN) .. "; " .. block.data
        for _, line in ipairs(block.lines) do out[#out + 1] = line end
    end

    -- camera keys: the one in effect at the start moves to 0
    local camStart
    for _, cam in ipairs(rpl.cams) do
        if cam.n <= startN then camStart = cam end
    end
    if camStart then out[#out + 1] = "CAM 0; " .. camStart.data end
    for _, cam in ipairs(rpl.cams) do
        if cam.n > startN and cam.n < to then out[#out + 1] = "CAM " .. (cam.n - startN) .. "; " .. cam.data end
    end
    return out, startN
end


-- a new /ls replaces the running one: its window goes, so its cross can't remove this one's hooks
if REPLAY_FOCUS then pcall(REPLAY_FOCUS.quit) end
remove_hooks(hookName)
remove_hooks(fitHook)
local handle = {}
REPLAY_FOCUS = handle

-- UI
local windowHolder, windowWorkArea, windowMover = TBMenu:spawnMoveableWindow({
    x = 10,
    y = 100,
    w = 320,
    h = 395,
})

local content = windowWorkArea:addChild({
    pos = { 10, 15 },
    size = { windowWorkArea.size.w - 20, windowWorkArea.size.h - 20 },
}, true)

local rowHeight = 30
local height = 35
local function updateHeight(spacing)
    local y = height
    height = height + (spacing or rowHeight)
    return y
end

---@param parent UIElement? content when nil
local function spawnToggleEntry(label, initialState, onChange, parent)
    parent = parent or content
    local y = updateHeight()
    local labelView = parent:addChild({
        pos = { 0, y },
        size = { content.size.w - 55, 25 },
        bgColor = { 0, 0, 0, 0 }
    })
    labelView:addAdaptedText(true, label, nil, nil, FONTS.LMEDIUM, LEFTMID, 0.7)

    local toggleView = parent:addChild({
        pos = { content.size.w - 30, y },
        size = { 30, 25 }
    })
    TBMenu:spawnToggle2(toggleView, nil, initialState and 1 or 0, function(value)
        onChange(value == 1 or value == true)
    end)
end

local function prevNext()
    local mods = autoModLoading
    autoModLoading = false
    if not atmoPlayRuns() then set_option("replaycache", 0) end
    play_next_replay()
    if not atmoPlayRuns() then set_option("replaycache", 2) end
    play_prev_replay()
    autoModLoading = mods
end

-- Title
local titleView = content:addChild({
    size = { content.size.w, 30 },
    bgColor = { 0, 0, 0, 0 }
})
titleView:addAdaptedText(true, "ReplayFocus", nil, nil, FONTS.MEDIUM, CENTER, 0.9)

spawnToggleEntry("Mod Loading", autoModLoading, function(value)
    autoModLoading = value
    modCheck()
end)
spawnToggleEntry("Set Default Textures", autoDefaultTextures, function(value)
    autoDefaultTextures = value
    textureCheck()
end)
spawnToggleEntry("Auto SMC", autoSmc, function(value)
    smc = value and 0 or 1
    runCmd("smc " .. smc)
    autoSmc = value
end)

-- the Focus and Cut rows, hidden together where they're blocked. As big as content: their places count from its top
local focusRows = content:addChild({
    pos = { 0, 0 },
    size = { content.size.w, content.size.h },
    bgColor = { 0, 0, 0, 0 }
})
local focusRowsTop = height
spawnToggleEntry("Focus", autoRewinding, function(value)
    autoRewinding = value
end, focusRows)

-- Playback range heading
local rangeHeadingView = focusRows:addChild({
    pos = { 0, updateHeight(25) },
    size = { content.size.w, 25 },
    bgColor = { 0, 0, 0, 0 }
})
local function updateRangeHeading()
    rangeHeadingView:addAdaptedText(true, "Focus Frames: " .. replayBounds.startFrame .. " - " .. replayBounds.endFrame,
        nil, nil, FONTS.LMEDIUM, LEFTMID, 0.7)
end
updateRangeHeading()

-- Start Frame Slider
local sliderLabelView = focusRows:addChild({
    pos = { 5, height },
    size = { content.size.w - 5, 35 },
    bgColor = { 0, 0, 0, 0 }
})
sliderLabelView:addAdaptedText(true, "Start", nil, nil, FONTS.LMEDIUM, LEFTMID, 0.7)

local sliderView = focusRows:addChild({
    pos = { content.size.w / 4, height },
    size = { content.size.w * 0.75, 35 }
})

-- New UIElements always start shown, even under a hidden parent
local function matchParentVisibility(view)
    if not view.displayed then view:hide() end
end

local function spawnStartSlider()
    sliderView:kill(true)
    local maxFrame = lastStart()
    replayBounds.startFrame = math.min(replayBounds.startFrame, maxFrame) -- ensure start frame is not out of bounds on spawn
    local slider = TBMenu:spawnSlider2(sliderView, { x = 5, y = 5, w = sliderView.size.w - 10, h = 28 },
        replayBounds.startFrame, {
            minValue = 0,
            maxValue = math.max(1, maxFrame), -- the slider divides by its range
            maxValueDisp = maxFrame,
            decimal = 0,
            darkerMode = true
        }, function(value)
            if maxFrame == 0 then return end
            local currentOffset = math.max(minRange, replayBounds.endFrame - replayBounds.startFrame) -- maintain offset if end is already ahead, otherwise start moving end with start
            replayBounds.startFrame = math.floor(value)
            replayBounds.endFrame = replayBounds.startFrame + currentOffset

            updateRangeHeading()
        end)
    matchParentVisibility(sliderView)
    return slider
end
spawnStartSlider()
updateHeight()

-- End Frame Offset Slider
local endFrameLabelView = focusRows:addChild({
    pos = { 5, height },
    size = { content.size.w - 5, 35 },
    bgColor = { 0, 0, 0, 0 }
})
endFrameLabelView:addAdaptedText(true, "Frames", nil, nil,
    FONTS.LMEDIUM, LEFTMID, 0.7)

local endSliderView = focusRows:addChild({
    pos = { content.size.w / 4, height },
    size = { content.size.w * 0.75, 35 }
})
local function spawnEndSlider()
    endSliderView:kill(true)
    -- in bounds, and at least minRange long again after a shorter replay
    replayBounds.endFrame = math.min(math.max(replayBounds.endFrame, replayBounds.startFrame + minRange), ws.game_frame)
    local max = math.min(2000, ws.game_frame)                              -- upper limit for better usability
    local slider = TBMenu:spawnSlider2(endSliderView, { x = 5, y = 5, w = endSliderView.size.w - 10, h = 28 },
        replayBounds.endFrame - replayBounds.startFrame, {
            minValue = math.min(minRange, max - 1), -- below max: the slider divides by its range
            maxValue = max,
            maxValueDisp = max,
            darkerMode = true
        }, function(value)
            replayBounds.endFrame = replayBounds.startFrame + math.floor(value)
            updateRangeHeading()
        end)
    matchParentVisibility(endSliderView)
    return slider
end
spawnEndSlider()
updateHeight(40)

-- Cut: the focus range into a new replay in replay/my replays (docs/cut-plan.md)
local CUT_STEP = 0.006 -- physics step (s): a body's velocity is its move over one frame / this
local CUT_WAIT = 3 -- draws after a rewind before the game's bodies are the new frame's
local darker = TB_MENU_DEFAULT_DARKER_COLOR
local cutButton = focusRows:addChild({
    pos = { 0, height },
    size = { content.size.w, 26 },
    interactive = true,
    bgColor = darker,
    hoverColor = TB_MENU_DEFAULT_LIGHTER_COLOR,
    pressedColor = TB_MENU_DEFAULT_DARKEST_COLOR,
    inactiveColor = { darker[1], darker[2], darker[3], 0.4 },
    shapeType = ROUNDED,
    rounded = 4,
})
cutButton:addAdaptedText(false, "Cut to new replay", nil, nil, FONTS.LMEDIUM, CENTERMID, 0.7)
updateHeight(30)
local cutResult = focusRows:addChild({
    pos = { 0, height },
    size = { content.size.w, 20 },
    bgColor = { 0, 0, 0, 0 }
})
updateHeight(25)

local function setCutResult(text)
    cutResult:addAdaptedText(true, text, nil, nil, FONTS.LMEDIUM, CENTERMID, 0.6)
end

---w x y z of a body's turn (the replay's QAT order) from its rotation matrix
local function quatOf(r)
    local m00, m01, m02, m10, m11, m12, m20, m21, m22 = r.r0, r.r1, r.r2, r.r4, r.r5, r.r6, r.r8, r.r9, r.r10
    local tr = m00 + m11 + m22
    if tr > 0 then
        local s = math.sqrt(tr + 1) * 2
        return { 0.25 * s, (m21 - m12) / s, (m02 - m20) / s, (m10 - m01) / s }
    elseif m00 > m11 and m00 > m22 then
        local s = math.sqrt(1 + m00 - m11 - m22) * 2
        return { (m21 - m12) / s, 0.25 * s, (m01 + m10) / s, (m02 + m20) / s }
    elseif m11 > m22 then
        local s = math.sqrt(1 + m11 - m00 - m22) * 2
        return { (m02 - m20) / s, (m01 + m10) / s, 0.25 * s, (m12 + m21) / s }
    end
    local s = math.sqrt(1 + m22 - m00 - m11) * 2
    return { (m10 - m01) / s, (m02 + m20) / s, (m12 + m21) / s, 0.25 * s }
end

local getNumBodies = rawget(_G, "get_num_bodies") -- 5.78: extra bodies are 21+
local function readBodies(p)
    local t = {}
    for b = 0, (getNumBodies and getNumBodies(p) or 21) - 1 do
        local info = get_body_info(p, b)
        t[b] = { pos = { info.pos.x, info.pos.y, info.pos.z }, q = quatOf(info.rot) }
    end
    return t
end

---Angular velocity from the turn over one step, world: dq = q now x conj(q before); ODE turns by 2 vec(dq) / (w(dq) step)
local function turnRate(c, a)
    local w = a[1] * c[1] + a[2] * c[2] + a[3] * c[3] + a[4] * c[4]
    local x = -a[1] * c[2] + a[2] * c[1] - a[3] * c[4] + a[4] * c[3]
    local y = -a[1] * c[3] + a[2] * c[4] + a[3] * c[1] - a[4] * c[2]
    local z = -a[1] * c[4] - a[2] * c[3] + a[3] * c[2] + a[4] * c[1]
    if w < 0 then w, x, y, z = -w, -x, -y, -z end
    local s = 2 / (w * CUT_STEP)
    return x * s, y * s, z * s
end

---A player's body lines as the replay writes them, from the bodies at the frame and one frame before (the cache
---restores no velocities)
local function bodyLines(p, before, now)
    local k = { {}, {}, {}, {}, {}, {}, {}, {} } -- POS QAT LINVEL ANGVEL, then X* for extra bodies
    local function add(t, fmt, ...)
        for i = 1, select("#", ...) do t[#t + 1] = string.format(fmt, (select(i, ...))) end
    end
    for b = 0, #now do
        local n, q = now[b], before[b]
        local o = b < 21 and 0 or 4
        add(k[1 + o], "%.8f", n.pos[1], n.pos[2], n.pos[3])
        add(k[2 + o], "%.6f", n.q[1], n.q[2], n.q[3], n.q[4])
        add(k[3 + o], "%.6f", (n.pos[1] - q.pos[1]) / CUT_STEP, (n.pos[2] - q.pos[2]) / CUT_STEP,
            (n.pos[3] - q.pos[3]) / CUT_STEP)
        add(k[4 + o], "%.6f", turnRate(q.q, n.q))
    end
    local out = {}
    for i, kw in ipairs({ "POS", "QAT", "LINVEL", "ANGVEL", "XPOS", "XQAT", "XLINVEL", "XANGVEL" }) do
        if #k[i] > 0 then out[#out + 1] = kw .. " " .. p .. "; " .. table.concat(k[i], " ") end
    end
    return out
end

---An object's rotation with r0.. fields (get_obj_rot gives a flat list)
local function objectRot(id)
    local r = get_obj_rot(id)
    if type(r) ~= "table" or r.r0 then return r end
    return { r0 = r[1], r1 = r[2], r2 = r[3], r3 = r[4], r4 = r[5], r5 = r[6], r6 = r[7], r7 = r[8], r8 = r[9],
        r9 = r[10], r10 = r[11], r11 = r[12] }
end

local function readObjects(ids)
    local t = {}
    for id in pairs(ids) do
        local x, y, z = get_obj_pos(id)
        local r = objectRot(id)
        if x and type(r) == "table" then t[id] = { pos = { x, y, z }, q = quatOf(r) } end
    end
    return t
end

---An object's EOBJ line with the game's place, turn and velocities (fields: pos, w x y z, sides, linear velocity,
---angular velocity, the rest as last written)
local function objectLine(id, line, before, now)
    local b, n = before[id], now[id]
    local fields = {}
    for v in (line:match("; (.*)$") or ""):gmatch("%S+") do fields[#fields + 1] = v end
    if not (b and n) or #fields < 16 then return nil end
    local place = { n.pos[1], n.pos[2], n.pos[3], n.q[1], n.q[2], n.q[3], n.q[4] }
    for i = 1, 7 do fields[i] = string.format("%.8f", place[i]) end
    local ax, ay, az = turnRate(b.q, n.q)
    local vel = { (n.pos[1] - b.pos[1]) / CUT_STEP, (n.pos[2] - b.pos[2]) / CUT_STEP, (n.pos[3] - b.pos[3]) / CUT_STEP,
        ax, ay, az }
    for i = 1, 6 do fields[10 + i] = string.format("%.6f", vel[i]) end
    return "EOBJ " .. id .. "; " .. table.concat(fields, " ")
end

---The loaded mod's objects as its file sets them, by EOBJ id (file id - 1): sides, color, bounce, flag lines' values.
---savereplay of an older replay (VERSION 13, no object lines of its own) adds a line per object per frame with zeros
---for sides and color, and the game applies them: unseen, zero-size objects (falling through things)
---@return table<integer, table<string, string[]>>
local function modObjects()
    local name = tostring(get_game_rules().mod or "")
    if not name:match("%.tbm$") then return {} end -- classic: no objects
    local path = "../data/mod/" .. name
    if not Files.Exists(path) then
        local found = find_mod and find_mod(name)
        if type(found) ~= "string" or found == "" then return {} end
        path = "../data/mod/" .. found
    end
    local file = Files.Open(path, FILES_MODE_READONLY)
    if not file.data then return {} end
    local objects, current = {}, nil
    for _, line in ipairs(file:readAll()) do
        local id = line:match("^env_obj%s+(%d+)%s*$")
        if id then
            current = {}
            objects[tonumber(id) - 1] = current
        elseif line:match("^%S") then
            current = nil -- another section
        elseif current then
            local key, rest = line:match("^%s+(%a+)%s+(.-)%s*$")
            if key == "sides" or key == "color" or key == "bounce" or key == "flag" then
                local values = {}
                for v in rest:gmatch("%S+") do values[#values + 1] = v end
                current[key] = values
            end
        end
    end
    file:close()
    return objects
end

---An EOBJ line with zero sides / color filled from the mod (values 8-10 sides, 23-26 color; on such a line also 27
---bounce, 28 flag). Real values (VERSION 15 lines, script-set sizes) stay
local function fullObjectLine(id, line, info)
    local fields = {}
    for v in (line:match("; (.*)$") or ""):gmatch("%S+") do fields[#fields + 1] = v end
    if #fields < 28 then return line end
    local function zero(from, to)
        for i = from, to do if tonumber(fields[i]) ~= 0 then return false end end
        return true
    end
    local noSides, noColor = zero(8, 10), zero(23, 26)
    if not (noSides or noColor) then return line end
    local sides, color = info and info.sides, info and info.color
    if noSides and sides and #sides >= 3 then for i = 1, 3 do fields[7 + i] = sides[i] end end
    if noColor and color and #color >= 4 then for i = 1, 4 do fields[22 + i] = color[i] end end
    if noSides and noColor then
        fields[27] = info and info.bounce and info.bounce[1] or string.format("%.6f", get_obj_bounce(id) or 0)
        fields[28] = info and info.flag and info.flag[1] or tostring(get_obj_flag(id) or 0)
    end
    return "EOBJ " .. id .. "; " .. table.concat(fields, " ")
end

---Each object's values 23-28 (color, bounce, flag) on its line at the replay's frame 0. The game applies those only at
---a replay's start (later lines record them, playback doesn't use them): a cut starts objects with these
local function startLooks(rpl)
    local looks, first = {}, rpl.frames[1]
    if not first or first.n ~= 0 then return looks end
    for _, line in ipairs(first.lines) do
        local id, data = line:match("^EOBJ (%d+); (.*)$")
        if id then
            local f = {}
            for v in data:gmatch("%S+") do f[#f + 1] = v end
            if #f >= 28 then looks[tonumber(id)] = { f[23], f[24], f[25], f[26], f[27], f[28] } end
        end
    end
    return looks
end

---A first-frame EOBJ line with the look the object has at the cut's start: its frame-0 color / bounce / flag, else the
---mod's
local function startLookLine(id, line, look, info)
    local fields = {}
    for v in (line:match("; (.*)$") or ""):gmatch("%S+") do fields[#fields + 1] = v end
    if #fields < 28 then return line end
    if look then
        for i = 1, 6 do fields[22 + i] = look[i] end
    elseif info then
        if info.color and #info.color >= 4 then for i = 1, 4 do fields[22 + i] = info.color[i] end end
        if info.bounce then fields[27] = info.bounce[1] end
        if info.flag then fields[28] = info.flag[1] end
    end
    return "EOBJ " .. id .. "; " .. table.concat(fields, " ")
end

---Whether the replay's object lines came from savereplay re-saving an old-format replay: every EOBJ line with zero
---sides and color, the same objects in every frame
local function oldObjectFormat(rpl)
    local first, any = nil, false
    for _, block in ipairs(rpl.frames) do
        local ids = {}
        for _, line in ipairs(block.lines) do
            local id, data = line:match("^EOBJ (%d+); (.*)$")
            if id then
                any = true
                local f = {}
                for v in data:gmatch("%S+") do f[#f + 1] = tonumber(v) end
                for _, i in ipairs({ 8, 9, 10, 23, 24, 25, 26 }) do
                    if f[i] ~= 0 then return false end
                end
                ids[#ids + 1] = id
            end
        end
        local key = table.concat(ids, " ")
        if key ~= "" then
            first = first or key
            if key ~= first then return false end
        end
    end
    return any
end

-- the old per-frame object lines: all moving objects in id order, motion only (EOBJ values, in this line order)
local OLD_OBJECT_LINES = { { "EPOS", 1, 3 }, { "EQAT", 4, 7 }, { "EANGVEL", 14, 16 }, { "ELINVEL", 11, 13 } }

---A cut's EOBJ lines back in the old format, at the end of each frame as such replays have them
local function toOldObjectLines(lines)
    local out, held = {}, {}
    local function flush()
        if #held == 0 then return end
        table.sort(held, function(a, b) return a.id < b.id end)
        for _, kind in ipairs(OLD_OBJECT_LINES) do
            local values = {}
            for _, o in ipairs(held) do
                for i = kind[2], kind[3] do values[#values + 1] = o.fields[i] end
            end
            out[#out + 1] = kind[1] .. " 0; " .. table.concat(values, " ")
        end
        held = {}
    end
    for _, line in ipairs(lines) do
        local id, data = line:match("^EOBJ (%d+); (.*)$")
        if id then
            local fields = {}
            for v in data:gmatch("%S+") do fields[#fields + 1] = v end
            held[#held + 1] = { id = tonumber(id), fields = fields }
        else
            if line:match("^FRAME ") or line:match("^CAM ") then flush() end
            out[#out + 1] = line
        end
    end
    flush()
    return out
end

local cutTask -- the running cut (a coroutine stepped each draw)
local cutSpeed -- the replay speed to give back

---The cut itself, over several draws (rewinds need them). Returns the result line
local function runCut()
    local from, to = replayBounds.startFrame, replayBounds.endFrame + 1
    runCmd("savereplay " .. tempReplayName)
    local file = Files.Open("../replay/my replays/" .. tempReplayName .. ".rpl", FILES_MODE_READONLY)
    if not file.data then return "Couldn't read the replay" end
    local rpl = RplCut.parse(file:readAll())
    file:close()
    local bodies, objects
    if from > 0 then
        -- bodies and moving objects at the start: positions and turns from the cache, velocities from one frame before
        cutSpeed = get_replay_speed()
        set_replay_speed(0)
        local players, count = {}, get_world_state().num_players
        for _, p in ipairs(rpl.players) do
            if p < count then players[#players + 1] = p end
        end
        local objectIds = {} -- the objects the file writes
        for _, block in ipairs(rpl.frames) do
            for _, line in ipairs(block.lines) do
                local id = line:match("^EOBJ (%d+);")
                if id then objectIds[tonumber(id)] = true end
            end
        end
        rewind_replay_to_frame(from - 1)
        for _ = 1, CUT_WAIT do coroutine.yield() end
        local before, objBefore = {}, readObjects(objectIds)
        for _, p in ipairs(players) do before[p] = readBodies(p) end
        rewind_replay_to_frame(from)
        for _ = 1, CUT_WAIT do coroutine.yield() end
        local lines, objNow = {}, readObjects(objectIds)
        for _, p in ipairs(players) do lines[p] = bodyLines(p, before[p], readBodies(p)) end
        bodies = function(p) return lines[p] or {} end
        objects = function(id, line, own)
            -- statics move only by their lines (Atmo Play's pool): the last one is exact, and a cached rewind doesn't
            -- put them back (read live they can be 100,000 away)
            local flag = tonumber((line:match("; (.*)$") or ""):match(("%S+%s+"):rep(27) .. "(%S+)"))
            local static = bit.band(flag or get_obj_flag(id) or 0, 8) ~= 0
            if own or static then return line end
            return objectLine(id, line, objBefore, objNow)
        end
    end
    local out, why = RplCut.cut(rpl, from, to, bodies, objects)
    if not out then
        return tostring(why):find("restart") and "This replay restarts partway, can't cut it" or "Nothing to cut"
    end
    if oldObjectFormat(rpl) then
        -- as the original had them: motion only, sides and color stay the mod's
        out = toOldObjectLines(out)
    else
        -- the first frame with the look objects have at the start; every line's zero sides / color filled (zeros hide)
        local info, looks, block = modObjects(), startLooks(rpl), 0
        for i, line in ipairs(out) do
            if line:match("^FRAME ") then block = block + 1 end
            local id = tonumber(line:match("^EOBJ (%d+);"))
            if id then
                if block == 1 and from > 0 then line = startLookLine(id, line, looks[id], info[id]) end
                out[i] = fullObjectLine(id, line, info[id])
            end
        end
    end
    local name = string.format("focus_%d-%d_%s.rpl", from, to - 1, os.date("%Y-%m-%d_%H-%M-%S"))
    -- the Replays menu lists fight names, and savereplay named this one after the temp file
    for i, line in ipairs(out) do
        if line:match("^FIGHTNAME ") then out[i] = "FIGHTNAME 0; " .. name:gsub("%.rpl$", "") end
    end
    local cut = Files.Open("../replay/my replays/" .. name, FILES_MODE_WRITE)
    if not cut.data then return "Couldn't write the cut" end
    for _, line in ipairs(out) do cut:writeLine(line) end
    cut:close()
    return "Saved " .. name
end

local function finishCut(text)
    remove_hook("draw2d", hookName)
    if cutSpeed then set_replay_speed(cutSpeed, true) end
    cutTask, cutSpeed = nil, nil
    if text then setCutResult(text) end
end

cutButton:addMouseUpHandler(function()
    if cutTask then return end
    if get_replay_cache() == 0 then
        setCutResult("Open the replay again to cut it") -- not cached: rewinds do nothing
        return
    end
    setCutResult("Cutting...")
    cutTask = coroutine.create(runCut)
    add_hook("draw2d", hookName, function()
        local ok, result = coroutine.resume(cutTask)
        if not ok then
            custom_echo("Cut failed: " .. tostring(result), COLORS.RED)
            finishCut("Cut failed")
        elseif coroutine.status(cutTask) == "dead" then
            finishCut(result)
        end
    end)
end)

-- stands in for the rows
local blockedNote = content:addChild({
    pos = { 0, focusRowsTop },
    size = { content.size.w, height - focusRowsTop },
    bgColor = { 0, 0, 0, 0 }
})

local blockedShown = false ---@type string|false|nil blockedWhere's answer the window shows, false: none yet
local cutAvailable -- in a replay: the button is greyed out elsewhere
---@param shown boolean? the window was just shown, which shows every row and turns the button on
local function updateRows(state, shown)
    if not content.displayed then return end -- F1 calls it again
    local blocked = blockedWhere(state)
    local canCut = state.replay_mode > 0 and not blocked
    if not shown and blocked == blockedShown and canCut == cutAvailable then return end
    if shown or blocked ~= blockedShown then
        blockedShown = blocked
        local on, off = focusRows, blockedNote
        if blocked then
            on, off = off, on
            blockedNote:addAdaptedText(true, "Focus and Cut don't work\n" .. blocked, nil, nil, FONTS.LMEDIUM, CENTERMID, 0.7)
        end
        off:hide()
        on:show()
    end
    if canCut then cutButton:activate() else cutButton:deactivate() end
    if canCut ~= cutAvailable then
        cutAvailable = canCut
        setCutResult(canCut and " " or "Watch a replay to cut it")
    end
end
updateRows(ws)

-- info
local info = content:addChild({
    pos = { 0, height },
    size = { content.size.w, 15 },
    bgColor = { 0, 0, 0, 0 }
})
info:addAdaptedText(true, "F1 shows/hides window", nil, nil, FONTS.SMALL, CENTER, 0.6)
updateHeight(15)

-- copyright
local copyright = content:addChild({
    pos = { 0, height },
    size = { content.size.w, 15 },
    bgColor = { 0, 0, 0, 0 }
})
copyright:addAdaptedText(true, "script by joopez", nil, nil, FONTS.SMALL, CENTER, 0.6)

-- General

-- Turning the cache on or changing its size (memsize 0-3: 1024-8192 frames) under a playing replay breaks it until
-- another loads, also in the game's own viewer. So with a replay playing both happen only right before reopening it
-- The cache stays on after close (closing and loading again on a replay broke it when close turned it off)
local sizeBefore = get_option("memsize") -- the player's own, given back on close
local sizeSet -- the size this script set

if not atmoPlayRuns() and ws.replay_mode ~= 1 and get_option("replaycache") < 2 then -- no replay playing: on at once
    set_option("replaycache", 2)
end

---The smallest cache size holding a replay this long, not below the player's own; nil: none does
local function sizeFor(frames)
    for s = sizeBefore, 3 do
        if frames <= 1024 * 2 ^ s then return s end
    end
end

---Opens the playing replay again by next then previous, as the mod download reload does (lands on the same replay:
---prevnext_probe, 8 of 8): next without the cache (no caching a big replay), previous with it at this size
local reopening = false -- inside reopen: its loads aren't the player's
local reopened = false -- the replay loaded last is our reopen

local function reopen(size)
    local mods = autoModLoading
    autoModLoading = false
    reopening = true
    set_option("replaycache", 0)
    play_next_replay()
    set_option("replaycache", 2)
    -- with the cache on, as memsize_probe measured it taking effect at once; set with it off, a 5000-frame replay still
    -- loaded at 2048
    if size ~= get_option("memsize") then
        set_option("memsize", size)
        sizeSet = size
    end
    play_prev_replay()
    autoModLoading = mods
    reopening, reopened = false, true
end

---A single-player replay loaded without the cache, or too long for its size, gets both and is opened again
local function fitReplay()
    local ours = reopened
    reopened = false
    ws = get_world_state()
    if atmoPlayRuns() or ws.game_type ~= 0 or ws.replay_mode ~= 1 or get_replay_cache() > 0 then return end
    local size = sizeFor(ws.game_frame)
    if not size then
        custom_echo("This replay is too long for the replay cache, Focus can't rewind it", COLORS.ORANGE)
        return
    end
    -- our own reopen came back without a cache: the game couldn't make one (low memory), another wouldn't either
    if ours then return end
    reopen(math.max(size, get_option("memsize")))
end

-- the cross and a new /ls end here
windowHolder.killAction = function()
    if cutTask then finishCut() end -- gives the replay speed back
    remove_hooks(hookName)
    remove_hooks(fitHook)
    -- a raised size back, unless the player changed it meanwhile. Under a playing replay this breaks it until another
    -- loads, as any size change does
    if sizeSet and sizeSet ~= sizeBefore and get_option("memsize") == sizeSet then set_option("memsize", sizeBefore) end
    if REPLAY_FOCUS == handle then REPLAY_FOCUS = nil end
    if not handle.silent then custom_echo("Exit complete, matanee~~", COLORS.VIOLET) end
end

function handle.quit()
    handle.silent = true
    windowHolder:kill()
end

-- Hooks
add_hook("enter_frame", hookName, function()    -- per frame
    if cutTask then return end -- the cut rewinds by itself
    ws = get_world_state()
    updateRows(ws)
    if (ws.replay_mode == 1) then
        setSmc(0)
    else
        setSmc(1)
        edited = true
    end
    ws = get_world_state()
    if ws.match_frame % 10 ~= 0 then return end --check every 10 frames to reduce overhead
    if ws.replay_mode > 0 and autoRewinding and not blockedWhere(ws) then
        rewindIfOutOfBounds()
    end
end)

add_hook("match_begin", hookName, function() --replay change
    ws = get_world_state()
    updateRows(ws)
    if not modCheck() then return end
    textureCheck()
    spawnStartSlider()
    spawnEndSlider()
    updateRangeHeading()
    if not reopening then reopened = false end -- the player's own load
    -- once the load is done
    add_hook("draw2d", fitHook, function()
        remove_hook("draw2d", fitHook)
        fitReplay()
    end)
end)

add_hook("downloader_complete", hookName, function()
    if (waitingForModDownload and customFindMod()) then
        custom_echo("Download complete for: " .. modname, COLORS.GREEN)
        if (ws.game_type == 0) then
            prevNext()
        else
            runCmd("reconnect", true)
        end
        waitingForModDownload = false
    end
end)

add_hook("key_up", hookName, function(key)
    if key ~= 282 then return end --F1
    if content.displayed then
        windowHolder:hide(true)
    else
        windowHolder:show(true)
        updateRows(get_world_state(), true)
    end
end)

-- a replay opened without the cache before the script
fitReplay()

custom_echo("Script active", COLORS.VIOLET)
