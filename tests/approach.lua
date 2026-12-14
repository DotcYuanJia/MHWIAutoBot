local M=require("orange.approach")
local C=require("orange.combat")
local Defense=require("orange.gs_defense")
local function actor(d)
    local c=C.new({input_backend="gamepad"})
    c.hunter_move,c.hunter_since="cMove",1
    local o={quest_id=450,target_id=23,target_legendary=2,target_profile="rey_dau",weapon_type=0,
        target_unique_index=1,target_object_address="boss",target_found=true,target_hp=30000,
        distance=d,drawn=true,mounted=false,health=150,health_ratio=1,stamina=130,stamina_ratio=.9,
        in_combat=true,move_action_enabled=true,gs_flags={guard_locked=false},facing_bearing_deg=0,bearing_deg=0,
        player_position={x=-400,y=-19,z=1600},target_position={x=-400+d,y=-19,z=1600},
        head_age=.04,head_height=0,head_distance=d,head_bearing_deg=0,rey_recovery_frames=245,
        gs_tracks={slot=0,slots=3,sheathe={index=4,source="bits",pre=true},
            tackle={source="bits",pre=true},dodge={source="bits",pre=true}}}
    return c,o
end
local function select_route(c,o,t)
    M.observe(c,o,t,"cDamageDown")
    return M.choose(c,o,t,"cMove","cDamageDown",{action="approach",move_yaw=0,sprint=true},"run")
end
local function next_frame(c,o,t,id,f,dist)
    local h=id==60 and "cDodgeFront" or "cWpDodgeOff"
    c.hunter_move=h
    o.hunter_action_name="app.Wp00Action."..h
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,id,f
    o.head_distance,o.distance=dist,dist
    o.player_position.x=o.target_position.x-dist
    M.observe(c,o,t,"cDamageDown")
    return M.follow(c,o,t,h,"cDamageDown")
end
do
    local c,o=actor(13)
    local r=select_route(c,o,2)
    assert(r.action=="dodge" and r.close_route=="roll_stow" and o.approach_cost.gain>.2)
    assert(not next_frame(c,o,2.12,60,6,12.5))
    assert(not next_frame(c,o,2.27,60,15,11.5))
    local move=next_frame(c,o,2.39,60,22,10.4)
    assert(move and move.sprint and move.close_route=="roll_stow")
    assert(not Defense.roll_exit(o,c.hunter_move,"cDamageDown",move))
    assert(o.roll_sheathe.allowed)
    next_frame(c,o,2.55,60,32,9.4)
    next_frame(c,o,2.70,60,40,9.0)
    assert(next_frame(c,o,2.84,4,5,8.7).action=="approach")
    next_frame(c,o,3.04,4,17,8.4)
    next_frame(c,o,3.24,4,29,8.0)
    o.drawn=false
    assert(not next_frame(c,o,3.44,4,42,7.5) and not c.closing_path)
end
do
    local c,o=actor(8)
    assert(select_route(c,o,2).action=="approach" and o.approach_cost.choice=="run")
    assert(not c.closing_path,"do not buy a roll for a nonexistent follow-up")
    -- If the target walks into an already committed long roll, re-evaluate.
    c,o=actor(13)
    assert(select_route(c,o,2).close_route=="roll_stow")
    next_frame(c,o,2.13,60,7,11.5)
    local i=next_frame(c,o,2.35,60,19,5.7)
    assert(i and i.action=="tackle" and i.tackle_source=="roll_tackle" and not c.closing_path)
    c,o=actor(13)
    assert(next_frame(c,o,3,60,25,9.1).sprint and o.approach_cost.adopted)
end
for _,fault in ipairs({"target","late","storm","guard","clip","wing","no_window"}) do
    local c,o=actor(12)
    assert(select_route(c,o,5).action=="dodge")
    if fault=="target" then o.target_object_address="other"
    elseif fault=="late" then o.rey_recovery_frames=13
    elseif fault=="storm" then o.ground_escape={lead=.15}
    elseif fault=="guard" then o.guard_active=true
    elseif fault=="wing" then o.body_attack_shapes=16
    elseif fault=="clip" then o.prone=true
    elseif fault=="no_window" then o.gs_tracks.sheathe.pre=false end
    assert(not next_frame(c,o,5.2,60,24,9.5),fault)
end
do
    local c,o=actor(14)
    o.stamina_ratio=.25
    assert(select_route(c,o,4).action~="dodge")
    o.stamina_ratio=.95
    o.field_route={mode="lure"}
    assert(select_route(c,o,5).action=="approach")
    o.field_route=nil
    o.player_position.y=18
    assert(select_route(c,o,6).action=="approach")
    assert(M.score(5,0,.8,3.7,0).choice=="walk")
    assert(M.score(12,0,.8,1.1,5).choice=="run")
    assert(M.score(9,0,.8,3.6,6).choice=="roll")
end
do
    local c,o=actor(12)
    o.target_airborne,o.air_rail=true,{stage="rise",range=12,left=166}
    o.rey_tempo={rate=63}
    o.rey_recovery_frames=nil
    local i=select_route(c,o,5)
    assert(i.close_route=="roll_stow" and o.approach_cost.goal=="flight")
    local m=o.approach_cost
    assert(m.roll_stow.position<m.run.position and m.roll_stow.eta>=166/63+1.70)
    assert(m.roll_stow.position<m.roll_stow.eta)
    c,o=actor(12)
    o.target_airborne,o.air_rail=true,{stage="shot",range=12,left=79}
    assert(select_route(c,o,5).action~="dodge")
end
print("First-hit costs, voluntary roll, buffered stow, re-evaluation and hazard vetoes passed")
