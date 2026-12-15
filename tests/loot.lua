-- Run with Lua 5.4 in the project root.
local constants={MISSION_600100=450,EM0156_00_0=23,KING=2,CLEAR=2,ACCESS=4,UI070000=181,
    GUI070000_DLG00=349,GUI070000_DLG01=350,GUI070000_DLG02=351,RefItem_0021_00_0=568,
    REWARD=0,JUDGE=1,START=1,SEAMLESS_REWARD=2,SEAMLESS_JUDGE=3,SEAMLESS_RESULT_LIST=4,
    SEAMLESS_CONTRIBUTION=5,FIX_REWARD=6,FIX_JUDGE=7,FIX_RESULT_LIST=8,FIX_RESULT_CONTRIBUTION=9}
local managers, offline={}, true
sdk={find_type_definition=function() return {get_field=function(_,k)
    return {get_data=function()return constants[k]end}
end} end, get_managed_singleton=function(k)return managers[k]end}
package.loaded["orange.quest"]={offline=function() return offline end}
sdk.get_primary_camera=function() return nil end
local function object(data)
    return {call=function(_,k,...)local val=data[k]; if type(val)=="function" then return val(...) end;return val end,
        get_field=function(_,k)return data[k]end,get_address=function()return data end}
end
local function list(t)return object({get_Count=#t,get_Item=function(i)return t[i+1] end}) end
local function array(t)return {get_size=function()return #t end,get_element=function(_,i)return t[i+1] end} end
local target_obj=object({})
local btn={get_IconState=4}
local interaction={get_Owner=target_obj,isEnableAccess=true,get_ButtonInfo=object(btn)}
local hg={get_IsDoneHagirotiOnce=false,_IsPopCompleted=false,
    get_InteractManager=object({get_InteractController=object(interaction)})}
local em=object({get_EmID=23,get_IsMainTarget=true,get_Hagitori=object(hg)})
local browser={get_LegendaryID=2,get_StoryTargetID=101,get_IsDie=true,get_IsCapture=false,get_IsEnableHagitori=true}
local monster=object({get_Browser=object(browser),get_Object=target_obj,get_Context=object({get_Em=em}),
    get_Pos={x=0,y=0,z=0}})
managers["app.EnemyManager"]=object({["findEnemyList_EmID(app.EnemyDef.ID)"]=array({monster})})
local timed={get_IsTimeOut=false}
managers["app.MissionManager"]=object({get_QuestDirector=object({get_QuestReturnTime=object(timed)})})
local claims=0
local grid_data={getNotRecievedItemCount=2}
local grid=object({_Mode=0,_Info=object(grid_data),["receiveAll()"]=function()claims=claims+1 end})
local ctx={getState=6,get_IsView=false}
local item={get_IsReceived=false,get_ItemId=777,get_Num=2}
local results={get_MissionId=450,get_QuestEndType=2,get_RewardItems=list({object({
    get_ItemInfoSize=1,getItemInfo=function()return object(item)end})})}
local gui_data={isOpenFullScreenUI=false,isQuestResultFlowActive=false,
    getGUI=object({_Visible=true,get_IsViewMode=false,get_PartsRewardItems=grid}),
    getQuestResult=object({get_QuestResult=object(results),hasReward=true}),
    _ResultFlowHandle=object({getContext=object(ctx)})}
managers["app.GUIManager"]=object(gui_data)
local Loot=require("orange.loot")
local obs={playing=true,quest_id=450,success=true,player_ready=true,move_action_enabled=true,
    player_position={x=0,y=0,z=0},target_found=true,target_proof="main_target",target_id=23,target_legendary=2}
local loot=Loot.new({asset_id="600100",mission_id=450,enemy_id=23,legendary_id=2,story_target_id=101,enemy_symbol="EM0156_00_0",legendary="KING"})
assert(select(3,loot:step(0,obs))==nil)
loot:observe(obs)
offline=false;assert(loot:step(0,obs)=="blocked");offline=true
browser.get_IsCapture=true
local _,_,intent,report=loot:step(0,obs);assert(intent==nil and report.carving=="captured")
browser.get_IsCapture=false;timed.get_IsTimeOut=true
assert(select(3,loot:step(1,obs))==nil)
timed.get_IsTimeOut=false; gui_data.isOpenFullScreenUI=true
assert(select(3,loot:step(2,obs))==nil)
gui_data.isOpenFullScreenUI=false
-- b054e0 showed F on the tracked dead Rathalos at 0.68 m even though
-- the interaction controller reported no prompt. Require identity first.
local fallback=Loot.new(loot.goal)
btn.get_IconState=0
obs.mounted,obs.drawn=false,false
obs.player_position.x=.68
fallback:observe(obs)
assert(select(3,fallback:step(2.1,obs))==nil)
fallback.address=tostring(target_obj:get_address())
assert(select(3,fallback:step(2.2,obs)).action=="confirm")
assert(fallback.report.access_proof=="tracked_dead_and_carvable")
local slope=Loot.new(loot.goal)
slope.address=tostring(target_obj:get_address())
slope:observe(obs)
obs.player_position.x,obs.player_position.y=.23,2.04
assert(select(3,slope:step(2.25,obs)).action=="confirm")
assert(math.abs(slope.report.horizontal-.23)<.001 and slope.report.carcass_distance>2)
assert(select(3,slope:step(4.25,obs)).action=="confirm")
assert(select(3,slope:step(6.25,obs)).action=="strafe")
obs.player_position.y=4
assert(not select(3,slope:step(7.3,obs)),"reject a different ledge")
obs.player_position.y=0
btn.get_IconState=4
assert(select(3,loot:step(3,obs)).action=="confirm")
obs.hunter_action_name="app.PlayerCommonAction.cHagitori"
assert(select(3,loot:step(4,obs))==nil)
hg._IsPopCompleted=true;obs.hunter_action_name=nil
_,_,intent,report=loot:step(5,obs)
assert(intent==nil and report.carving=="exhausted" and report.carve_animations==1)
do
    local quick=Loot.new(loot.goal,"gamepad")
    quick:observe(obs)
    quick.address=tostring(target_obj:get_address())
    obs.playing=false
    obs.hunter_action_name="app.PlayerCommonAction.cIdle"
    timed.get_Timer,timed.get_Limit=.6,60
    hg._IsPopCompleted=false
    browser.get_IsEnableHagitori=false
    local phase,_,early=quick:step(6,obs)
    assert(phase=="loot" and early.mode=="camera" and early.duration<.13)
    assert(not select(3,quick:step(6.1,obs)))
    timed.get_Timer=23
    quick.report.carve_requests,quick.report.carve_animations=2,2
    assert(not select(3,quick:step(29,obs)))
    assert(not select(3,quick:step(30,obs)))
    quick.report.carve_requests=3
    obs.hunter_action_name="app.PlayerCommonAction.cHagitori"
    assert(not select(3,quick:step(31,obs)))
    obs.hunter_action_name="app.PlayerCommonAction.cIdle"
    assert(not select(3,quick:step(32,obs)))
    local p,_,order=quick:step(32.55,obs)
    assert(p=="loot" and order.mode=="return" and order.duration==1.6 and order.carved==3)
    assert(quick:step(33,obs)=="loot" and not select(3,quick:step(33.6,obs)))
    timed.get_Timer=59
    assert(not select(3,quick:step(40,obs)))
    timed.get_Timer,timed.get_Limit=nil,nil
    browser.get_IsEnableHagitori=true
    hg._IsPopCompleted=true
    obs.playing=true
    obs.hunter_action_name=nil
end
gui_data.isQuestResultFlowActive=true; results.get_MissionId=451
assert(select(3,loot:step(6,obs))==nil and claims==0)
results.get_MissionId=450;ctx.get_IsView=true
assert(select(3,loot:step(7,obs))==nil and claims==0)
ctx.get_IsView=false
assert(select(3,loot:step(8,obs))==nil and claims==1)
assert(select(3,loot:step(10,obs))==nil and claims==1)
ctx.getState=8
assert(select(3,loot:step(11,obs)).action=="confirm" and loot:settled(), "No receipt needed on the actual summary")
item.get_IsReceived=true
assert(not select(3,loot:step(12,obs)) and loot:settled())
assert(loot.report.materials[1].item_id==777 and loot.report.materials[1].quantity==2)
local dialog={get_NotifyWindowId=349,get_DefaultIndex=1}
gui_data.getNotifyWindowModule=object({_CurInfoApp=object(dialog),["exists(app.GUINotifyWindowDef.ID)"]=true})
assert(select(3,loot:step(14,obs)).action=="back")
dialog.get_NotifyWindowId,dialog.get_DefaultIndex=568,0
assert(select(3,loot:step(15,obs)).action=="confirm")
dialog.get_NotifyWindowId=351
assert(select(3,loot:step(16,obs)).action=="confirm" and loot.report.claims.REWARD.sent_to_box)
assert(select(3,loot:step(16.1,obs))==nil)
assert(select(3,loot:step(16.95,obs)).action=="confirm" and claims==1)
dialog.get_NotifyWindowId=350
assert(loot:step(17,obs)=="blocked" and loot.report.sale_receipt)
-- A different selected hunt must accept its own result and reject the pilot's.
local other=Loot.new({asset_id="101000",mission_id=76,enemy_id=19,legendary_id=0})
local other_obs={playing=true,quest_id=76,result=true,player_ready=true}
other:observe(other_obs)
gui_data.getNotifyWindowModule=nil
ctx.getState=8
assert(select(3,other:step(18,other_obs))==nil and not other:settled())
results.get_MissionId=76
assert(select(3,other:step(19,other_obs)).action=="confirm" and other:settled())
do
    local j=Loot.new({asset_id="650002",mission_id=609,enemy_id=23,legendary_id=2},"gamepad")
    local role={playing=true,quest_id=609,result=true,player_ready=true}
    j:observe(role)
    results.get_MissionId=609
    ctx.getState=7
    grid._Mode=1
    gui_data.getGUI=object({_Visible=true,get_IsViewMode=false,
        get_PartsRewardItems=object({_Mode=1,_Info=object(grid_data),["receiveAll()"]=function()claims=claims+1 end})})
    grid_data.getNotRecievedItemCount=5
    local before=claims
    assert(select(3,j:step(22,role))==nil and claims==before+1)
    assert(select(3,j:step(24,role))==nil and claims==before+1)
    gui_data.getNotifyWindowModule=object({_CurInfoApp=object(dialog),["exists(app.GUINotifyWindowDef.ID)"]=true})
    dialog.get_NotifyWindowId=351
    assert(select(3,j:step(24.1,role)).action=="confirm")
    gui_data.getNotifyWindowModule=nil
    grid_data.getNotRecievedItemCount=0
    assert(select(3,j:step(24.25,role))==nil)
    grid_data.getNotRecievedItemCount=5
    assert(select(3,j:step(24.4,role))==nil and not j.report.claims.JUDGE.verified)
    assert(select(3,j:step(24.6,role))==nil and claims==before+1)
    assert(select(3,j:step(25.3,role))==nil and claims==before+2)
    assert(select(3,j:step(27.3,role))==nil and claims==before+2)
    assert(j.report.claims.JUDGE.reopened==1 and j.report.claims.JUDGE.remaining==5)
    grid_data.getNotRecievedItemCount=0
    j:step(27.4,role)
    assert(j.report.claims.JUDGE.verified and j.report.claims.JUDGE.remaining==0)
end
print("loot gates, native Receive All request, receipt reconciliation and summary passed")
