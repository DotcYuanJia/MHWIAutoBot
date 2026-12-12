local C=require("orange.combat")
local D=require("orange.duel")
local X=require("orange.exchange")
local Offset=require("orange.offset")
local Pillar=require("orange.pillar")
local S=require("orange.gs_planner")
local function sample()
    local c=C.new({input_backend="gamepad"})
    c.hunter_move,c.hunter_since="cMove",1.5
    local o={quest_id=450,playing=true,target_id=23,target_profile="rey_dau",target_legendary=2,
        target_unique_index=4,target_object_address="p",target_found=true,target_hp=24100,in_combat=true,
        player_position={x=0,y=0,z=0},target_position={x=7,y=0,z=0},weapon_type=0,
        drawn=true,mounted=false,health_ratio=.92,health=138,stamina_ratio=1,distance=7,
        aim_candidate_uid=4,bearing_deg=-10,facing_bearing_deg=8,move_action_enabled=true,
        head_distance=4,head_bearing_deg=15,head_facing_bearing_deg=32,head_height=2,
        aim_distance=4,head_age=.04,head_axis_offset=1,head_axis_along=4,
        hostile_target_is_player=true,rey_attention={player=true},motion_bank_id=50,motion_id=175,
        hunter_motion_bank_id=20,hunter_motion_id=31,hunter_action_frame=9,action_frame=14,gs_flags={},
        aim_candidates={{kind="head",distance=4,bearing_deg=15,height=2,age=.06},
            {kind="open_wound",distance=2,bearing_deg=-35,height=1,age=.05}},
        gs_tracks={slot=0,slots=3},exchange={},rey_tempo={rate=65,serial=9}}
    return c,o
end
do
    local c,o=sample()
    local hold,set,lead=Offset.intercept(c,o,2,"cStungun",0)
    assert(hold>.6 and set==1 and lead>80)
    o.motion_id=281
    assert(select(2,Offset.intercept(c,o,2,"cTailSlam",.1))==8)
    o.motion_id=315
    assert(not Offset.intercept(c,o,2,"cBladeSlam",0))
    o.motion_id=212;o.head_facing_player_deg=12;o.action_frame=26
    local _,a,_,follow=Offset.intercept(c,o,2,"cBladeGlideFromGroundToGround",.05)
    assert(a==0 and follow=="cToBladeGlideFromGroundToGroundAttack")
    o.motion_bank_id,o.motion_id=2,166
    local key={move="cBladeGlideFromGroundToGround",set=0,uid=4,owner="p",follow=follow}
    assert(Offset.same_cast(o,follow,key))
    o.motion_id=167
    assert(not Offset.same_cast(o,follow,key))
    o.motion_id,o.target_unique_index=166,10
    assert(not Offset.same_cast(o,follow,key))
end
do
    local c,o=sample()
    c.hunter_move="cCloseMove"
    local p=D.point(c,o)
    assert(p.anchored and p.kind=="head")
    o.motion_bank_id,o.motion_id,o.action_frame=3,100,4
    o.enemy_state={flash_active=true}
    local first=X.topple(c,o,2,"cToDamageFallDown")
    assert(first and first>=540)
    o.motion_id=15
    assert(X.topple(c,o,2.3,"cToDamageFallDown")<first)
    assert(X.topple(c,o,3.4,"cToDamageFallDown")==nil)
    o.motion_id=49
    assert(X.topple(c,o,4,"cDamageTrapIvy")>530)
    o.motion_id=50
    assert(X.topple(c,o,4.3,"cDamageTrapIvy")<540)
    o.motion_bank_id,o.motion_id,o.action_frame=2,87,43
    o.action_name="app.Em0156_00Action.cToSlashLeftDoubleSecond"
    local sprint={action="approach",sprint=true}
    assert(S.keep_drawn(o,"cGuardEnd",sprint) and sprint.action=="strafe" and not sprint.sprint)
end
do
    local c,o=sample()
    o.beam_risk={family="middle",source="terrain",stage="warning",age=.31,gap=6,id=11,lead=.13}
    o.motion_id,o.action_frame,o.beam_uid=246,93,4
    o.head_axis_offset=7
    assert(not D.free_lane(c,o,2,"cRailgunMiddle"))
    o.rey_attention.player=false
    assert(not D.free_lane(c,o,2.08,"cRailgunMiddle"))
    assert(D.free_lane(c,o,2.16,"cRailgunMiddle"))
    o.beam_risk.gap=2
    assert(not D.free_lane(c,o,2.22,"cRailgunMiddle"))
    o.beam_risk.family,o.beam_risk.sector="large",6
    o.motion_id=165
    assert(D.rail_guard(c,o,2.4,"cMove","cToRailgunAttack",.06)>.6)
    o.beam_risk.source="aim"
    assert(not D.rail_guard(c,o,2.4,"cMove","cToRailgunAttack",.06))
end
do
    local c,o=sample()
    o.drawn=false;o.slinger_aim_option=0;o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.rock_scan={status="loaded",uid=45,uid_target=4,at=2,slinger=true,break_component=true,
        gap=3,above=0,distance=17,in_front=true,pitch=44,yaw=5}
    assert(not Pillar.step(c,o,2,true))
    o.rock_scan.at=2.10
    assert(Pillar.step(c,o,2.1,true).action=="slinger_aim")
    o.rock_scan.at,o.rock_scan.yaw,o.rock_scan.pitch=2.2,1,3
    o.slinger_aim_active=true
    assert(Pillar.step(c,o,2.20,true).action=="slinger_aim")
    o.rock_scan.at,o.rock_scan.targeted=2.28,true
    assert(not Pillar.step(c,o,2.28,false))
    assert(Pillar.step(c,o,2.28,true).action=="hook_pillar")
    assert(not Pillar.step(c,o,2.32,true))
end
do
    local c,o=sample()
    o.exchange={move="cToSunbathingEnd",stage="recovery"}
    o.hit_count=3
    o.motion_bank_id,o.motion_id,o.action_frame=4,7,173
    assert(X.before_attack(c,o,2,"cStrongVerticalSlash") and o.exchange.block=="opening_roar")
    o.hit_count=7
    assert(not X.before_attack(c,o,2,"cStrongVerticalSlash"))
    o.hunter_action_name="app.Wp00Action.cStrongCharge"
    o.hunter_motion_id,o.focus_active,o.aim_type=525,true,3
    o.gs_tracks.strong_tackle={source="bits",open=true}
    assert(S.shoulder(o,"cStrongCharge")==6)
    o.gs_tracks.strong_tackle.open=false
    assert(not S.shoulder(o,"cStrongCharge"))
    o.gs_tracks.strong_tackle.open=true;o.focus_active=false
    assert(not S.shoulder(o,"cStrongCharge"))
end
do
    local c,o=sample()
    o.drawn=false;o.motion_bank_id,o.motion_id,o.action_frame=2,166,12.87
    local q={source="joints",uid=4,total=23,tracks=23,state="preview_risk",flank=true,
        age=.013,entry=.1917,eta=.19,gap=6.89,danger_gap=7.68,overlap=false,danger_set=0,closing_speed=55}
    local m="cBladeGlideFromGlideToGround"
    assert(X.wait_roll(c,o,2,"cDashTurn",m,q) and o.exchange.delay=="glide_transition")
    assert(not X.wait_roll(c,o,2.05,"cDashTurn",m,q))
    c.glide_wait=nil;q.gap=1.2
    assert(not X.wait_roll(c,o,2.11,"cDashTurn",m,q))
    q.source,q.state,q.gap,q.tracks="active","intercept",11.57,15
    o.motion_id,o.action_frame,o.hunter_action_frame=167,23.33,59
    o.body_attack_distance,o.body_attack_set=12.11,0
    o.rey_tempo.serial=21
    o.ground_events={{at=2.21}}
    assert(not X.wait_roll(c,o,2.12,"cWpMoveOff","cBladeGlideFromGlide",q))
    o.ground_events=nil
    assert(X.wait_roll(c,o,2.19,"cWpMoveOff","cBladeGlideFromGlide",q))
    o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.motion_bank_id,o.motion_id,o.action_frame=50,172,104.6
    o.distance,o.beam_uid=19,4
    o.beam_risk={family="fan",age=.42,source="terrain",stage="warning",count=5,sector=2,gap=-2.14}
    assert(X.distant(o,"cToRailgunFly")==110)
    o.beam_risk.gap=-.05
    assert(not X.distant(o,"cToRailgunFly"))
end
do
    local c,o=sample()
    o.motion_bank_id,o.motion_id,o.action_frame=3,100,5
    o.enemy_state={flash_active=true}
    local m="cToDamageFallDown"
    local left=X.topple(c,o,2,m)
    X.observe(c,o,2,m,"cDash",left)
    o.drawn=false
    o.head_distance,o.head_bearing_deg,o.head_facing_bearing_deg=9.2,-55,-64
    local a=D.down_draw(c,o,2,"cDash")
    assert(a.action=="approach" and a.sprint and a.move_yaw==-55)
    o.head_distance,o.head_bearing_deg,o.head_facing_bearing_deg=5.31,-24,-13
    a=D.down_draw(c,o,2.08,"cDash")
    assert(a and a.action=="attack" and a.draw_yaw==-24)
    assert(not D.down_draw(c,o,2.13,"cDash"))
    o.drawn=true
    assert(D.point(c,o).anchored)
    assert(X.charge(c,o,"cStrongVerticalSlash",252))
    assert(not X.charge(c,o,"cStrongVerticalSlash",209))
    o.head_bearing_deg,o.head_facing_bearing_deg=-36,-58
    local yaw=D.reset_line(c,o)
    assert(yaw and math.abs(yaw)<15)
    o.ground_events={{at=2.45}}
    assert(not D.reset_line(c,o))
    o.ground_events=nil;o.target_object_address="new"
    assert(not D.reset_line(c,o))
end
do
    local c,o=sample()
    o.inventory={might_seed=9}
    o.exchange.stage="topple";o.buffs={seed=0}
    assert(not c:buff_item(o,2,true))
    o.exchange.stage=nil
    c:powder_receipt({name="might_seed",count=9},9,false)
    assert(c:can_use(o,"might_seed",2))
    c:powder_receipt({name="might_seed",count=9},9,false)
    assert(not c:can_use(o,"might_seed",3))
    c:powder_receipt({name="might_seed",count=9},8,true)
    assert(c:can_use(o,"might_seed",4))
    o.drawn=false;o.slinger_aim_option=0;o.hunter_action_name="app.PlayerCommonAction.cDash"
    o.rock_scan={id=242,source="icon",pos={x=0,y=0,z=0},nearest=.001,status="loaded",
        uid=45,uid_target=4,at=2,gap=3,above=0,distance=17,in_front=true,pitch=5,yaw=5}
    o.target_airborne=false
    assert(not Pillar.step(c,o,2,true))
    o.rock_scan.at=2.10
    assert(Pillar.step(c,o,2.1,true).action=="slinger_aim")
    o.rock_scan.at,o.slinger_aim_active,o.rock_scan.targeted=2.2,true,true
    assert(Pillar.step(c,o,2.2,true).action=="slinger_aim")
    o.rock_scan.at,o.rock_scan.slinger=2.3,false
    assert(not Pillar.step(c,o,2.3,true))
end
do
    local c,o=sample()
    c.hunter_move="cPenetrateSlashHighHitWeakGround"
    o.hunter_motion_id,o.hunter_action_frame=537,146
    o.motion_bank_id,o.motion_id,o.action_frame=4,63,49
    o.gs_tracks.leap={source="bits",open=true,pre=true}
    o.aim_candidates[2]=nil
    X.observe(c,o,2,"cRoarShort",c.hunter_move)
    local input=D.pierce_exit(c,o,2,c.hunter_move,"cRoarShort")
    assert(input and input.action=="secondary" and input.leap)
    assert(not D.pierce_exit(c,o,2.2,c.hunter_move,"cRoarShort"))
    c.leap_from=nil
    o.gs_tracks.leap.open=false
    assert(not D.pierce_exit(c,o,2.2,c.hunter_move,"cRoarShort"))
    assert(X.before_attack(c,o,2.2,c.hunter_move) and o.exchange.block=="short_reaction")
    o.weak_damage_action=true
    assert(not X.before_attack(c,o,2.21,c.hunter_move))
end
print("Tempo: attack timing, draw and roll lines on knockdown, roar, crossing wings and measured rock prompt")
