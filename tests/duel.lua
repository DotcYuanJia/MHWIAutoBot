local D=require("orange.duel")
local C=require("orange.combat")
local function sample()
    local c=C.new({input_backend="gamepad"})
    c.hunter_since,c.hunter_move=2,"cTackle"
    local o={quest_id=450,weapon_type=0,target_id=23,target_profile="rey_dau",target_legendary=2,
        target_unique_index=4,target_object_address="p",target_found=true,target_hp=33120,in_combat=true,
        drawn=true,mounted=false,health_ratio=.83,stamina_ratio=.90,distance=4.24,aim_candidate_uid=4,
        facing_bearing_deg=118,bearing_deg=20,head_age=.04,move_action_enabled=false,
        aim_candidates={{kind="head",distance=1.98,bearing_deg=16,height=1.17,age=.04},
            {kind="left_foot",distance=1.69,bearing_deg=13,height=.1,age=.08}},
        gs_tracks={slot=0,slots=3},
        gs_flags={tackle_category=2,tackle_index=17},hunter_motion_bank_id=20,hunter_motion_id=217,
        hunter_action_frame=72,exchange={frames=101,stage="roar"}}
    return c,o
end
do
    local c,o=sample()
    c.hunter_move="cAimWalk"
    o.hunter_motion_id,o.move_action_enabled,o.facing_bearing_deg=2,true,-16.3
    o.motion_bank_id,o.motion_id,o.action_frame=2,87,90
    o.body_attack_distance,o.body_attack_at=4.72,9.98
    local q={at=9.98,uid=4,source="active",state="uncertain",complete=true,total=16,tracks=16,
        activation=27,danger_activation=27,danger_set=2,angle=-56.6,lower=.02,gap=4.38,closing_speed=11.34}
    local function press()return D.frontal(c,o,10,"cAimWalk","cSlashRightDouble",q,.07)end
    for key,value in pairs({tracks=14,angle=86,lower=.6,at=9.73,closing_speed=3,danger_activation=28})do
        local old=q[key];q[key]=value;assert(not press(),key);q[key]=old
    end
    assert(press().action=="guard" and o.duel.crossing_gap==.02)
end
local c,o=sample()
assert(D.point(c,o).kind=="head")
local i={action="attack"}
assert(D.guide(c,o,2.4,i).track_blade)
c,o=sample()
local aim=D.guide(c,o,2.2)
assert(aim.action=="blade_aim" and aim.blade_yaw>0)
for _,a in ipairs({"guard","dodge","use_selected","sprint","mount","sheathe"}) do
    local key=D.guide(c,o,2.41,{action=a})
    assert(key.action==a and not key.track_blade)
end
c,o=sample()
c.config.input_backend="keyboard"
assert(not D.guide(c,o,3))
c,o=sample()
o.hunter_motion_id,o.hunter_action_frame,o.guard_active,o.just_guard_action=129,49,true,true
o.exchange={frames=86,stage="roar",riposte=true,start=24}
c.hunter_move="cGuardReaction_Tech"
assert(not D.riposte(c,o,3,c.hunter_move,"cRoar",true))
o.exchange.reserve="opposite_hook"
assert(not D.riposte(c,o,3,c.hunter_move,"cRoar"))
o.exchange.reserve=nil
assert(D.riposte(c,o,3,c.hunter_move,"cRoar").guard_punish)
assert(not D.riposte(c,o,3.1,c.hunter_move,"cRoar"))
c,o=sample()
c.hunter_move="cDash"
o.drawn,o.move_action_enabled,o.distance=false,true,25
o.motion_bank_id,o.motion_id,o.action_frame=50,170,52
assert(D.advance(c,o,2.1,"cToRailgunFly").sprint)
o.action_frame=90
assert(not D.advance(c,o,2.3,"cToRailgunFly"))
for _,source in ipairs({"cPenetrateSlashHighHitWeakGround","cPenetrateSlashHighHitFinish"}) do
    local c,o=sample()
    c.hunter_move=source
    o.motion_bank_id,o.motion_id,o.action_frame=3,79,2
    o.hunter_motion_id,o.hunter_action_frame=537,89
    o.exchange={stage="stagger",frames=281}
    o.head_distance,o.weak_damage_action=3.3,true
    o.hunter_action_name="app.Wp00Action."..c.hunter_move
    assert(not D.critical(c,o,2.4,c.hunter_move,"cDamageCriticalHit"))
    o.gs_tracks.spirit={source="bits",pre=true,open=false}
    o.storm={lead=.2}
    assert(not D.critical(c,o,2.4,c.hunter_move,"cDamageCriticalHit"))
    o.storm=nil
    o.enemy_intent={change_trigger=true,change_requested=false}
    local _,why=D.critical(c,o,2.4,c.hunter_move,"cDamageCriticalHit")
    assert(why=="wait for native critical charge buffer" and not c.charge_until)
    o.enemy_intent=nil
    assert(D.critical(c,o,2.4,c.hunter_move,"cDamageCriticalHit").critical_spirit)
    assert(c.charge_action=="cSpiritCharge" and c.ordinary_charge.critical)
    assert(not D.critical(c,o,2.5,c.hunter_move,"cDamageCriticalHit"))
end
do
    local c,o=sample()
    c.hunter_move="cAttackToWalk"
    c.before_hunter="cParrySlashHitM"
    o.hunter_motion_id,o.hunter_action_frame=345,5
    local m="cToSlashRightDoubleSecond"
    assert(D.after_parry(c,o,2,m) and not D.after_parry(c,o,2,"cTurningBite"))
    o.motion_bank_id,o.motion_id,o.action_frame=2,86,5
    o.action_name="app.Em0156_00Action."..m
    o.move_action_enabled=true
    o.ground_uid=4
    o.ground_events={{at=3.1,x=4.25,y=0,z=0,radius=3}}
    o.hurt_pose={hunter_source="live",at=3,hunter={{0,1,0,0,2,0,.25,1},{0,0,0,0,.8,0,.25,1}}}
    local t=D.sweep_edge(c,o,3,m,174)
    assert(t and t.track_blade and t.action=="turn")
    o.ground_events[1].x=3.3
    assert(not D.sweep_edge(c,o,3,m,174))
    local s=D.guide(c,o,3,{action="strafe",direction="right"})
    assert(s.face_step and s.steer_degrees)
    o.facing_bearing_deg,o.action_frame,o.body_attack_distance=35,70,4
    local q={source="active",uid=4,tracks=16,total=16,danger_set=2,entry=.135}
    assert(not D.frontal(c,o,4,"cAimWalk",m,q,.23))
    assert(D.frontal(c,o,4,"cAimWalk",m,q,.07).action=="guard")
end
do
    local wake=require("orange.wakeup")
    local r={ax=1,az=0}
    local sample={target_anatomy="rey_dau",head_age=.05,head_position={x=0,z=0},player_position={x=9,z=0},
        head_height=2.45,horn_points={{name="R_Horn1",pos={x=2.15,z=.85}}}}
    wake.pad_spacing(r,sample)
    assert(r.spacing>9.6 and r.spacing<=9.83)
    local old=r.spacing
    sample.head_height=.5
    wake.pad_spacing(r,sample)
    assert(r.spacing==old)
    local flat={}
    flat.ax,flat.az=1,0
    sample.horn_points=nil
    wake.pad_spacing(flat,sample)
    assert(not flat.spacing)
end
print("Duel: after-roar pressure, live hit volumes, parry recovery, critical charge and aim isolation")
