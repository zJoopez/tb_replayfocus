-- Created by joopez
-- Project: ReplayFocus v.1.0.0
-- Built for Toribash v.5.76
-- /ls replayfocus.lua
-- /ls replay_focus/replayfocus.lua (dev)

require("toriui.uielement")

-- Variables

local tempReplayName = "replayfocus-tmp"
local hookName = "replayfocus"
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

local function custom_echo(msg, color)
    if color < 10 then color = "0" .. color end
    echo("^" .. COLORS.BLOSSOM .. "[ReplayFocus] ^" .. color .. msg)
end

local function createTempReplay()
    runCmd("savereplay " .. tempReplayName)
end

local function openTempReplay()
    custom_echo("Opening temp replay: " .. tempReplayName, COLORS.ORANGE)
    open_replay(tempReplayName .. ".rpl", 2)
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
    if (ws.game_type == 0 and edited) then -- can't force cache on mp
        createTempReplay()
        openTempReplay()
        edited = false
        return
    end
    local startFrame = math.min(replayBounds.startFrame, ws.game_frame - minRange) -- extra protection
    local currentFrame = ws.match_frame or 0
    if currentFrame < startFrame or currentFrame > replayBounds.endFrame then
        rewind_replay_to_frame(startFrame)
        -- custom_echo("Replay out of bounds at frame " .. currentFrame .. ", rewinding to " .. startFrame,
        --     COLORS.VIOLET)
    end
end

-- a new /ls replaces the running one: its window goes, so its cross can't remove this one's hooks
if REPLAY_FOCUS then pcall(REPLAY_FOCUS.quit) end
remove_hooks(hookName)
local handle = {}
REPLAY_FOCUS = handle

-- UI
local windowHolder, windowWorkArea, windowMover = TBMenu:spawnMoveableWindow({
    x = 10,
    y = 100,
    w = 320,
    h = 340,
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

local function spawnToggleEntry(label, initialState, onChange)
    local y = updateHeight()
    local labelView = content:addChild({
        pos = { 0, y },
        size = { content.size.w - 55, 25 },
        bgColor = { 0, 0, 0, 0 }
    })
    labelView:addAdaptedText(true, label, nil, nil, FONTS.LMEDIUM, LEFTMID, 0.7)

    local toggleView = content:addChild({
        pos = { content.size.w - 30, y },
        size = { 30, 25 }
    })
    TBMenu:spawnToggle2(toggleView, nil, initialState and 1 or 0, function(value)
        onChange(value == 1 or value == true)
    end)
end

local function prevNext()
    autoModLoading = false
    set_option("replaycache", 0)
    play_next_replay()
    set_option("replaycache", 2)
    play_prev_replay()
    autoModLoading = true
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
spawnToggleEntry("Focus", autoRewinding, function(value)
    autoRewinding = value
end)

-- Playback range heading
local rangeHeadingView = content:addChild({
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
local sliderLabelView = content:addChild({
    pos = { 5, height },
    size = { content.size.w - 5, 35 },
    bgColor = { 0, 0, 0, 0 }
})
sliderLabelView:addAdaptedText(true, "Start", nil, nil, FONTS.LMEDIUM, LEFTMID, 0.7)

local sliderView = content:addChild({
    pos = { content.size.w / 4, height },
    size = { content.size.w * 0.75, 35 }
})

-- New UIElements always start shown, even under a hidden parent
local function matchParentVisibility(view)
    if not view.displayed then view:hide() end
end

local function spawnStartSlider()
    sliderView:kill(true)
    local maxFrame = ws.game_frame - minRange
    replayBounds.startFrame = math.min(replayBounds.startFrame, maxFrame) -- ensure start frame is not out of bounds on spawn
    local slider = TBMenu:spawnSlider2(sliderView, { x = 5, y = 5, w = sliderView.size.w - 10, h = 28 },
        replayBounds.startFrame, {
            minValue = 0,
            maxValue = maxFrame,
            maxValueDisp = maxFrame,
            decimal = 0,
            darkerMode = true
        }, function(value)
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
local endFrameLabelView = content:addChild({
    pos = { 5, height },
    size = { content.size.w - 5, 35 },
    bgColor = { 0, 0, 0, 0 }
})
endFrameLabelView:addAdaptedText(true, "Frames", nil, nil,
    FONTS.LMEDIUM, LEFTMID, 0.7)

local endSliderView = content:addChild({
    pos = { content.size.w / 4, height },
    size = { content.size.w * 0.75, 35 }
})
local function spawnEndSlider()
    endSliderView:kill(true)
    replayBounds.endFrame = math.min(replayBounds.endFrame, ws.game_frame) -- ensure end frame is not out of bounds on spawn
    local max = math.min(2000, ws.game_frame)                              -- upper limit for better usability
    local slider = TBMenu:spawnSlider2(endSliderView, { x = 5, y = 5, w = endSliderView.size.w - 10, h = 28 },
        replayBounds.endFrame - replayBounds.startFrame, {
            minValue = minRange,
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

-- the player's own value goes back on close
local cacheBefore = nil
if get_option("replaycache") < 2 then
    cacheBefore = get_option("replaycache")
    set_option("replaycache", 2)
end

-- the cross and a new /ls end here
windowHolder.killAction = function()
    remove_hooks(hookName)
    -- unless the player changed it meanwhile (not 2 any more)
    if cacheBefore and get_option("replaycache") == 2 then set_option("replaycache", cacheBefore) end
    if REPLAY_FOCUS == handle then REPLAY_FOCUS = nil end
    if not handle.silent then custom_echo("Exit complete, matanee~~", COLORS.VIOLET) end
end

function handle.quit()
    handle.silent = true
    windowHolder:kill()
end

-- Hooks
add_hook("enter_frame", hookName, function()    -- per frame
    ws = get_world_state()
    if (ws.replay_mode == 1) then
        setSmc(0)
    else
        setSmc(1)
        edited = true
    end
    ws = get_world_state()
    if ws.match_frame % 10 ~= 0 then return end --check every 10 frames to reduce overhead
    if ws.replay_mode > 0 and autoRewinding then
        rewindIfOutOfBounds()
    end
end)

add_hook("match_begin", hookName, function() --replay change
    ws = get_world_state()
    if not modCheck() then return end
    textureCheck()
    spawnStartSlider()
    spawnEndSlider()
    updateRangeHeading()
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
    end
end)

custom_echo("Script active", COLORS.VIOLET)
