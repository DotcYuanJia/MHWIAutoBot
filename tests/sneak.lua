local Sneak=require("orange.sneak")
local function obj(fields) return {call=function(_,k,...)
    local v=fields[k];if type(v)=="function" then return v(...)end;return v
end} end
local game_obj={}
local player_aim={}
local hunter=obj({get_GameObject=game_obj,get_SightController=obj(player_aim)})
local flags={get_IsCombatPl=false,get_IsCombatEm=false,get_StealthIconPos={x=0,y=2,z=1},
    ["isEnableStealthAttack(via.GameObject)"]=function(actor)assert(actor==game_obj);return false end}
local browser=obj(flags)
local facing={forward_x=0,forward_z=1}
local camera={[2]={x=0,y=0,z=-1}}
local position={x=5,y=0,z=12}
local function sample(now)
    local o={quest_id=450,playing=true,target_found=true,target_id=23,target_unique_index=51,
        target_position={x=0,y=0,z=0},player_position=position,in_combat=false,
        distance=13,drawn=false,mounted=false,move_action_enabled=true,health_ratio=1,weapon_type=0}
    Sneak.observe(browser,hunter,o,facing,camera,now)
    return o
end
local function ref(id,uid)return obj({get_EmID=id,get_UniqueIndex=uid})end
local c=Sneak.new()
local obs=sample(1)
local intent,reason,r=c:step(obs,1)
assert(r.handled and (intent.action=="turn" or intent.action=="approach"))
assert(not obs.sneak.behind and obs.sneak.rear_distance>10 and intent.action~="sneak_attack")
flags["isEnableStealthAttack(via.GameObject)"]=true
player_aim.get_RayHitEnemyStealthAttack=ref(23,999)
obs=sample(1.5)
assert(obs.sneak.eligible and not obs.sneak.sight_match)
intent,reason,r=c:step(obs,1.5)
assert(not intent or intent.action~="sneak_attack")
player_aim.get_RayHitEnemyStealthAttack=ref(23,51)
obs=sample(2)
intent,reason,r=c:step(obs,2)
assert(not intent or intent.action~="sneak_attack")
position={x=0,y=0,z=-3}
obs=sample(2.2)
intent,reason,r=c:step(obs,2.2)
assert(intent.action=="sneak_attack" and r.attempts==1)
obs.hunter_action_name="app.Wp00Action.cStealthAttack"
intent,reason,r=c:step(obs,2.3)
assert(not intent and r.executed and r.handled)
obs.last_hit_action=obs.hunter_action_name;obs.last_hit_damage=200;obs.last_hit_time=2.35
intent,reason,r=c:step(obs,2.4)
assert(not intent and not r.handled and r.hit_confirmed and r.damage==200)
local function no_f(obs)
    local x=Sneak.new();local a=x:step(obs,3)
    assert(not a or a.action~="sneak_attack")
end
obs=sample(3);obs.in_combat=true;no_f(obs)
obs=sample(3);obs.mounted=true;no_f(obs)
obs=sample(3);obs.drawn=true;no_f(obs)
obs=sample(3);obs.sneak.at=1;no_f(obs)
obs=sample(3);obs.sneak.combat_monster=true;no_f(obs)
obs=sample(3);obs.health_ratio=.3;no_f(obs)
c=Sneak.new();obs=sample(4);obs.move_action_enabled=false;c:step(obs,4)
obs=sample(4.3);obs.sneak.eligible=false
intent,reason,r=c:step(obs,4.3);assert(reason=="sneak_eligibility_lost" and not r.handled)
c=Sneak.new();obs=sample(10);obs.sneak.sight_match=false;c:step(obs,10)
obs=sample(18);intent,reason,r=c:step(obs,18);assert(reason=="opening_window_expired" and not r.handled)
-- 8c726e: the hunter can be "move enabled" during the scripted mounted jump,
-- and the monster's eligible bit flickers *before* a usable on-foot prompt.
c=Sneak.new()
local function replay(t,ride,mounted,eligible,sight)
    local o=sample(t)
    o.hunter_action_name="app.PlayerCommonAction."..ride
    o.mounted,o.sneak.eligible,o.sneak.sight_match=mounted,eligible,sight
    return c:step(o,t)
end
intent,reason,r=replay(44.98,"cPorterRideStepFallJump",true,false,false)
assert(not intent and r.handled and reason=="wait_for_grounded_ride")
intent,reason,r=replay(45.53,"cPorterRideRun",true,false,false)
assert(intent.action=="dismount" and r.dismount_requests==1)
intent,reason,r=replay(45.69,"cPorterRideRun",true,true,false)
assert(not intent and r.handled)
intent,reason,r=replay(46.69,"cPorterDismountMoving",true,true,false)
assert(not intent and r.handled)
intent,reason,r=replay(48.75,"cPorterDismountLandMoving",false,false,false)
assert(not intent and r.handled and reason=="finish_dismount_before_sneak")
intent,reason,r=replay(52.09,"cIdle",false,false,false)
assert(r.handled and intent and (intent.action=="turn" or intent.action=="approach"))
intent,reason,r=replay(52.48,"cRun",false,true,true)
assert(intent.action=="sneak_attack" and r.attempts==1)
-- An ignored ground dismount can be retried once, never in another jump.
c=Sneak.new()
assert(replay(60,"cPorterRideIdle",true,false,false).action=="dismount")
assert(replay(60.4,"cPorterRideRun",true,false,false)==nil)
assert(replay(61.5,"cPorterRideStepJump",true,false,false)==nil)
assert(replay(61.7,"cPorterRideRun",true,false,false).action=="dismount")
intent,reason,r=replay(63.2,"cPorterRideIdle",true,false,false)
assert(not intent and not r.handled and reason=="dismount_not_confirmed")
-- Dangerous contact always releases the opener even during a transition.
c=Sneak.new()
obs=sample(65)
obs.hunter_action_name="app.PlayerCommonAction.cPorterRideDash"
obs.mounted,obs.mount_navigating,obs.distance=true,true,19.77
obs.sneak.sight_match,obs.sneak.eligible,obs.sneak.behind=false,true,true
obs.sneak.rear_bearing,obs.sneak.rear_distance=5,17
intent,reason,r=c:step(obs,65)
assert(not intent and r.handled and reason=="ride_to_rear_dismount")
obs.sneak.at,obs.distance=65.5,13.9
assert(c:step(obs,65.5).action=="dismount")
obs.sneak.at,obs.mounted=66.4,false
obs.hunter_action_name="app.PlayerCommonAction.cPorterDismountLandMoving"
assert(c:step(obs,66.4).action=="approach","walk immediately after a grounded landing")
c=Sneak.new(); replay(70,"cPorterRideStepFallJump",true,true,false)
obs=sample(70.1);obs.mounted=true;obs.in_combat=true
intent,reason,r=c:step(obs,70.1)
assert(intent==nil and not r.handled and reason=="monster_engaged")
-- c72561 94.047 s: the neck/head-facing angle was 155.07°, the root-side
-- flag false. Replay this specific exception without widening the F gate.
local function close_rey()
    local o=sample(100)
    o.target_profile,o.target_legendary="rey_dau",2
    o.distance,o.head_distance,o.head_facing_player_deg,o.head_age=2.44,3.68,155.07,0.049
    o.sneak.behind,o.sneak.eligible,o.sneak.sight_match=false,true,true
    return o
end
c=Sneak.new();obs=close_rey()
intent,reason,r=c:step(obs,100)
assert(intent and intent.action=="sneak_attack" and r.prompt_geometry=="king_rey_close_head_rear")
obs.sneak.at=100.2
assert(c:step(obs,100.2)==nil and r.attempts==1)
for _,change in ipairs({
    function(o)o.sneak.sight_match=false end,
    function(o)o.sneak.eligible=false end,
    function(o)o.sneak.uid=o.target_unique_index+1 end,
    function(o)o.sneak.combat_monster=true end,
    function(o)o.sneak.combat_player=true end,
    function(o)o.in_combat=true end,
    function(o)o.head_facing_player_deg=129.9 end,
    function(o)o.head_age=0.151 end,
    function(o)o.sneak.at=99.84 end,
    function(o)o.distance=3.01 end,
    function(o)o.head_distance=5.01 end,
    function(o)o.target_profile="generic" end,
    function(o)o.target_legendary=1 end,
}) do
    obs=close_rey();change(obs)
    local a=Sneak.new():step(obs,100)
    assert(not a or a.action~="sneak_attack")
end
do
    local pad=Sneak.new({input_backend="gamepad"})
    local o=close_rey()
    o.hunter_action_name="app.PlayerCommonAction.cRun"
    o.sneak.behind,o.sneak.sight_match=true,false
    o.sneak.target_bearing,o.sneak.rear_distance,o.distance=8,9,12
    local move=pad:step(o,100)
    assert(move.stick==1 and move.duration>.20 and not move.sprint)
    o.sneak.at=108
    local _,why,report=pad:step(o,108)
    assert(why=="opening_window_expired" and not report.handled)
    o.distance,o.sneak.at,o.sneak.sight_match=7.5,108.1,true
    assert(pad:step(o,108.1).action=="sneak_attack")
    o.sneak.at=108.2
    assert(not pad:step(o,108.2) and pad.report.attempts==1)
end
do
    local function run_in()
        local c=Sneak.new({input_backend="gamepad"})
        local o=close_rey()
        o.quest_id,o.target_id=450,23
        o.player_position,o.target_position={x=0,y=1,z=0},{x=6,y=2,z=0}
        o.hunter_action_name="app.PlayerCommonAction.cRun"
        o.sneak.behind,o.sneak.sight_match,o.sneak.eligible=true,false,true
        o.sneak.target_bearing,o.sneak.rear_distance,o.distance=5,3.5,6.6
        o.head_facing_player_deg=152
        return c,o
    end
    local a,b=run_in()
    b.distance,b.sneak.rear_distance,b.action_name=9.8,6.9,"app.Em0156_00Action.cWalk"
    assert(a:step(b,100).rear_approach)
    a,b=run_in()
    b.distance,b.sneak.rear_distance,b.action_name=9.8,6.9,"app.Em0156_00Action.cIdle"
    local hold=a:step(b,100)
    assert(not hold or hold.action~="sneak_attack")
    a,b=run_in()
    local early=select(1,a:step(b,100))
    assert(early and early.rear_approach and early.action=="sneak_attack" and a.report.attempts==1)
    b.sneak.at=100.13
    local retry=a:step(b,100.13)
    assert(not retry or retry.action~="sneak_attack")
    b.sneak.sight_match=true
    b.sneak.at=100.29
    assert(a:step(b,100.29).action=="sneak_attack" and a.report.attempts==2)
    assert(not a:step(b,100.55))
    a,b=run_in()
    assert(a:step(b,100).rear_approach)
    b.in_combat,b.hunter_action_name=true,"app.Wp00Action.cStealthAttack"
    assert(not a:step(b,100.1) and a.report.early_confirmed and a.report.attempts==1)
    for _,key in ipairs({"front","other","busy","combat","stale","high"}) do
        a,b=run_in()
        if key=="front" then b.sneak.behind=false
        elseif key=="other" then b.sneak.other_target=true
        elseif key=="busy" then b.item_pending=true
        elseif key=="combat" then b.in_combat=true
        elseif key=="stale" then b.sneak.at=99.82
        elseif key=="high" then b.target_position.y=8 end
        local i=a:step(b,100)
        assert(not i or i.action~="sneak_attack",key)
    end
end
print("Sneak: rear steering, trusted target, early gamepad input and bounded confirmation passed")
