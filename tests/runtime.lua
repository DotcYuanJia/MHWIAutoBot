-- From the project root: lua tests/runtime.lua
local observation = {quest_id=450, player_ready=true, playing=true, weapon_type=0,
    target_found=true, target_unique_index=7, health_ratio=1, mounted=false, distance=12}
local active, result, verified = true, false, false
local function object(methods)
    return {call = function(_, name, ...) if methods[name] then return methods[name](...) end end}
end
local function value(v) return function() return v end end
local director = object({isQuestClearShowing = value(false)})
local mission = object({get_IsActiveQuest = function() return active end, get_QuestDirector=value(director)})
local gui = object({isQuestResultFlowActive = function() return result end, isOpenFullScreenUI=value(false)})
sdk = {get_managed_singleton = function(name)
    if name == "app.MissionManager" then return mission end
    if name == "app.GUIManager" then return gui end
end}
local stages = {}
local goal = {mission_id=450, asset_id="600100", enemy_name="Rey Dau", title="Silent Flash"}
package.loaded["orange.quest"] = {offline=value(true), available=value(true),
    resolve=function(selector)
        if not selector or selector=="600100" then return goal end
        return nil, "unknown quest"
    end}
package.loaded["orange.items"] = {}
package.loaded["orange.hits"] = {observe=function() end,reset=function() end,suspend=function() end}
package.loaded["orange.supply"] = {stop=function() end}
package.loaded["orange.sensors"] = {sample=function() return observation end}
package.loaded["orange.combat"] = {new=function() return {step=function() return {action="attack"}, "sample attack" end} end}
package.loaded["orange.loot"] = {new=function()
    return {observe=function() end, settled=function() return verified end,
        step=function()
            stages[#stages+1] = result and "rewards" or "loot"
            return stages[#stages], "waiting for inventory receipt", nil, {verified=verified}
        end}
end}
local runtime = require("orange.runtime")
local function tick(t, session)
    return runtime.tick(t, true, {session=session or "test"})
end
assert(tick(1).phase == "hunt")
assert(tick(1.2).encounter == 1)
observation.aim_kind = "right_wing"
assert(tick(1.3).arrived_at == 1)
observation.target_found = false
local gap = tick(1.4)
assert(gap.phase == "target_gap" and gap.arrived_at == 1 and gap.intent == nil)
observation.target_found = true
assert(tick(1.7).encounter == 1)
observation.distance = 56
assert(tick(2).phase == "hunt")
assert(tick(3.3).phase == "travel")
observation.distance = 11
assert(tick(4).encounter == 2)
observation.target_unique_index = 8
assert(tick(4.2).encounter == 3)
observation.success = true
assert(tick(5).phase == "loot")
result, observation.result = true, true
assert(tick(6).phase == "rewards")
active, result, observation.result, observation.playing = false, false, false, false
assert(tick(7).phase == "unconfirmed")

active, result, observation.result, observation.playing, observation.success = true, false, false, true, false
assert(tick(10, "next").phase == "hunt")
observation.success = true
assert(tick(11, "next").phase == "loot")
result, observation.result, verified = true, true, true
assert(tick(12, "next").phase == "rewards")
active, result, observation.result, observation.playing = false, false, false, false
assert(tick(13, "next").phase == "complete")

-- Repeating the same event: the result module initially exposes the
-- old failed record, despite a confirmed live kill in this session.
local old_gui=gui
local old_find=sdk.find_type_definition
local ending=3
sdk.find_type_definition=function()
    return {get_field=function(_,k)return {get_data=value(k=="CLEAR" and 2 or 3)} end}
end
local results=object({get_MissionId=value(450),get_QuestEndType=function()return ending end,
    get_ClearTime=function()return ending==3 and 1682420 or 2338700 end,get_JoinMemberNum=value(1)})
gui=object({isQuestResultFlowActive=function()return result end,isOpenFullScreenUI=value(false),
    getQuestResult=value(object({get_QuestResult=value(results)}))})
active,result,observation.success,observation.result,observation.playing=true,false,false,false,true
assert(tick(14,"repeat").phase=="hunt")
observation.success=true
assert(tick(15,"repeat").phase=="loot")
result,observation.result,observation.playing,observation.success=true,true,false,false
local stale=tick(16,"repeat")
assert(not stale.intent and not stale.result_info and stale.outcome=="success")
assert(not tick(16.8,"repeat").intent)
ending=2
local accepted=tick(17,"repeat")
assert(accepted.phase=="rewards" and accepted.result_info.clear_time_ms==2338700)
active,result,observation.result=false,false,false
local paused=runtime.tick(18,false,{session="repeat"})
assert(paused.phase=="complete" and not paused.intent,"confirmed return needs no foreground input")
gui,sdk.find_type_definition=old_gui,old_find

-- A pending consumption receipt never owns the physical input stream.
active, result = true, false
observation.playing, observation.success, observation.result = true, false, false
observation.inventory, observation.buffs = {demon_powder=2}, {powder=0}
observation.player_position = {x=0,z=0}
local current, calls, sent, rejected, available = nil, 0, 0, 0, true
package.loaded["orange.combat"].new = function() return {
    step=function() return current, "engagement" end,
    item_dispatched=function() sent=sent+1 end,
    item_rejected=function() rejected=rejected+1 end
} end
package.loaded["orange.items"].quick_use = function(name)
    calls=calls+1
    assert(name=="demon_powder")
    return available, "test shortcut"
end
current={action="strafe",sprint=true,direction="left",side_item="demon_powder",duration=.38}
local moving = tick(20,"side")
assert(moving.intent==current and moving.item_request.accepted and sent==1)
assert(tick(20.06,"side").intent==current and calls==1 and observation.item_pending)
current={action="attack"}
assert(tick(20.12,"side").intent==current)
current={action="dodge",direction="right"}
assert(tick(20.18,"side").intent==current)
observation.inventory.demon_powder=1
observation.player_position={x=3,z=4}
local receipt=tick(20.24,"side")
assert(receipt.last_item.verified and receipt.last_item.distance_m==5 and receipt.intent==current)
available=false
current={action="approach",sprint=true,side_item="demon_powder"}
local refused=tick(20.3,"side")
assert(not refused.item_request.accepted and refused.intent==current and rejected==1)
current={action="attack",side_item="demon_powder"}
assert(not tick(20.36,"side").item_request and calls==2)
assert(runtime.tick(21,true,{session="inspect",operation="check",quest="600100"}).phase=="complete")
assert(runtime.tick(22,true,{session="bad",operation="hunt",quest="bogus"}).phase=="blocked")
assert(runtime.tick(23,true,{session="start",operation="hunt",quest="600100"}).quest==goal)
assert(runtime.tick(24,true,{session="start",operation="hunt",quest="other"}).phase=="blocked")
observation.quest_id=999
assert(runtime.tick(25,true,{session="another",operation="hunt",quest="600100"}).phase=="blocked")
active, observation.playing, observation.quest_id = false, false, nil
assert(runtime.tick(26,true,{session="late",operation="hunt",quest="600100",resume=true}).phase=="blocked")
active, observation.playing, observation.quest_id = true, true, 450
observation.distance,observation.max_health,observation.in_combat,observation.drawn=135,100,false,false
observation.inventory={well_done_steak=5}
local selected = 1
package.loaded["orange.items"].cursor = function() return selected,8,true end
current={action="use_item",item="well_done_steak"}
local cursor=tick(30,"meal")
assert(cursor.intent.action=="next_item" and cursor.obs.selected_item_id==1
    and cursor.obs.wanted_item_id==8 and cursor.obs.selected_item_usable==true)
selected=8
assert(not tick(30.3,"meal").intent)
assert(tick(30.45,"meal").intent.action=="use_selected")
observation.max_health=150
current={action="mount"}
assert(tick(31,"meal").last_item.verified)
selected,observation.max_health=1,100
current={action="use_item",item="well_done_steak"}
assert(tick(35,"abandon").intent.action=="next_item")
observation.in_combat,observation.distance=true,6
current={action="dodge"}
assert(tick(35.05,"abandon").intent.action=="dodge")
-- Reproduce e04d54's transition: active quest, playing=false, success
-- still false for a tick after the killing hit, then a harvest window.
active,observation.playing,observation.target_hp=true,false,0
local gap=tick(362.468,"abandon")
assert(gap.phase=="quest_end" and not gap.intent)
observation.success=true
assert(tick(362.58,"abandon").phase=="loot")
result,observation.result,verified=true,true,true
assert(tick(425,"abandon").phase=="rewards")
active,result,observation.result,observation.success=false,false,false,false
assert(tick(430,"abandon").phase=="complete")
print("runtime engagement, short observation loss, loot and settlement passed")

-- Placement uses the actual item bar. A GUI request for a barrel in 8c726e
-- produced neither a consumed stack nor a new UID.
local api=package.loaded["orange.items"]
local bars=package.loaded["orange.barrels"]
local usable,can_place=true,true
local choice,wanted=1,196
api.cursor=function(n)assert(n=="mega_barrel_bomb");return choice,wanted,usable end
api.quick_use=function()error("Barrel bypassed the selection checks")end
bars.sample=function(o)
    o.barrel_can_place,o.barrel_owned_count,o.barrel_entities=can_place,0,{}
end
goal.enemy_id,observation.target_id=24,24
active,result,observation.playing,observation.result,observation.success=true,false,true,false,false
observation.quest_id,observation.target_unique_index,observation.target_proof=450,7,"tracked_instance"
observation.action_name,observation.motion_bank_id,observation.motion_id="app.Em0156_00Action.cDamageSleep",4,40
observation.head_position,observation.player_position={x=1,y=1,z=1},{x=1.5,y=0,z=1}
observation.head_age,observation.head_height,observation.distance=0.05,1.0,5
observation.target_hp,observation.hit_count,observation.drawn,observation.mounted=1000,3,false,false
observation.hunter_action_name,observation.move_action_enabled="app.PlayerCommonAction.cRunStop",true
observation.damage_action,observation.prone=false,false
observation.inventory={mega_barrel_bomb=2}
local function placement(s,now)
    local req={at=now,kind="mega_barrel_bomb",before=2,known={}}
    observation.wakeup={uid=7,stable=now-.3,baseline=3,hp=1000,stage="verify",request=req}
    current={action="use_item",item="mega_barrel_bomb",item_mode="place"}
    return req,tick(now,s)
end
local q,out=placement("place",500)
assert(out.intent.action=="next_item" and not q.barrel_input_at and q.selection_started==500)
current=nil;choice=196
assert(tick(500.22,"place").intent==nil) -- first positive ID and usable frame
usable=false;assert(tick(500.33,"place").intent==nil) -- invalidates the positive sample
usable=true;assert(tick(500.45,"place").intent==nil)
out=tick(500.56,"place")
assert(out.intent.action=="use_selected" and out.intent.item=="mega_barrel_bomb")
assert(q.barrel_input_at==500.56 and out.item_request.path=="barrel_selected")
assert(not tick(500.7,"place").intent) -- single request
choice=14
q,out=placement("interrupt",510);assert(out.intent.action=="next_item")
current={action="dodge",direction="left"}
out=tick(510.16,"interrupt")
assert(out.intent.action=="dodge" and q.selection_cancelled and not q.barrel_input_at)
q,out=placement("wrong_target",520);assert(out.intent.action=="next_item")
current=nil;choice=196;observation.target_unique_index=8
assert(not tick(520.25,"wrong_target").intent and q.selection_cancelled and not q.barrel_input_at)
observation.target_unique_index=7
q,out=placement("awake",530);current=nil
observation.motion_id=41
assert(not tick(530.21,"awake").intent and q.selection_cancelled)
observation.motion_id=40
q,out=placement("pause",540);current=nil
runtime.tick(540.1,false,{session="pause"})
assert(q.selection_cancelled and not q.barrel_input_at)
q,out=placement("moving",550);current=nil
observation.player_position={x=1.78,y=0,z=1}
assert(not tick(550.12,"moving").intent and not q.barrel_input_at) -- still sliding, re-arm the match
observation.player_position={x=4,y=0,z=1}
assert(not tick(550.24,"moving").intent and q.selection_cancelled)
observation.player_position={x=1.5,y=0,z=1}
can_place=false
q,out=placement("cannot_place",560)
assert(not out.intent and q.selection_cancelled and not q.barrel_input_at)
print("Barrel cursor: two fresh matching frames, interruption, different target, waking and focus loss passed")

-- Only an actual new departure for this pilot arms the once-only seed.
local quest=package.loaded["orange.quest"]
quest.prepare=function()return true,"accepted" end
quest.depart=function()return "camp" end
local expected_asset="600100"
package.loaded["orange.supply"].step=function(_,asset)
    assert(asset==expected_asset); return "done",{detail="topped up"}
end
local camp_selected,camp_usable=1,true
api.cursor=function(name)
    return camp_selected,({well_done_steak=8,might_seed=125})[name],camp_usable
end
package.loaded["orange.combat"].new=function()return {
    item_dispatched=function()end,
    step=function(self,o)
        if o.max_health<150 and not self.meal_attempted then
            self.meal_attempted=true
            return {action="use_item",item="well_done_steak"},"steak"
        end
        return {action="mount"},"travel"
    end}
end
local function depart(t,session,hp,seed,asset)
    expected_asset=asset or "600100"; goal.asset_id=expected_asset
    active,result,observation.playing,observation.result,observation.success=false,false,false,false,false
    observation.quest_id,observation.accepted_quest_id=nil,-1
    observation.target_found,observation.distance,observation.health_ratio=true,90,1
    observation.in_combat,observation.drawn,observation.mounted=false,false,false
    observation.hunter_action_name,observation.move_action_enabled="app.PlayerCommonAction.cIdle",true
    observation.damage_action,observation.action_name=false,"app.Em0156_00Action.cSunbathing"
    observation.max_health,observation.inventory,observation.buffs=hp,{well_done_steak=5,might_seed=10},{seed=seed}
    assert(tick(t,session).phase=="departing")
    active,observation.playing,observation.quest_id=true,true,goal.mission_id
end
depart(600,"seed-first-window",100,0)
camp_selected=8
assert(not tick(600.1,"seed-first-window").intent)
assert(tick(600.25,"seed-first-window").intent.item=="well_done_steak")
observation.max_health=150
assert(tick(600.5,"seed-first-window").intent.action=="next_item")
camp_selected,camp_usable=125,false
assert(not tick(600.8,"seed-first-window").intent)
camp_usable=true
assert(not tick(601,"seed-first-window").intent)
local go=tick(601.12,"seed-first-window")
assert(go.intent.action=="use_selected" and go.intent.item=="might_seed" and go.item_request.path=="camp_selected")
assert(not tick(601.4,"seed-first-window").intent)
observation.buffs.seed=179.5
local verified_seed=tick(602.9,"seed-first-window")
assert(verified_seed.intent.action=="mount" and verified_seed.last_item.verified and verified_seed.last_item.name=="might_seed")
observation.buffs.seed=0
assert(tick(603.1,"seed-first-window").intent.action=="mount","one seed dispatch per departure")
depart(610,"already-buffed",150,50)
assert(tick(610.2,"already-buffed").intent.action=="mount")
depart(620,"nearby-threat",150,0)
camp_selected=1
assert(tick(620.2,"nearby-threat").intent.action=="next_item")
observation.in_combat,observation.distance=true,6
assert(tick(620.5,"nearby-threat").intent.action=="mount","unsafe cursor selection must be abandoned")
depart(630,"another-quest",150,0,"101000")
assert(tick(630.2,"another-quest").intent.action=="mount")
depart(640,"seed-timeout",150,0)
camp_selected=1
assert(tick(640.2,"seed-timeout").intent.action=="next_item")
camp_selected=125
assert(tick(647.3,"seed-timeout").intent.action=="mount","expired selection cannot use the next item")
assert(tick(648,"seed-timeout").intent.action=="mount","do not start a second selection after timeout")
print("600100 opening seed: steak first, confirmed cursor twice, timer receipt, no repeat, danger and other-quest gates passed")
