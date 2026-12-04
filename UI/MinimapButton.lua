local _, ns = ...

local Time = ns.Time
local Reminders = ns.Reminders

-- The tooltip names the next reminders, so a glance at the minimap answers what is coming up.
local TOOLTIP_LIMIT = 5

-- One launcher for the minimap button and the Addon Compartment: LibDBIcon draws the button and adds the
-- compartment entry through AddonCompartmentFrame, so both share the click and the tooltip. Such an addon has no
-- AddonCompartmentFunc toc keys. LibStub, CallbackHandler-1.0, LibDataBroker-1.1 and LibDBIcon-1.0 load first.
local function CreateLauncher(icon, db, onClick, fillTooltip)
    local LDBIcon = LibStub("LibDBIcon-1.0")
    if not LDBIcon:IsRegistered(ns.title) then
        local object = LibStub("LibDataBroker-1.1"):NewDataObject(ns.title, {
            type = "launcher",
            text = ns.title,
            icon = icon,
            OnClick = function(_, button) onClick(button) end,
            OnTooltipShow = function(tooltip)
                GameTooltip_SetTitle(tooltip, ns.title)
                fillTooltip(tooltip)
            end,
        })
        LDBIcon:Register(ns.title, object, db)
        LDBIcon:AddButtonToCompartment(ns.title)
    end
    -- Shows or hides only the minimap button and remembers it in db.hide; the addon menu entry stays.
    return function(shown)
        db.hide = not shown
        if shown then LDBIcon:Show(ns.title) else LDBIcon:Hide(ns.title) end
    end
end

local setMinimapShown
local pulseAnim, pulseTimer, alarmReminderId

-- Blizzard's tooltip line helpers keep the colours of every native tooltip.
local function fillTooltip(tooltip)
    local alarmReminder = pulseAnim and pulseAnim:IsPlaying() and alarmReminderId and Reminders.Find(alarmReminderId)
    if alarmReminder then
        GameTooltip_AddColoredLine(tooltip, "Alarm: " .. Reminders.Name(alarmReminder), NORMAL_FONT_COLOR, true)
        GameTooltip_AddBlankLineToTooltip(tooltip)
    end
    local sorted = Reminders.Sorted()
    if #sorted == 0 then
        GameTooltip_AddDisabledLine(tooltip, "No reminders yet.")
    else
        local now = GetServerTime()
        for i = 1, math.min(#sorted, TOOLTIP_LIMIT) do
            local r = sorted[i]
            local when = r.due and ("in " .. Time.FormatLeft(r.due - now)) or (r.kind == "zone" and r.zone) or ""
            GameTooltip_AddColoredDoubleLine(tooltip, Reminders.Name(r), when, HIGHLIGHT_FONT_COLOR, GRAY_FONT_COLOR)
        end
        if #sorted > TOOLTIP_LIMIT then
            GameTooltip_AddDisabledLine(tooltip, ns.countLabel(#sorted - TOOLTIP_LIMIT, "more reminder", "more reminders") .. ".")
        end
    end
    GameTooltip_AddBlankLineToTooltip(tooltip)
    if alarmReminder then
        GameTooltip_AddInstructionLine(tooltip, "Click to open this reminder.")
    elseif pulseAnim and pulseAnim:IsPlaying() then
        GameTooltip_AddInstructionLine(tooltip, "Click to stop the alarm and toggle the window.")
    else
        GameTooltip_AddInstructionLine(tooltip, "Click to toggle the window.")
    end
end

-- Blizzard's minimap edge pulse (GarrLanding-CircleGlow, Blizzard_Minimap/Mainline/Minimap.xml:153-199),
-- ADD blended, desaturated and tinted gold, scaled by 46/33 so its ring meets the button's edge.
local function createPulse(button)
    if not button then return nil end
    local glow = button:CreateTexture(nil, "OVERLAY")
    glow:SetAtlas("GarrLanding-CircleGlow", false)
    glow:SetBlendMode("ADD")
    glow:SetDesaturated(true)
    glow:SetVertexColor(NORMAL_FONT_COLOR:GetRGB())
    local size = button:GetWidth() * 46 / 33
    glow:SetSize(size, size)
    glow:SetPoint("CENTER")
    glow:SetAlpha(0)
    glow:Hide()

    local anim = glow:CreateAnimationGroup()
    anim:SetLooping("REPEAT")
    local fadeIn = anim:CreateAnimation("Alpha")
    fadeIn:SetFromAlpha(0)
    fadeIn:SetToAlpha(1)
    fadeIn:SetDuration(0.5)
    fadeIn:SetOrder(1)
    local fadeOut = anim:CreateAnimation("Alpha")
    fadeOut:SetStartDelay(0.5)
    fadeOut:SetFromAlpha(1)
    fadeOut:SetToAlpha(0)
    fadeOut:SetDuration(1)
    fadeOut:SetOrder(1)
    local scale = anim:CreateAnimation("Scale")
    scale:SetScaleFrom(0.75, 0.75)
    scale:SetScaleTo(1.1, 1.1)
    scale:SetDuration(0.75)
    scale:SetOrder(1)
    anim:SetScript("OnPlay", function() glow:Show() end)
    anim:SetScript("OnStop", function() glow:Hide() end)
    return anim
end

function ns.IsAlarmPulsing()
    return pulseAnim ~= nil and pulseAnim:IsPlaying()
end

function ns.StopAlarmPulse()
    alarmReminderId = nil
    if pulseTimer then
        pulseTimer:Cancel()
        pulseTimer = nil
    end
    if pulseAnim and pulseAnim:IsPlaying() then pulseAnim:Stop() end
end

function ns.StartAlarmPulse(duration, reminderId)
    if not pulseAnim then return end
    if pulseTimer then
        pulseTimer:Cancel()
        pulseTimer = nil
    end
    alarmReminderId = reminderId
    if not pulseAnim:IsPlaying() then pulseAnim:Play() end
    if duration then pulseTimer = C_Timer.NewTimer(duration, ns.StopAlarmPulse) end
end

-- The minimap button and the addon menu entry share this click and tooltip. Its position lives in
-- the account-wide table, so every character shares it.
function ns.SetupLauncher()
    setMinimapShown = CreateLauncher(ns.ICON, SimpleRemindersDB.minimap, function()
        local r = pulseAnim and pulseAnim:IsPlaying() and alarmReminderId and Reminders.Find(alarmReminderId)
        ns.StopAlarmPulse()
        if r then
            ns.EditInPanel(r)
        else
            ns.TogglePanel()
        end
    end, fillTooltip)
    pulseAnim = createPulse(LibStub("LibDBIcon-1.0"):GetMinimapButton(ns.title))
end

-- /rm minimap flips only the minimap button. The addon menu entry always stays as the way back.
-- Hiding says how to undo it; showing needs no line, since the button itself appears.
function ns.ToggleMinimap()
    local show = SimpleRemindersDB.minimap.hide
    setMinimapShown(show)
    if not show then ns.Print("Minimap button hidden. Type /rm minimap to show it again.") end
end
