local _, ns = ...

-- Live zone, dungeon, raid and subzone lookup for the Zone field's suggestions.
-- Zones come from Blizzard's map tree (WhoList.lua LFGWhoListFilterUtil.InitMapFilters), dungeons and
-- raids from the Group Finder's activity list, and subzones from C_Map.GetAreaInfo on Forever's
-- area IDs (Core/Subzones.lua). Every name is in the client's own language.

local Zones = {}
ns.Zones = Zones

local INSTANCE_CATEGORIES = { 2, 114 }

local zones, instances, subzones, places = {}, {}, {}
local requestedInstances = false

-- Text the way a search compares it: lower case, apostrophes dropped and other punctuation read as
-- spaces, so Zul'Farrak, Zul Farrak and zulfarrak read alike.
local function fold(text)
    local form = { words = {} }
    for word in (text or ""):lower():gsub("'", ""):gmatch("[^%s%-:,%.!%(%)]+") do
        form.words[#form.words + 1] = word
    end
    form.letters = table.concat(form.words)
    return form
end

local forms = {}
local function nameForm(name)
    local form = forms[name]
    if not form then
        form = fold(name)
        forms[name] = form
    end
    return form
end

-- How well a name matches typed text, lower is better, nil for none: exact, prefix, every typed
-- word starting a word of the name in any order, substring, then subsequence from three letters on.
local function matchRank(name, typed)
    local form = nameForm(name)
    local letters = form.letters
    if letters == typed.letters then return 1 end
    if letters:sub(1, #typed.letters) == typed.letters then return 2 end
    local every = true
    for _, word in ipairs(typed.words) do
        local starts = false
        for _, own in ipairs(form.words) do
            if own:sub(1, #word) == word then
                starts = true
                break
            end
        end
        if not starts then
            every = false
            break
        end
    end
    if every then return 3 end
    if letters:find(typed.letters, 1, true) then return 4 end
    if #typed.letters < 3 then return nil end
    local at = 1
    for i = 1, #typed.letters do
        at = letters:find(typed.letters:sub(i, i), at, true)
        if not at then return nil end
        at = at + 1
    end
    return 5
end

local function selectableChildren(mapID)
    local valid = {}
    for _, child in ipairs(C_Map.GetMapChildrenInfo(mapID) or {}) do
        if C_Map.IsMapValidForNavBarDropdown(child.mapID) then valid[#valid + 1] = child end
    end
    return valid
end

local function collect(mapID, continent)
    for _, child in ipairs(selectableChildren(mapID)) do
        if #selectableChildren(child.mapID) > 0 then
            collect(child.mapID, continent or child.name)
        else
            zones[#zones + 1] = { mapID = child.mapID, name = child.name, detail = continent }
        end
    end
end

-- Built on first use, because the map tree needs the world loaded. An empty tree is retried next time.
local function allZones()
    if #zones > 0 then return zones end
    local start = C_Map.GetBestMapForUnit("player") or C_Map.GetFallbackWorldMapID()
    local world = start and MapUtil.GetMapParentInfo(start, Enum.UIMapType.World, true)
    if world then collect(world.mapID) end
    table.sort(zones, function(a, b) return a.name < b.name end)
    return zones
end

-- Dungeons and raids from the Group Finder, using GetRealZoneText(mapID) so the suggested name
-- matches what GetZoneText returns inside the instance.
local function allInstances()
    if #instances > 0 then return instances end
    local seen = {}
    for _, zone in ipairs(allZones()) do seen[zone.name:lower()] = true end
    for rank, categoryID in ipairs(INSTANCE_CATEGORIES) do
        local category = C_LFGList.GetLfgCategoryInfo(categoryID)
        local detail = category and category.name or nil
        for _, activityID in ipairs(C_LFGList.GetAvailableActivities(categoryID) or {}) do
            local info = C_LFGList.GetActivityInfoTable(activityID)
            if info then
                local name = ns.trim((info.mapID or 0) > 0 and GetRealZoneText(info.mapID) or info.fullName or "")
                local key = name:lower()
                if name ~= "" and not seen[key] then
                    seen[key] = true
                    instances[#instances + 1] = { name = name, detail = detail, rank = rank }
                end
            end
        end
    end
    if #instances == 0 and not requestedInstances then
        requestedInstances = true
        C_LFGList.RequestAvailableActivities()
    end
    table.sort(instances, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.name < b.name
    end)
    return instances
end

-- Subzones named by the client through C_Map.GetAreaInfo, major places before minor ones.
local function allSubzones()
    if #subzones > 0 then return subzones end
    local byName = {}
    for _, zone in ipairs(allZones()) do byName[zone.name:lower()] = zone end
    for _, zone in ipairs(allZones()) do
        for _, areaID in ipairs(ns.SUBZONES and ns.SUBZONES[zone.mapID] or {}) do
            local name = ns.trim(C_Map.GetAreaInfo(areaID) or "")
            local key = name:lower()
            local place = byName[key]
            if name ~= "" and not place then
                place = { name = name, zones = {}, minor = true }
                byName[key] = place
                subzones[#subzones + 1] = place
            end
            if place and place.zones then
                place.minor = place.minor and ns.MINOR_SUBZONES and ns.MINOR_SUBZONES[areaID] == true
                if place.zones[#place.zones] ~= zone.name then
                    place.zones[#place.zones + 1] = zone.name
                end
            end
        end
    end
    for _, place in ipairs(subzones) do
        place.detail = table.concat(place.zones, ", ")
    end
    table.sort(subzones, function(a, b)
        if a.minor ~= b.minor then return b.minor end
        return a.name < b.name
    end)
    return subzones
end

-- Zones, then dungeons and raids, then subzones, cached once zones have loaded.
local function allPlaces()
    if places then return places end
    local list = {}
    for _, entry in ipairs(allZones()) do list[#list + 1] = entry end
    for _, entry in ipairs(allInstances()) do list[#list + 1] = entry end
    for _, entry in ipairs(allSubzones()) do list[#list + 1] = entry end
    if #zones > 0 and #instances > 0 then places = list end
    return list
end

-- Places matching typed text, best first. Also checks the player's current subzone (such as a city
-- district not in AreaTable's zone tree) so where you stand is always suggestible.
function Zones.Match(text)
    local typed = fold(text)
    if typed.letters == "" then return {} end
    local list = allPlaces()
    local ranked, seen = {}, {}
    local function consider(entry, index)
        local key = entry.name:lower()
        if seen[key] then return end
        local rank = matchRank(entry.name, typed)
        if rank then
            seen[key] = true
            ranked[#ranked + 1] = { entry = entry, rank = rank, index = index }
        end
    end
    for index, entry in ipairs(list) do consider(entry, index) end
    local sub = ns.trim(GetSubZoneText() or "")
    if sub ~= "" then
        local parent = ns.trim(GetZoneText() or "")
        consider({ name = sub, detail = parent ~= "" and parent ~= sub and parent or nil }, #list + 1)
    end
    table.sort(ranked, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.index < b.index
    end)
    local found = {}
    for i, hit in ipairs(ranked) do found[i] = hit.entry end
    return found
end

-- Rebuild instances and the combined cache once the Group Finder delivers its activity list.
local watch = CreateFrame("Frame")
watch:RegisterEvent("LFG_LIST_AVAILABILITY_UPDATE")
watch:SetScript("OnEvent", function()
    wipe(instances)
    places = nil
end)
