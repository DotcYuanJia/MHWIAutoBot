local Intent=require("orange.intent_sensor")
local function obj(values,fields)
    return {call=function(_,k)local v=values[k];if type(v)=="function" then return v() end;return v end,
            get_field=function(_,k)return (fields or {})[k] end}
end
local current={get_Category=2,get_Index=1}
local next_id={get_Category=2,get_Index=2}
local controller_fields={_ChangeActionRequest=true,_EndActionRequest=false,_ActionState=1}
local controller={get_CurrentActionID=obj(current),get_NextActionID=obj(next_id),
                  get_ActionEndTrigger=false,get_ActionChangeTrigger=false}
local a="app.Em0002_00Action.cWait"
local b="app.Em0002_00Action.cBite"
local c="app.Em0002_00Action.cWalk"
local next_name=b
local reads=0
local enemy=obj({get_BaseActionController=obj(controller,controller_fields),getNextAction=function()
    reads=reads+1
    return {get_type_definition=function()return {get_full_name=function()return next_name end}end}
end})
local em=obj({get_ActionArgument=obj({get_IsRequestActionInAction=true,get_TargetPlIndex=0})})
local function sample(t,now_name,id,extra)
    local o={target_unique_index=id or 11,quest_id=580,target_object_address="go",distance=12,action_name=now_name}
    for k,v in pairs(extra or {})do o[k]=v end
    Intent.observe(enemy,em,o,t)
    return o.enemy_intent
end
local first=sample(1,a)
assert(first.next_name==b and first.next_index==2 and first.state=="change_requested"
    and first.first_seen==1 and first.argument_player_index==0)
assert(sample(1.01,a)==first and reads==1)
assert(sample(1.02,b)==nil and reads==1)
current.get_Index=2
local arrived=sample(1.06,b)
assert(arrived.next_name==nil and arrived.realized==1 and arrived.last_transition.kind=="realized"
    and arrived.last_transition.elapsed>.05)
next_name=c;next_id.get_Index=3
assert(sample(1.12,b).next_name==c)
next_name=a;next_id.get_Index=1
local replaced=sample(1.18,b)
assert(replaced.replaced==1 and replaced.next_name==a)
controller.get_ActionEndTrigger=true
local ended=sample(1.24,b)
assert(ended.next_name==nil and ended.state=="ending" and ended.cleared==1)
controller.get_ActionEndTrigger=false;next_name=b
assert(sample(1.30,b).next_name==nil) -- different ID, identical action class
next_name=c;next_id.get_Index=-1
assert(sample(1.36,b).state=="no_next_id")
next_id.get_Index=3
assert(sample(1.42,b).next_name==c)
assert(sample(1.46,b,11,{target_hp=0})==nil and sample(1.47,b).realized==0)
assert(sample(1.53,b,77).replaced==0 and sample(1.59,b,77,{distance=41})==nil)
Intent.reset()
assert(sample(1.65,a).last_transition==nil)
local enums={NONE=-1,ANGRY_BEGIN=0,COMBAT_BEGIN=5,FLASH_END=10}
sdk={find_type_definition=function()return {get_field=function(_,name)
    if enums[name]~=nil then return {get_data=function()return enums[name]end}end
end}end}
local flags={get_IsAngry=false,get_IsCombatPlNotDummy=false,get_IsFlash=false,get_IsAcceptFlash=true}
local browser=obj(flags)
local rage={get_Value=37,get_LimitValue=100,get_IsReadyActivate=false}
local sgn={get_StateSignActionType=-1,get_Conditions=obj({get_Angry=obj(rage),get_Flash=obj({get_FlashResistLevel=2})})}
local function state(t,id,range)
    local o={target_unique_index=id or 11,quest_id=580,target_object_address="go",distance=range or 60}
    Intent.conditions(browser,obj(sgn),o,t)
    return o.enemy_state
end
assert(state(2).sign_name=="NONE")
flags.get_IsCombatPlNotDummy=true;sgn.get_StateSignActionType=5
local started=state(2.11)
assert(started.last_sign_edge.name=="COMBAT_BEGIN" and started.combat_started_at==2.11 and started.angry_value==37)
flags.get_IsAngry=true;sgn.get_StateSignActionType=0
local angry=state(2.22)
assert(angry.angry_started_at==2.22 and angry.last_sign_edge.name=="ANGRY_BEGIN" and angry.angry_limit==100)
assert(state(2.34).last_sign_edge.at==2.22)
assert(state(2.46,12).last_sign_edge==nil and state(2.58,12).angry_started_at==nil)
assert(state(2.70,12,78)==nil)
print("Native queued actions: timing, identity, distinct IDs, end signals, transition proof, replacement and reset passed")
