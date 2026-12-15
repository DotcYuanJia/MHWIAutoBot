local ReyTarget=require("orange.rey_target")
local Q = {}
local Camp = require("orange.camp")
local Catalog = require("orange.catalog")
local function static(class, method, ...)
    local md = assert(sdk.find_type_definition(class):get_method(method), class .. "." .. method)
    return md:call(nil, ...)
end
local function enum(class, field)
    return assert(sdk.find_type_definition(class):get_field(field), class .. "." .. field):get_data(nil)
end
local function make(class, ctor, ...)
    local obj = assert(sdk.create_instance(class, true), class):add_ref()
    if ctor then obj:call(ctor, ...) end
    return obj
end
function Q.resolve(selector)
    local row,detail=Catalog.lookup(selector)
    if not row then return nil,detail end
    local ok,goal=pcall(function()
        local g={}
        for k,v in pairs(row) do g[k]=v end
        g.mission_id=enum("app.MissionIDList.ID","MISSION_"..g.asset_id)
        g.enemy_id=enum("app.EnemyDef.ID",g.enemy_symbol)
        g.enemy_fixed=enum("app.EnemyDef.ID_Fixed",g.enemy_symbol)
        g.role_id=enum("app.EnemyDef.ROLE_ID",g.role)
        g.legendary_id=enum("app.EnemyDef.LEGENDARY_ID",g.legendary)
        g.stage_id=enum("app.FieldDef.STAGE",g.stage_symbol)
        return g
    end)
    if not ok then return nil,"Quest enums unavailable: "..tostring(goal) end
    return goal
end
function Q.id(goal)
    return goal and goal.mission_id or enum("app.MissionIDList.ID","MISSION_600100")
end
function Q.offline()
    return static("app.GUIUtilApp.QuestUtil", "isEnableNetwork()") == false
end

-- Keep these objects alive until the game has taken ownership of the order.
local prepared, prepared_asset
local function value(o,getter,field)
    local ok,v=pcall(o.call,o,getter)
    if ok and v~=nil then return v end
    return o:get_field(field)
end

local function check(goal)
    if not Q.offline() then return nil,"Offline play required" end
    local mission = assert(sdk.get_managed_singleton("app.MissionManager"))
    local id = Q.id(goal)
    local source = mission:call("getQuestData", id)
    if not source then return nil, "Quest unavailable in this build: "..goal.asset_id end
    local stream = mission:call("getStreamQuestDataFromID", id)
    if stream and not stream:call("isEnable") then return nil, "Event unavailable" end
    local clear=value(source,"get_ClearCondition","_ClearCondition")
    local targets=value(clear,"get_TargetInfoArray","_TargetInfoArray")
    local drill=goal.training_only==true
    if drill and (goal.asset_id~="109005" or goal.enemy_symbol~="EM0156_00_0"
        or goal.legendary~="KING" or goal.stage_symbol~="ST401") then return nil,"Unknown drill layout" end
    if goal.objective~="hunt" and goal.objective~="slay" then return nil,"Unsupported objective" end
    local expected=goal.objective=="hunt" and "EM_BOSS_HUNTING" or "EM_BOSS_KILL"
    local raw_type=clear:get_field("_TargetType")
    local matches=raw_type~=nil and raw_type==enum("app.QuestDef.QUEST_TARGET_Fixed",expected)
        or raw_type==nil and clear:call("get_TargetType")==enum("app.QuestDef.QUEST_TARGET",expected)
    if not matches
        or targets:get_size()~=(drill and 4 or 1) then return nil,"Live objective differs from catalog" end
    local qtype=value(source,"get_QuestType","_QuestType")
    if (drill and qtype~=enum("app.QuestDef.QUEST_TYPE_Fixed","BOSSRUSH")) or (not drill and
        qtype~=enum("app.QuestDef.QUEST_TYPE_Fixed","HUNTING") and qtype~=enum("app.QuestDef.QUEST_TYPE_Fixed","KILL")) then
        return nil,"Unsupported quest type"
    end
    if drill then
        local waves=value(source,"get_BossRushParams","_BossRushParams")
        if waves:get_size()~=4 or value(waves:get_element(0),"get_PopType","_PopType")
            ~=enum("app.QuestDef.BOSSRUSH_POP_TYPE","BEGINNING") then return nil,"Opening wave differs from catalog" end
    end
    local target=targets:get_element(0)
    if value(target,"get_TargetValue","_TargetValue")~=1 or
        value(target,"get_TargetIDValue","_TargetIDValue")~=goal.enemy_fixed or
        target:get_field("_RoleID")~=goal.role_id or target:get_field("_LegendaryID")~=goal.legendary_id
        or target:get_field("_EmTargetID")~=goal.story_target_id then
        return nil,"Live species, role, rank, or count differs from catalog"
    end
    -- The Lua object owns this transient wrapper until the caller releases it.
    local quest = assert(sdk.create_instance("app.cActiveQuestData",true))
    quest:call(".ctor(app.user_data.QuestData, System.Boolean)",source,false)
    if quest:call("get_MissionId")~=id or quest:call("getStage")~=goal.stage_id then
        return nil,"Quest or stage identity mismatch"
    end
    local category=quest:call("get_MissionType")
    if category~=enum("app.MissionTypeList.TYPE","FREEQUEST") and category~=enum("app.MissionTypeList.TYPE","STREAM_EVENTQUEST") then
        return nil,"Unsupported mission category: "..tostring(category)
    end
    -- Check the shipped clear condition above. In these event quests the
    -- convenience flags also matched ordinary EM_BOSS_HUNTING missions.
    local reason = ValueType.new(sdk.find_type_definition("System.Int32"))
    if not static("app.QuestUtil","checkAcceptable(System.Int32, app.cActiveQuestData)",reason:get_address(),quest) then
        if reason.m_value == 32768 then return nil, "Quest prerequisites unmet for " .. goal.title end
        return nil, "Game rejected quest, reason " .. tostring(reason.m_value)
    end
    return quest,goal.title
end

local function checked(goal)
    if not goal then
        local error_message
        goal,error_message=Q.resolve(nil)
        if not goal then return nil,error_message end
    end
    local ok,quest,detail=pcall(check,goal)
    if not ok then return nil,"Unable to verify live quest: "..tostring(quest) end
    return quest,detail
end

function Q.available(goal)
    local quest,detail=checked(goal)
    return quest~=nil,detail
end

function Q.prepare(goal,operation)
    prepared,prepared_asset=nil,nil
    if goal and goal.training_only and operation~="drill" then return false,"Quest is training only" end
    local quest,detail=checked(goal)
    if not quest then return false,detail end
    prepared,prepared_asset=quest:add_ref(),goal and goal.asset_id or "600100"
    return true,detail
end

function Q.depart(goal,operation)
    assert(prepared and Q.offline() and prepared_asset==(goal and goal.asset_id or "600100"),
        "Offline quest preparation expired")
    assert(not (goal and goal.training_only) or operation=="drill","Quest is training only")
    local mission = sdk.get_managed_singleton("app.MissionManager")
    assert(not mission:call("get_IsActiveQuest"), "Another quest is already active")
    local stage = prepared:call("getStage")
    local base = static("app.GUI050001","getStageBaseCampID(app.FieldDef.STAGE)",stage)
    local camp = make("app.cStartPointInfo",
        ".ctor(app.cStartPointInfo.START_POINT_TYPE, app.GimmickDef.ID, System.Int32, app.PlayerDef.LAYOUT_ID)",
        enum("app.cStartPointInfo.START_POINT_TYPE","BASE_CAMP"), base, 0, -1)
    local camp_reason
    if ReyTarget.event(prepared_asset) then camp,camp_reason=Camp.choose(prepared,camp,goal)
    else camp_reason="Stage base camp" end
    local args = make("app.cQuestAcceptArg",".ctor(app.cStartPointInfo, System.Guid, System.Int64)",
        camp, ValueType.new(sdk.find_type_definition("System.Guid")), static("app.QuestUtil","getUTCTime()"))
    args.StartType = enum("app.cGUIQuestOrderParam.QUEST_START_TYPE","QUEST_COUNTER")
    local view = make("app.cGUIQuestViewData",".ctor(app.cActiveQuestData)",prepared)
    local category = enum("app.GUI050000.QUEST_TYPE","FREE")
    view:call("set_QuestCategory",category)
    local order = make("app.cGUIQuestOrderParam")
    order.QuestType, order.ActiveQuestData, order.QuestViewData = category, prepared, view
    order.IsHost, order.IsOnline, order.SelectStartPointInfo = true, false, camp
    local gui = sdk.get_managed_singleton("app.GUIManager")
    local director = mission:call("get_QuestDirector")
    gui:call("clearPreparingData")
    director:call("setQuestSyncParam",1,0,false,true)
    director:call("acceptQuest(app.cActiveQuestData, app.cQuestAcceptArg, System.Boolean, System.Boolean)",prepared,args,false,false)
    gui:call("setQuestOrderParam",order,true)
    prepared = nil
    return camp_reason
end
return Q
