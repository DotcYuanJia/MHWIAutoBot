local ReyTarget=require("orange.rey_target")
-- The base camp supplied by the chosen quest is the default. A Silent Flash has a measured shortcut: its BossZakoLayout
-- sets EM0156_00_0/KING in area 17. The two positions below were sampled at
-- the first hunt observation of runs/20261211-235205-b38f9a.jsonl.
local Camp = {}
local nest = {x = -407.0241, y = -21.2785, z = 1624.0817}
local base_spawn = {x = -760.7822, y = 59.4331, z = 761.6079}

local function enum(class, name)
    return sdk.find_type_definition(class):get_field(name):get_data(nil)
end

local function static(class, method, ...)
    return sdk.find_type_definition(class):get_method(method):call(nil, ...)
end

local function distance(a, b)
    return math.sqrt((a.x-b.x)^2 + (a.y-b.y)^2 + (a.z-b.z)^2)
end

local function known_position(v)
    return v and type(v.x) == "number" and type(v.y) == "number" and type(v.z) == "number"
        and math.abs(v.x) < 100000 and math.abs(v.y) < 100000 and math.abs(v.z) < 100000
        and (v.x ~= 0 or v.y ~= 0 or v.z ~= 0)
end

local function start_field(point, name)
    local ok, value = pcall(point.get_field, point, name)
    if ok and type(value) == "number" then return value end
    local read, getter = pcall(point.call, point, "get_" .. name)
    if read then return getter end
end

local function positions(list)
    local points = {}
    local count = list:call("get_Count")
    for i = 0, count-1 do
        local entry = list:call("get_Item", i)
        local id, p = entry:call("get_CampID"), entry:call("get_Position")
        if points[id] or not known_position(p) then error("Ambiguous tent list") end
        points[id] = {x = p.x, y = p.y, z = p.z}
    end
    return points
end

local function choose(quest, base, goal)
    local id, stage = quest:call("get_MissionId"), quest:call("getStage")
    if not goal or not ReyTarget.event(goal.asset_id) or goal.asset_id=="650002" and goal.area~=17 or id ~= goal.mission_id or goal.stage_symbol ~= "ST101" or stage ~= goal.stage_id then
        return base, "Base camp: no measured spawn for this quest"
    end
    local areas = quest:call("getTargetEmSetAreaNo")
    -- The event's target layout is fixed and three field arrivals agreed with
    -- the measured nest. Some builds return no area entry for event quests.
    if areas and areas:get_size() > 0 then
        local area = areas:get_element(0)
        if type(area) == "number" and area > 0 and area ~= 17 then
            return base, "Base camp: live target layout differs from measured nest"
        end
    end
    local camps = sdk.get_managed_singleton("app.GimmickManager"):call("get_CampManager")
    local bits = camps:call("getQuestStartPointBitInfoViaSaveData", stage)
    local saved = positions(camps:call("getQuestStartPointInfoList(app.FieldDef.STAGE, System.Int16)", stage, bits))
    local current = positions(camps:call("getQuestStartPointInfoList(app.FieldDef.STAGE)", stage))
    local choices = {{distance = distance(base_spawn, nest)}}
    for camp_id, pos in pairs(current) do
        local other = saved[camp_id]
        if other and distance(pos, other) < 0.01 then
            local gm = static("app.GimmickUtil", "getGmIDFromSimpleCampID", camp_id, stage)
            if gm and gm >= 0 and camps:call("isEnableCampViaSaveData", gm)
                and static("app.GimmickUtil", "getStageFromCampGmID", gm) == stage
                and static("app.GimmickUtil", "getSimplaCampID", gm) == camp_id then
                choices[#choices+1] = {id = camp_id, gm = gm, distance = distance(pos, nest)}
            end
        end
    end
    table.sort(choices, function(a, b) return a.distance < b.distance end)
    local nearest = choices[1]
    if nearest.id == nil or choices[2].distance - nearest.distance <= 1 then
        return base, "Base camp: no uniquely closer available tent"
    end
    local point = sdk.create_instance("app.cStartPointInfo", true):add_ref()
    point:call(".ctor(app.cStartPointInfo.START_POINT_TYPE, app.GimmickDef.ID, System.Int32, app.PlayerDef.LAYOUT_ID)",
        enum("app.cStartPointInfo.START_POINT_TYPE", "TENT"), nearest.gm, nearest.id, enum("app.PlayerDef.LAYOUT_ID", "INVALID"))
    local camp_id, gm_id = start_field(point, "CampID"), start_field(point, "GimmickID")
    if camp_id ~= nearest.id or gm_id ~= nearest.gm then
        return base, string.format("Base camp: tent %s / %s read back as %s / %s",
            tostring(nearest.id), tostring(nearest.gm), tostring(camp_id), tostring(gm_id))
    end
    return point, string.format("Available tent %d, %.0f m direct to sampled spawn", nearest.id, nearest.distance)
end

function Camp.choose(quest, base, goal)
    local ok, point, reason = pcall(choose, quest, base, goal)
    if not ok then return base, "Base camp: " .. tostring(point) end
    return point, reason
end

return Camp
