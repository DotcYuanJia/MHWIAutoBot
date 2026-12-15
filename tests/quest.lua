-- Offline selection, native enum namespace and quest-condition checks. No game input.
package.path="./?.lua;"..package.path
local optional={asset_id="101000",title="Chatacabra",title_zh="小心缠蛙",title_ja="チャタカブラ",category="optional",stage_symbol="ST101",
    enemy_symbol="EM0152_00_0",role="NORMAL",legendary="NONE",story_target_id=0,objective="hunt"}
local duplicate={asset_id="101001",title="重复任务"}
local drill={asset_id="109005",title="英雄之证",category="optional",stage_symbol="ST401",
    enemy_symbol="EM0156_00_0",role="NORMAL",legendary="KING",story_target_id=101,
    objective="slay",training_only=true,quest_target_count=4}
json={load_file=function() return {schema=1,quests={optional,drill,duplicate,{asset_id="101002",title="重复任务"}}} end}
local numbers={
    MISSION_600100=450,MISSION_101000=76,MISSION_109005=124,ST101=0,ST401=9,
    NORMAL=0,NONE=0,KING=2,FREEQUEST=2,STREAM_EVENTQUEST=6,
    EM0152_00_0=19,EM0156_00_0=24,HUNTING=0,KILL=1,BOSSRUSH=6,BEGINNING=0,
}
local mission_id,stage,role,rank,fixed_id,story,kind,quest_type,pop,count,amount
local online,permitted=false,true
local function obj(fields,methods)
    return {get_field=function(_,name) return fields[name] end,
        call=function(_,name,...) return (methods[name] or function()return nil end)(...) end,
        add_ref=function(self)return self end}
end
local function array(n,value)
    return {get_size=function()return n end,get_element=function(_,idx) assert(idx>=0 and idx<n);return value end}
end
local function quest_data()
    local target=obj({_RoleID=role,_LegendaryID=rank,_EmTargetID=story},{get_TargetValue=function() return amount end,
        get_TargetIDValue=function() return fixed_id end})
    local clear=obj({_TargetType=kind},{get_TargetInfoArray=function()return array(count,target) end})
    return obj({}, {get_ClearCondition=function()return clear end,get_QuestType=function()return quest_type end,
        get_BossRushParams=function()return array(count,obj({},{get_PopType=function()return pop end}))end})
end
local function val(n)return function() return n end end
sdk={get_managed_singleton=function()return obj({}, {getQuestData=quest_data}) end,
    create_instance=function()return obj({}, {get_MissionId=function()return mission_id end,
        getStage=function()return stage end,get_MissionType=val(2),isClearConditionCapture=val(false),
        isFreeTaQuest=val(false)})end,
    find_type_definition=function(t)return {get_field=function(_,k)
        local n=numbers[k]
        if t=="app.EnemyDef.ID_Fixed" then n=k=="EM0156_00_0" and -1547364608 or 33 end
        if t=="app.QuestDef.QUEST_TARGET_Fixed" then n=k=="EM_BOSS_HUNTING" and 1 or 2 end
        assert(n~=nil,t.."."..k); return {get_data=val(n)}
    end,get_method=function(_,name)return {call=function()
        if name=="isEnableNetwork()" then return online end
        if name:find("checkAcceptable",1,true) then return permitted end
    end}end}end}
ValueType={new=function()return {m_value=32768,get_address=val(1)}end}
package.loaded["orange.camp"]={}
local Q=require("orange.quest")
assert(Q.resolve().asset_id=="600100" and Q.resolve("无言的闪光").mission_id==450)
assert(Q.resolve("a silent flash").title=="A Silent Flash" and Q.resolve("無言の閃耀").mission_id==450)
assert(Q.resolve("Chatacabra").mission_id==76 and Q.resolve("チャタカブラ").mission_id==76)
local g=assert(Q.resolve(" 小心缠蛙 "))
assert(g.asset_id=="101000" and g.enemy_id==19 and g.enemy_fixed==33)
assert(Q.resolve("MISSION_101000").mission_id==76 and Q.resolve(101000).mission_id==76)
assert(not Q.resolve("重复任务") and not Q.resolve("小心") and not Q.resolve("310000"))
mission_id,stage,role,rank,fixed_id,story,kind,quest_type,pop,count,amount=76,0,0,0,33,0,1,0,0,1,1
assert(Q.available(g));assert(Q.prepare(g))
amount=2;assert(not Q.available(g));amount=1
kind=3;assert(not Q.available(g));kind=1
rank=2;assert(not Q.available(g));rank=0
count=2;assert(not Q.available(g));count=1
online=true;assert(not Q.available(g));online=false
local d=assert(Q.resolve("英雄之证"))
mission_id,stage,role,rank,fixed_id,story,kind,quest_type,pop,count,amount=124,9,0,2,-1547364608,101,2,6,0,4,1
assert(not Q.prepare(d,"run") and Q.available(d) and Q.prepare(d,"drill"))
pop=2;assert(not Q.prepare(d,"drill"));pop=0
permitted=false;assert(not Q.available(d) and not Q.prepare(d,"drill"))
print("Quest selection, native conditions, single-target scope and drill-only exception passed")
