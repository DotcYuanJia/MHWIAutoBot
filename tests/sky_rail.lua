-- Synthetic geometry, no game access. Coordinates below refer to the
-- stationary body (0,6,0), looking along X, not to the game camera.
local S=require("orange.sky_rail")
local C=require("orange.combat")
local function sample(x,z,f)
    local c=C.new({input_backend="gamepad"})
    local o={quest_id=450,target_id=23,target_profile="rey_dau",target_legendary=2,playing=true,
        target_unique_index=23,target_object_address="boss",target_found=true,target_hp=28600,
        in_combat=true,player_position={x=x,y=0,z=z},target_position={x=0,y=6,z=0},
        head_position={x=4,y=7,z=0},weapon_type=0,drawn=false,mounted=false,health_ratio=.88,
        stamina_ratio=.91,health=145,stamina=132,distance=math.sqrt(x*x+z*z+36),
        bearing_deg=math.deg(math.atan(-z,-x)),facing_bearing_deg=math.deg(math.atan(-z,-x)),
        move_action_enabled=true,head_distance=math.sqrt((x-4)^2+z*z+49),
        head_bearing_deg=math.deg(math.atan(-z,4-x)),head_height=7,head_age=.047,
        hunter_action_name="app.PlayerCommonAction.cDash",hunter_motion_bank_id=0,
        hunter_motion_id=2,hunter_action_frame=27,action_frame=f,action_name="app.Em0156_00Action.cToRailgunFly",
        motion_bank_id=50,motion_id=169,motion_speed=1,target_airborne=true,
        gs_flags={guard_locked=false},gs_tracks={slot=0,slots=3},targeting_player=true}
    return c,o
end
local function at(c,o,t,h)
    local name=o.action_name:match("([%w_]+)$")
    c.hunter_move=h
    c.hunter_since=c.hunter_since or t-.4
    o.hunter_action_name="app.Wp00Action."..h
    S.observe(c,o,t,name)
    return S.drive(c,o,t,h)
end
local function warning(o,x)
    local p=o.player_position
    o.hurt_pose={at=3,hunter_source="live",velocity={0,0,0},
        hunter={{p.x,1,p.z,p.x,1.6,p.z,.28,1},{p.x,.29,p.z,p.x,.95,p.z,.27,1}}}
    o.beam_uid=23
    o.beam_events={{family="fan",stage="warning",id=3,at=2.62,terrain_at=3,
        start={x=4,y=7,z=0},radius=2,normal={x=0,y=1,z=0},terrain={x=x or 14,y=0,z=0}}}
end
do
    local c,o=sample(12,1,43)
    o.motion_bank_id,o.motion_id=2,363
    o.drawn,o.rail_point_age=true,.38
    o.rail_escape={source="warning",lead=28,ground_gap=3.7}
    local function wait(h,delay)return S.wait_guard(c,o,h,"cRailgunShortRange",delay) end
    assert(wait("cMove",4/60) and not wait("cGuard",4/60))
    assert(not wait("cTackle",.12))
    o.guard_active=true
    assert(not wait("cMove",4/60))
    o.guard_active=false
    o.rail_escape.source="geometry"
    assert(not wait("cMove",4/60))
    o.rail_escape.source="warning"
    o.action_frame,o.rail_escape.lead=55,16
    assert(not wait("cMove",4/60))
end
do
    local c,o=sample(13,1,38)
    local i=at(c,o,3,"cDash")
    assert(i and i.sprint and i.action=="approach" and o.air_rail.reach<13)
    assert(math.abs((i.move_yaw-o.bearing_deg+180)%360-180)<41)
    o.drawn=true
    local k=c:step(o,3.1)
    assert(k and k.action=="approach" and o.air_rail.control)
    c:invalidate()
    assert(not c.sky)
    for _,change in ipairs({{quest_id=451},{target_legendary=1},{head_age=.4},{mounted=true},
        {weapon_type=1},{target_airborne=false},{action_name="cToRailgunAttack"},{motion_id=166}}) do
        local c1,o1=sample(14,1,21)
        for k1,v in pairs(change) do o1[k1]=v end
        assert(not at(c1,o1,4,"cDash") and not o1.air_rail)
    end
    c.config.input_backend="keyboard"
    assert(not at(c,o,4,"cDash"))
end
do
    -- A distant tracked shot. The direct path has no floor observations
    -- at two probes. The path on the right has a level, recorded floor.
    local c,o=sample(25,0,21.27)
    o.player_position={x=-745.85,y=-6.77,z=1425.33}
    o.target_position={x=-720.36,y=-.52,z=1425.58}
    o.head_position={x=-724.36,y=.25,z=1425.58}
    o.bearing_deg,o.enemy_target_age,o.drawn=0,.07,true
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,3,87.88
    local i=at(c,o,3,"cWpMoveOff")
    assert(i and i.air_rail=="level" and i.move_yaw==60)
    o.targeting_player=false
    assert(at(c,o,3.1,"cWpMoveOff").air_rail~="level")
    o.targeting_player,o.enemy_target_age=true,.31
    assert(at(c,o,3.2,"cWpMoveOff").air_rail~="level")
    o.action_frame,o.enemy_target_age=101,.04
    assert(not select(2,at(c,o,3.3,"cWpMoveOff")),"actual release goes to the normal beam defense")
end
do
    local c,o=sample(-1,-2,97)
    warning(o)
    local gap=S.clearance(o,3)
    assert(gap and gap>4 and gap<10, gap)
    local i,why=at(c,o,3,"cDash")
    assert(why and o.air_rail.choice=="under" and (not i or i.action~="dodge"))
    o.beam_uid=24
    assert(not S.clearance(o,3))
    o.beam_uid=23
    assert(not S.clearance(o,3.43))
    o.beam_events[1].normal=nil
    assert(not S.clearance(o,3))
    warning(o)
    local b=o.beam_events[1]
    b.stage,b.at,b.live_at,b.live="fire",2.96,3,{4,7,0,14,0,0,2}
    o.beam_events[2]={at=2.99,family="fan",stage="impact",unsettled=true,center={x=14,y=0,z=0}}
    local g,live=S.clearance(o,3)
    assert(live and g>3)
    o.beam_events[2].center.x=18
    assert(not S.clearance(o,3))
    warning(o)
    o.ground_events={{at=3}}
    assert(not select(2,at(c,o,3.01,"cDash")))
    c,o=sample(14,0,101)
    warning(o)
    assert(S.clearance(o,3)<0 and not select(2,at(c,o,3,"cDash")))
end
do
    local c,o=sample(3.5,-.4,147)
    local i=at(c,o,3,"cDash")
    assert(i and i.action=="charge" and c.charge_until and math.abs(i.draw_yaw)<1.0)
    o.drawn,o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=true,20,212,9
    o.action_frame=166
    local k=at(c,o,3.28,"cCharge")
    assert(k and k.action=="blade_aim" and c.charge_until,"do not spend a charge to set up a sweep")
    o.max_charge=true
    assert(at(c,o,3.49,"cCharge").action=="release" and not c.charge_until)
end
-- A point in the 12 m sensor circle can be behind the chase and nearly
-- expired. A warning in front, or a pose from the wrong frame, blocks it.
do
    local c,o=sample(3.5,-.4,147)
    warning(o)
    o.beam_events=nil
    local field={id=16,x=-2.1,y=0,z=-.4,at=3.64,radius=3,uncertain_y=true}
    o.ground_events,o.ground_uid={field},23
    S.observe(c,o,3,"cToRailgunFly")
    assert(S.corridor(o,3,o.air_rail) and o.air_rail.ground_margin>2)
    field.x=9.2
    assert(not S.corridor(o,3,o.air_rail))
    assert(not select(2,at(c,o,3,"cDash")))
    field.x=-2.1
    assert(not S.corridor(o,3.15,o.air_rail))
    o.ground_uid=22
    assert(not S.corridor(o,3,o.air_rail))
    o.ground_uid=23
    local k=at(c,o,3,"cDash")
    assert(k and k.action=="charge")
end
do
    local c,o=sample(4.2,3.6,103)
    warning(o)
    local i,note=at(c,o,3,"cRun")
    assert(note and o.air_rail.choice=="under" and o.air_rail.gap>2.35)
    o.beam_events[1].terrain.z=7.4
    o.beam_events[1].terrain.x=5
    assert(not select(2,at(c,o,3.01,"cRun")))
end
do
    -- ca85c7 L4830: the child matched the physical endpoint but
    -- stopped short of the uneven terrain. Bound the entire fan.
    local c,o=sample(.1,-1.95,111)
    warning(o,17.5)
    local b=o.beam_events[1]
    b.stage,b.at,b.live_at,b.live="fire",2.96,3,{4,7,0,16,0,0,2}
    o.beam_events[2]={at=2.99,family="fan",stage="impact",unsettled=true,center={x=16,y=0,z=0}}
    local gap,live=S.clearance(o,3)
    assert(live and gap>.98 and gap<2)
    assert(select(2,at(c,o,3,"cRunStop")) and o.air_rail.choice=="under")
    b.live[4]=12.6
    o.beam_events[2].center.x=12.6
    assert(S.clearance(o,3)<0 and not select(2,at(c,o,3.01,"cRunStop")))
end
do
    local c,o=sample(6,2.5,84)
    o.bearing_deg=12
    c.hunter_move="cDash"
    warning(o)
    S.observe(c,o,3,"cToRailgunFly")
    o.beam_risk={family="fan",source="terrain",count=5,stage="warning",sector=6,
        gap=1.55,scores={3,2,1,-.5,.9,3.4,5,4.9}}
    local better=S.flank(c,o,3)
    assert(better==7 and o.air_rail.choice=="flank")
    o.beam_risk.scores[8]=4.1
    assert(not S.flank(c,o,3))
    o.beam_risk.scores[8]=4.94
    o.air_rail.left=3
    assert(not S.flank(c,o,3))
end
do
    local c,o=sample(18,14,88)
    warning(o)
    o.targeting_player,o.enemy_target_age=false,.04
    assert(not select(2,at(c,o,3,"cDash")))
    assert(o.air_rail.path_gap and o.air_rail.path_gap>2.9)
    o.action_frame=92
    local i=at(c,o,3.06,"cDash")
    assert(i and i.sprint and i.air_rail=="pass")
    o.targeting_player=true
    assert(not select(2,at(c,o,3.07,"cDash")))
    o.targeting_player=false
    assert(not select(2,at(c,o,3.08,"cDash")))
    assert(not select(2,at(c,o,3.21,"cDash")))
end
do
    local c,o=sample(18,14,98)
    warning(o)
    o.targeting_player,o.enemy_target_age=false,.03
    at(c,o,3,"cDash")
    o.action_frame=105
    assert(at(c,o,3.05,"cDash").air_rail=="pass")
    o.action_frame=109
    o.beam_events[2]={family="fan",stage="fire",id=1,at=3.05,start={x=4,y=7,z=.3},radius=2}
    local i,note=at(c,o,3.07,"cDash")
    assert(not i and note and o.air_rail.choice=="wait_ray")
    assert(not select(2,at(c,o,3.08,"cDash")))
end
do
    local c,o=sample(.62,-5.15,104)
    warning(o)
    o.targeting_player,o.enemy_target_age=false,.04
    at(c,o,3,"cDashStop")
    assert(o.air_rail.choice=="under")
    o.action_frame=107.6
    local i,note=at(c,o,3.05,"cDashStop")
    assert(note and o.air_rail.choice=="under" and not (i and i.action=="dodge"))
    o.hurt_pose.at=3.10
    o.action_frame=111.6
    assert(not select(2,at(c,o,3.10,"cDashStop")))
    c:invalidate()
    o.action_frame=107.6
    assert(not select(2,at(c,o,3.10,"cDashStop")))
end
-- Hold one stationary frame with a newborn ray only after two good
-- observations of the same warning. A changed muzzle or target vetoes it.
for _,fault in ipairs({"none","muzzle","target","stale","missing"}) do
    local c,o=sample(.04,1.91,98)
    warning(o)
    o.targeting_player,o.enemy_target_age=false,.03
    at(c,o,3,"cRunStop")
    o.action_frame=104
    at(c,o,3.05,"cRunStop")
    o.hurt_pose.at=3.12
    o.action_frame=108.8
    o.beam_events[2]={family="fan",stage="fire",id=1,at=3.104,start={x=3.5,y=7.1,z=.1},radius=2}
    if fault=="muzzle" then o.beam_events[2].start.z=4 end
    if fault=="target" then o.targeting_player=true end
    if fault=="stale" then o.beam_events[2].at=3 end
    if fault=="missing" then o.beam_events=nil end
    local i,note=at(c,o,3.12,"cRunStop")
    if fault=="none" then
        assert(not i and note and o.air_rail.choice=="wait_under")
        assert(not select(2,at(c,o,3.13,"cRunStop")))
    else assert(not note) end
end
do
    local c,o=sample(6,-.4,151)
    local i=at(c,o,3,"cDash")
    assert(i and i.action=="charge")
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,212,12
    o.drawn=true
    local k=at(c,o,3.28,"cCharge")
    assert((not k or k.action=="blade_aim") and c.charge_until)
    o.max_charge=true
    local v=at(c,o,3.49,"cCharge")
    assert(v and v.action=="release" and not c.charge_until)
end
do
    local c,o=sample(.2,-.4,84)
    o.target_position.y=0
    o.motion_bank_id,o.motion_id,o.action_frame=2,64,92
    o.head_height,o.drawn,o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=2,true,20,534,34
    o.gs_tracks.leap={source="bits",index=30,pre=true,open=false}
    c.finisher={weak_hit=true}
    assert(not at(c,o,5,"cPenetrateSlashHighHit"))
    c.finisher=nil
    local i=at(c,o,5.06,"cPenetrateSlashHighHit")
    assert(not i,"the air plan must not spend a follow-up from a piercing hit")
end
do
    local c,o=sample(21,-3,148)
    o.mounted,c.hunter_move=true,"cPorterRideDash"
    S.observe(c,o,9,"cToRailgunFly")
    assert(not S.drive(c,o,9,c.hunter_move))
    local k,v=S.ride(c,o,9,1)
    assert(k=="strafe" and v.move_yaw and o.air_rail.choice=="ride_in")
    o.action_frame=99
    S.observe(c,o,9.1,"cToRailgunFly")
    assert(not S.ride(c,o,9.1,1))
    o.motion_bank_id,o.motion_id,o.action_frame=2,64,24
    o.target_position.y,o.player_position.x=1.4,12
    S.observe(c,o,9.2,"cToRailgunFly")
    assert(S.ride(c,o,9.2,1)=="dismount")
    o.mounted,o.player_position.x=false,23
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=57,22,16
    local i=at(c,o,9.4,"cPorterDismountLandMoving")
    assert(i and i.action=="approach" and i.air_rail=="land_run")
    o.move_action_enabled=false
    assert(not at(c,o,9.5,"cPorterDismountLandMoving"))
end
do
    local c,o=sample(9,0,3)
    o.motion_id,o.drawn,o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=355,true,20,321,49.9
    o.gs_tracks.strong_tackle={source="bits",index=29,pre=true,open=true}
    assert(S.leave_charge(c,o,"cStrongCharge","cRailgunShortRange")==6)
    o.gs_tracks.strong_tackle.open=false
    assert(not S.leave_charge(c,o,"cStrongCharge","cRailgunShortRange"))
    o.gs_tracks.strong_tackle.open=true
    o.hunter_action_frame=60
    assert(not S.leave_charge(c,o,"cStrongCharge","cRailgunShortRange"))
end
do
    local c,o=sample(1,0,68)
    o.hunter_motion_id,o.hunter_motion_bank_id,o.hunter_action_frame=217,20,31.1
    o.motion_id,o.motion_bank_id,o.drawn,o.head_height=64,2,true,2.8
    o.gs_tracks.leap={source="bits",index=30,pre=false,open=false}
    S.observe(c,o,7,"cToRailgunFly")
    for _,bit in ipairs({false,true}) do
        o.gs_tracks.leap.pre=bit
        local i,note=at(c,o,7.02,"cTackle")
        assert(not i and not note,"landing plan must yield the input at tackle recovery")
    end
end
do
    local c,o=sample(3.5,-.4,147)
    o.drawn,o.aim_age,o.aim_distance,o.aim_kind,o.aim_reachable=true,.03,4.2,"active_head",true
    local action,note=at(c,o,3,"cAimIdle")
    assert(not action and not note and not c.charge_until,"leave a live weak point to Focus Strike")
end
print("Air cannon: corridor, charge continuity and handoff to the focus-strike window")
