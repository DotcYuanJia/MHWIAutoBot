local S=dofile("tests/fixtures/offset_probe.lua")
local T=require("orange.gs_planner")
local A=require("orange.approach")
local D=require("orange.duel")
local X=require("orange.exchange")
local O=require("orange.offset")
local Field=require("orange.discharge")
local function sample()
    local c,o=S.sample(true,S.moves[1],10)
    o.quest_id,o.selected_mission_id=609,609
    o.aim_candidate_uid=o.target_unique_index
    o.aim_candidates={{kind="head",distance=4,height=1.5,bearing_deg=-65,age=.035}}
    o.rey_tempo={serial=1,rate=72,measured=true}
    o.health,o.stamina=134,130
    c.hunter_since,c.hunter_move=.25,"cMove"
    return c,o
end
do
    local c,o=sample()
    o.hunter_motion_id=3
    for k=0,9 do
        o.hunter_action_frame=k*.05*84
        if k==6 then o.drawn=false end
        T.observe(c,o,"cWpMoveOff",2+k*.05)
    end
    assert(o.sheathe_rate==84)
    local normal=A.score(13,0,.9,4,0)
    local fast=A.score(13,0,.9,4,0,o.sheathe_rate)
    assert(fast.run.eta+.45<normal.run.eta and fast.roll_stow.eta<normal.roll_stow.eta)
    assert(fast.roll.eta==normal.roll.eta and fast.walk.eta==normal.walk.eta)
    o.hunter_motion_id=4
    for k=0,9 do
        o.hunter_action_frame=k*.05*60
        T.observe(c,o,"cWpDodgeOff",3+k*.05)
    end
    assert(o.sheathe_rate==60)
    c:invalidate()
    assert(not c.sheathe_rate and not c.sheath_sample)
    for k=0,8 do
        o.hunter_action_frame=k*.05*84
        T.observe(c,o,"cWpDodgeOff",6+k*.3)
    end
    assert(not o.sheathe_rate)
end
do
    local c,o=sample()
    o.hunter_motion_id=129
    o.exchange={move="cTurningBite",riposte=true}
    o.motion_bank_id,o.motion_id,o.action_frame=2,129,97.7
    assert(X.before_attack(c,o,2,"cGuardReaction_Tech") and o.exchange.block=="late_bite_counter")
    o.exchange.block=nil
    o.action_frame=54
    assert(not X.before_attack(c,o,2,"cGuardReaction_Tech"))
    o.enemy_intent={end_trigger=true}
    assert(X.before_attack(c,o,2,"cGuardReaction_Tech") and o.exchange.block=="counter_at_transition")
end
do
    local c,o=sample()
    local h="cPenetrateSlashHighHitWeakGround"
    c.hunter_move=h
    o.hunter_motion_id,o.hunter_action_frame=537,54
    o.exchange={move="cDamagePrePointHit"}
    assert(D.pierce_line(c,o,1,h,"cDamagePrePointHit").action=="turn")
    o.hunter_action_frame=91
    local aim=D.pierce_line(c,o,1.18,h,"cDamagePrePointHit")
    assert(aim.action=="blade_aim" and aim.blade_yaw<0)
    o.storm={lead=.16}
    assert(not D.pierce_line(c,o,1.29,h,"cDamagePrePointHit"))
    o.storm=nil;c.pierce_follow=c.hunter_since
    assert(not D.pierce_line(c,o,1.52,h,"cDamagePrePointHit"))
end
do
    local c,o=sample()
    o.hunter_motion_id,o.hunter_action_frame=474,5.54
    o.motion_id=281
    o.gs_clock={rate=59.49}
    local cast={uid=o.target_unique_index,owner=o.target_object_address,move="cTailSlam",bank=50,windup=281,
        release=4.06,finish=5.08}
    O.begin(c,o,3,"cTailSlam",1.06,8,95.68)
    local p=c.offset_probe
    p.started=true
    local function check()return O.correct_charge(c,o,3.68,"cParryCharge","cTailSlam",cast)end
    p.lead=80;assert(not check())
    p.lead=95.68
    o.hunter_motion_id=338;assert(not check())
    o.hunter_motion_id=474
    local key=check()
    assert(key.action=="blade_aim" and key.extend_offset>.05 and key.extend_offset<=.12)
    assert(cast.release<=3+(95.68-25)/60 and not check())
end
do
    local c,o=sample()
    o.charge_time_rate=1
    assert(not O.charge_window(1.04,0,.535,o),"level zero cannot be treated as a charged offset")
    assert(O.charge_window(1.08,0,.535,o)>=.65)
    o.charge_time_rate=1.17647
    assert(O.charge_window(1.04,0,.535,o),"the faster equipment reaches LV1")
    o.charge_time_rate,o.charge_timer,o.charge_level,o.charge_type=1,.24,0,5
    o.hunter_motion_id,o.hunter_action_frame=474,14.51
    o.gs_clock={rate=57.76}
    o.motion_bank_id,o.motion_id,o.action_frame=2,257,7.2
    o.rey_tempo.rate=62.63
    local cast={uid=o.target_unique_index,owner=o.target_object_address,move="cTailSlam",bank=50,
        windup=281,release=4.06,finish=5.08}
    O.begin(c,o,3,"cTailSlam",1.06,8,95.68)
    c.offset_probe.started=true
    local key=O.correct_charge(c,o,3.83,"cParryCharge","cTailSlam",cast)
    assert(key and key.extend_offset>.13 and key.extend_offset<=.18)
    assert(o.charge_timer+cast.release-3.83>.6 and cast.release<=3.83+(63-7.2)/62.63-25/60)
end
do
    local c,o=sample()
    o.inventory={max_potion=2,mega_potion=7}
    c:powder_receipt({name="max_potion",at=2,mounted=false,count=2},2,false)
    assert(not c:can_use(o,"max_potion",10) and c:can_use(o,"mega_potion",10))
    o.mounted=true;assert(c:can_use(o,"max_potion",10))
    o.mounted=false;assert(c:can_use(o,"max_potion",62))
    o.inventory.max_potion=1;assert(c:can_use(o,"max_potion",11))
end
do
    local c,o=sample()
    local m="cToBladeGlideFromGroundToGroundAttack"
    o.ground_uid,o.motion_bank_id,o.motion_id,o.action_frame=o.target_unique_index,2,151,19
    o.hunter_motion_id,o.hunter_action_frame=129,20
    o.guard_active,o.just_guard_action,o.facing_bearing_deg=true,true,168
    o.exchange={move=m}
    o.hurt_pose={hunter_source="live",at=4,velocity={0,0,0},
        hunter={{0,.9,0,0,1.5,0,.29,1},{0,.2,0,0,.94,0,.28,1}}}
    o.ground_events={{id=29,x=0,y=0,z=3.8,at=4.69,radius=2}}
    o.body_attack_set=0
    local hit={source="active",request=0,danger_set=0,uid=o.target_unique_index,at=4}
    local function action()return Field.glide_roll(o,4,"cGuardReaction_Tech",m,"right",hit)end
    assert(not action())
    o.body_contacts={{at=3.72,request=0,resource=1,flags={guard=true,tech_window=true}}}
    assert(action()=="guard")
    o.ground_uid=99;assert(not action())
    o.ground_uid=o.target_unique_index
    hit.at=3.9;assert(not action())
    hit.at=4
    o.ground_events[1].z=1;assert(not action())
end
print("Ten-star equipment clocks, recovery alignment, held chord and after-guard route evidence passed")
