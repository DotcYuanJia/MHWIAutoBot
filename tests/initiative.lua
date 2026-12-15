local S=dofile("tests/fixtures/offset_probe.lua")
local I=require("orange.policy.initiative")
local Flow=require("orange.policy.flow")
local Travel=require("orange.policy.travel")
local X=require("orange.exchange")
local Duel=require("orange.duel")

local function sample()
    local c,o=S.sample(true,S.moves[1],4)
    o.quest_id,o.selected_mission_id=609,609
    o.aim_candidate_uid=o.target_unique_index
    o.aim_candidates={{kind="head",age=.04,distance=3,height=1,bearing_deg=3}}
    o.aim_kind,o.aim_distance,o.aim_bearing_deg="head",3,3
    o.head_age,o.aim_age=.03,.04
    o.health,o.max_health,o.stamina_ratio=142,150,.91
    o.action_name="app.Em0156_00Action.cDamageCriticalHit"
    o.motion_bank_id,o.motion_id,o.action_frame=3,79,8
    o.weak_damage_action=true
    o.in_combat=true
    return c,o
end

-- Active moment is calculated independently of the normal/enraged rate.
do
    assert(X.critical_left(0)>450 and X.critical_left(0)<480)
    assert(X.critical_left(180)>X.critical_left(220))
    assert(X.critical_left(340)==0)
    local c,o=sample()
    o.action_frame=100
    for _,rate in ipairs({42,58,72}) do
        o.rey_tempo={rate=rate,serial=1}
        X.observe(c,o,1,"cDamageCriticalHit","cMove")
        assert(o.exchange.frames==X.critical_left(100))
    end
    o.enemy_intent={change_requested=true}
    X.observe(c,o,1.1,"cDamageCriticalHit","cMove")
    assert(o.exchange.frames==0)
end
-- A side-step throttle cannot own a new, confirmed opening.
do
    local c,o=sample()
    c.last_input,c.last_input_at,c.next_input="strafe",9.97,10.31
    local i,note=c:step(o,10)
    assert(i and (i.action=="attack" or i.action=="charge"),note)
    assert(o.offense and o.offense.window=="stagger" and o.offense.resumed=="strafe")
    assert(o.hunt_mode=="combat" and not o.interaction)
end
do
    local c,o=sample()
    c.hunter_move,c.hunter_since="cDash",4.2
    o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.drawn=false
    o.exchange={stage="slam",frames=110}
    local ctx={move="cBladeSlam",hunter_move=c.hunter_move,strike={kind="head",reachable=true}}
    I.plan(c,o,5,ctx)
    local d={offense=ctx.offense,interaction={source="motion"}}
    assert(not I.arbitrate(c,o,5,d) and ctx.offense.early)
    ctx.offense.early,ctx.offense.open=nil,nil
    d.interaction={source="storm",eta=.19}
    assert(I.arbitrate(c,o,5,d)==Flow.next and not ctx.offense.early)
    d.interaction={source="motion"}
    ctx.offense.left=.91
    assert(I.arbitrate(c,o,5,d)==Flow.next and not ctx.offense.early)
end
do
    local c,o=sample()
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,537,123
    o.hunter_action_name="app.Wp00Action.cPenetrateSlashHighHitWeakGround"
    o.head_distance,o.head_height,o.head_bearing_deg,o.head_facing_bearing_deg=16,10,118,123
    o.gs_tracks.dodge={index=3,source="bits",pre=true,open=false}
    o.aim_candidates[1].distance=13
    o.aim_distance=13
    o.cancel_pre_dodge=true
    o.action_frame=31
    local i,why=c:step(o,10)
    assert(i and i.close_route=="pierce_roll" and i.action=="dodge",why)
    assert(o.duel.terrain=="level_unmapped" and not o.interaction)
    assert(not (c:step(o,10.06) or {}).close_route)
    o.ground_events={{id=29,at=11.5}}
    c.recovery_sent=nil;c.next_evade=0
    assert(not Duel.pierce_line(c,o,11,c.hunter_move,"cDamageCriticalHit"))
end
do
    local c,o=sample()
    o.mounted,o.aim_active,o.drawn,o.in_combat,o.distance=true,false,false,false,189
    o.hunter_action_name="app.PlayerCommonAction.cPorterRideDash"
    o.mount_navigating=true
    o.action_name="app.Em0156_00Action.cSearchFly"
    o.inventory={mega_demondrug=3}
    o.buffs={drug=0}
    c.charge_until,c.offset_cast=10.5,{move="cHook"}
    local key,note=c:step(o,10)
    assert(o.decision_stage=="transit" and o.hunt_mode=="seikret",note)
    assert(not c.charge_until and not c.offset_cast and not o.offense)
    assert(not key and note=="riding to target",note)
end
-- One first legal choice after shoulder, with enough time to cancel.
do
    local c,o=sample()
    c.hunter_move,c.hunter_since="cTackle",4
    o.hunter_action_name="app.Wp00Action.cTackle"
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,217,34
    o.gs_flags.tackle_category,o.gs_flags.tackle_index=2,17
    o.gs_tracks.offset={pre=true,open=false,source="bits"}
    o.exchange={stage="roar",frames=132}
    local function next_action() return Duel.short_end(c,o,5,"cTackle","cRoar") end
    o.storm={lead=.4}
    assert(not next_action())
    o.storm=nil
    o.exchange.frames=89
    assert(not next_action())
    o.exchange.frames=350
    assert(not next_action())
    o.exchange.frames=114
    o.health_ratio=.51
    assert(not next_action())
    o.health_ratio=.9
    local i=next_action()
    assert(i and i.action=="attack" and i.quick_rise and not next_action())
    local life=require("orange.action_lifecycle")
    life.record(c,o,5,i)
    o.hunter_action_name="app.Wp00Action.cParryCharge"
    life.observe(c,o,5.13)
    assert(not o.order_result)
    o.hunter_action_name="app.Wp00Action.cUpSlash"
    life.observe(c,o,5.2)
    assert(o.order_result.quick_rise and o.order_result.state=="observed")
end
-- A second electric jab should not lose RT to chasing or healing.
do
    local GS=require("orange.gs_planner")
    local c,o=S.sample(true,S.moves[4],18)
    o.motion_bank_id,o.motion_id,o.distance=2,78,13.4
    o.head_axis_offset,o.head_facing_player_deg=1.46,13.1
    o.offense={goal="close"}
    o.rey_attention={player=true}
    local i={action="strafe",sprint=true,duration=.36,side_item="max_potion"}
    assert(GS.keep_drawn(o,"cAttackToWalkLater",i))
    assert(i.face_step and not i.sprint and not i.side_item and o.offense.keep_drawn=="thrust")
    o.rey_attention,o.enemy_target_age,o.hostile_target_is_player=nil,.1,false
    assert(GS.thrust_line(o)=="thrust")
    o.enemy_target_age=.3
    assert(not GS.thrust_line(o))
    o.rey_attention={player=false}
    o.rey_attention.player,o.targeting_player=false,false
    assert(not GS.thrust_line(o))
    o.head_axis_offset,o.head_facing_player_deg=.20,1.24
    local j={action="approach",exit_focus=true}
    assert(GS.keep_drawn(o,"cAimWalk",j) and not j.exit_focus and j.face_step)
    o.head_age=.33
    assert(not GS.thrust_line(o))
    o.head_age,o.action_frame=.02,52
    assert(not GS.thrust_line(o))
    o.action_frame,o.mounted=26,true
    assert(not GS.thrust_line(o))
    o.mounted,o.head_axis_offset=false,5
    local k={action="approach",sprint=true}
    assert(not GS.keep_drawn(o,"cMove",k) and k.sprint)
    o.hit_forecast={uid=o.target_unique_index,entry=.19,source="active",complete=true,at=12}
    o.distance,o.body_attack_at=9,13
    assert(not GS.keep_drawn(o,"cMove",k))
    o.body_attack_at=12
    assert(GS.keep_drawn(o,"cMove",k) and not k.sprint and o.offense.keep_drawn=="contact")
end
-- No full parry was confirmed. Only use the normal 480 movement exit
-- after actual stagger, and keep that distinct from the chase.
do
    local c,o=sample()
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,480,57
    o.hunter_action_name="app.Wp00Action.cParrySlashHitM"
    o.aim_distance,o.aim_bearing_deg=9,18
    o.exchange={stage="stagger",frames=100}
    local ctx={offense={goal="close",open=true},move="cDamageMax",hunter_move="cParrySlashHitM"}
    local function step() return I.after_counter(c,o,5,ctx) end
    assert(not step())
    o.hunter_action_frame=59
    o.storm={lead=.09}
    assert(not step())
    o.storm,o.offset_response=nil,{proof="hunter_success_and_target"}
    assert(not step())
    o.offset_response=nil
    o.exchange.stage="windup"
    assert(not step())
    o.exchange.stage="stagger"
    local i=step()
    assert(i and i.action=="approach" and i.offset_exit and not i.sprint and not i.offset_follow)
end
-- Simulate the rescue state and the unchanged pouch independently of
-- the historical policy. Combat replay does not dispatch GUI items.
do
    local c,o=sample()
    local rider=require("orange.rider")
    o.mounted,o.drawn,o.health,o.health_ratio=true,false,1,1/150
    o.target_position,o.distance={x=20,y=0,z=0},20
    o.inventory={mega_potion=3}
    c.rescue={riding_since=0,side_attempt=true}
    c.next_mount=0
    local function step(t,crossing)
        return c:steer_mount(o,t,"cRoar","roar","cPorterRideRun",crossing,0)
    end
    o.item_pending=true
    local i=step(4.3)
    assert(i.action=="strafe" and not i.side_item and c.rescue)
    o.item_pending=false
    i=step(4.5,"wing")
    assert(i.action=="strafe" and not i.side_item and c.rescue)
    i=step(4.7)
    assert(i.action=="strafe" and not i.sprint and i.side_item=="mega_potion")
    i=step(5)
    assert(i.action=="strafe" and not i.side_item)
    assert(step(8.6).action=="dismount" and not c.rescue)
    c.rescue={riding_since=0}
    o.health_ratio=.38
    assert(rider.read(c,o,10.3,"cPorterRideRun","cRoar")=="dismount")
end
-- Moving item requests must not perpetually renew a ground retreat.
do
    local c,o=sample()
    local retreat=require("orange.policy.retreat")
    o.drawn,o.stamina_ratio,o.health_ratio,o.distance=false,.84,.35,19
    o.inventory={max_potion=2,mega_potion=10}
    local ctx={offense={goal="close"},hunter_move="cDash",item_safe=true,item_on_foot=true,move="cMove"}
    local i=retreat.step(c,o,2,ctx,false,18)
    assert(i and i.sprint and i.side_item=="max_potion")
    o.item_pending,o.pending_item_name=true,"max_potion"
    retreat.step(c,o,5,ctx,false,18)
    assert(c.retreat_at==2)
    o.item_pending=false
    assert(not retreat.step(c,o,6.4,ctx,false,18))
    o.health_ratio,o.porter_call_enabled=.11,true
    c.missed_on_foot={max_potion={after=4},ancient_potion={after=60}}
    i=retreat.step(c,o,6.5,ctx,false,18)
    assert(i and i.action=="mount" and c.rescue)
end
-- 8fa389: a false move flag persisted until the forced get-up. Request
-- movement on the settling frame, never an attack, sprint or queued A.
do
    local c,o=sample()
    o.hunter_action_name="app.PlayerCommonAction.cLandSmashLeft"
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=14,60,38
    o.prone,o.move_action_enabled,o.damage_action,o.porter_call_enabled=true,false,false,true
    o.action_name="app.Em0156_00Action.cToSlashRightDoubleSecond"
    o.motion_bank_id,o.motion_id,o.action_frame=2,86,199
    assert(not c:step(o,1))
    local i=c:step(o,1.13)
    assert(i and i.action=="strafe" and not i.sprint and not i.side_item and o.ground_recovery.choice=="rise")
    assert(not c:step(o,1.21))
    o.ground_events={{x=.5,y=0,z=0,radius=2,at=1.6}}
    assert(not c:step(o,1.42) and o.ground_recovery.why=="discharge")
    o.ground_events=nil
    o.action_name="app.Em0156_00Action.cSlashRightDouble"
    o.motion_id,o.action_frame=87,99
    assert(not c:step(o,1.6) and o.ground_recovery.choice=="hold")
    o.health_ratio=.12
    assert(c:step(o,1.75).action=="rescue_mount")
    assert(not c:step(o,1.85))
end
do
    local Rider=require("orange.rider")
    for _,m in ipairs({"cSearchFly","cSmellSearchMaxFly","cSmellSearchMinFly"}) do
        local c,o=sample()
        o.mounted,o.drawn,o.in_combat,o.mount_navigating=true,false,false,true
        o.target_airborne,o.head_bearing_deg=true,5
        o.target_position={x=11,y=4,z=0}
        assert(not Rider.read(c,o,1,"cPorterRideRun",m))
        assert(Rider.read(c,o,1.24,"cPorterRideRun",m)=="dismount")
        o.target_position.x=15
        assert(not Rider.read(c,o,1.48,"cPorterRideRun",m))
        o.storm={lead=.22}
        assert(not Rider.read(c,o,1.72,"cPorterRideRun",m))
    end
end
print("Attack planning, stagger exit, early rise, rescue and Seikret routing passed")
