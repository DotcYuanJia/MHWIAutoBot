local F=require("orange.front_read")
local C=require("orange.combat")
local function sample()
    local c=C.new({input_backend="gamepad"})
    c.hunter_move,c.hunter_since="cDash",2
    local o={quest_id=450,target_id=23,target_legendary=2,target_profile="rey_dau",weapon_type=0,
        target_found=true,target_unique_index=6,target_object_address="boss",target_hp=10000,
        player_ready=true,playing=true,mounted=false,in_combat=true,health=140,health_ratio=.94,stamina=100,stamina_ratio=.79,
        head_distance=9.7,head_height=2.3,head_facing_player_deg=31,head_axis_along=8,head_axis_offset=2.4,
        head_age=.05,head_facing_bearing_deg=26,head_bearing_deg=25,bearing_deg=21,facing_bearing_deg=20,
        hunter_action_name="app.PlayerCommonAction.cDash",hunter_motion_bank_id=0,hunter_motion_id=3,hunter_action_frame=5,
        distance=12,action_name="app.Em0156_00Action.cDash",motion_bank_id=50,motion_id=19,
        action_frame=8,drawn=false,move_action_enabled=true,rey_tempo={serial=2,previous="cRailgunMiddle"},
        gs_flags={},gs_tracks={slot=0,slots=3}}
    return c,o
end
local function step(c,o,t,h,m)
    o.action_name="app.Em0156_00Action."..m
    o.hunter_action_name="app.Wp00Action."..h
    c.hunter_move=h
    F.observe(c,o,t,m)
    return F.step(c,o,t,h,m)
end
local function start()
    local c,o=sample()
    o.health_ratio=.57 -- retain a shoulder cancel rather than the fast running cut
    local i=step(c,o,3,"cDash","cDash")
    assert(i and i.action=="approach" and o.front_read.supported)
    assert(o.front_read.n==15 and o.front_read.total==15 and o.front_read.sources==9)
    o.action_frame,o.head_distance=16,7.1
    i=step(c,o,3.12,"cDash","cDash")
    assert(i and i.action=="charge" and i.from_read and c.charge_action=="cCharge" and c.charge_until<=4.12)
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,212,11
    o.drawn=true
    o.rey_tempo.serial=3
    return c,o
end
do
    local c,o=sample()
    step(c,o,3,"cDash","cDash")
    o.action_frame,o.head_distance=16,7.1
    local i=step(c,o,3.12,"cDash","cDash")
    assert(i and i.action=="attack" and i.from_read and not c.charge_until)
    assert(o.front_read.choice=="run_cut" and o.front_read.options.projected<5.8)
    assert(not step(c,o,3.16,"cDash","cDash"))
    c,o=sample()
    o.drawn,o.targeting_player=true,true
    o.head_distance,o.head_bearing_deg,o.head_facing_bearing_deg=5.9,10,12
    local k=step(c,o,3,"cMove","cDash")
    assert(k and k.action=="approach" and o.front_read.choice=="intercept")
end
do
    local c,o=start()
    o.head_distance=4.5
    local i=step(c,o,3.39,"cCharge","cStungun")
    assert(i.action=="release" and o.front_read.correct and not c.charge_until)
    c,o=start()
    local j=step(c,o,3.39,"cCharge","cHook")
    assert(j and j.action=="tackle" and j.confirmed_charge and not o.front_read.correct)
    assert(not c.front and not c.charge_until)
    c,o=start()
    o.target_unique_index=7
    assert(not step(c,o,3.39,"cCharge","cHook") and not c.front)
end
do
    -- The prediction is correct, but the head recedes before contact.
    -- Keep Y and use the confirmed charge's shoulder window on the return.
    local c,o=start()
    o.rey_tempo.rate=64
    o.targeting_player=true
    o.motion_bank_id,o.motion_id,o.action_frame=50,176,21
    o.head_distance=4.1
    step(c,o,3.29,"cIdleToCharge","cStungun")
    o.action_frame,o.head_distance=38,5.0
    local held=step(c,o,3.47,"cCharge","cStungun")
    assert(held and held.sustain and held.action=="charge" and c.front.reserve)
    assert(c.ordinary_charge.until_at==c.charge_until)
    local last=c.front.speed
    o.head_age=.05+.005
    o.head_distance=4.83
    step(c,o,3.475,"cCharge","cStungun")
    assert(c.front.speed==last)
    o.head_age=.05
    o.action_frame=56
    step(c,o,3.73,"cCharge","cStungun")
    o.motion_bank_id,o.motion_id,o.action_frame=2,79,2
    step(c,o,3.99,"cCharge","cStungun")
    o.action_frame=14
    local i=step(c,o,4.18,"cCharge","cStungun")
    assert(i and i.action=="tackle" and i.confirmed_charge and i.from_read)
    assert(not c.front and not c.charge_until)
end
do
    local c,o=sample()
    o.motion_bank_id,o.motion_id,o.action_frame=2,78,14
    o.rey_ai={at=5,state=2,table_id=1,interrupt=-1,branch=0,arg_category=0,arg_index=102,
        move="app.Em0156_00Action.cStungun",main={runtime=342003122,index=53,row=8}}
    assert(not step(c,o,5,"cDash","cStungun") and c.front.expect=="sweep")
    o.action_frame,o.head_distance=37,5.5
    o.body_attack_shapes=4
    assert(not step(c,o,5.23,"cDash","cStungun"))
    o.body_attack_shapes=0
    assert(not step(c,o,5.26,"cDash","cStungun") and not o.front_read.supported and not c.charge_until,
        "an AI cursor alone cannot commit to a charge or displace a close hit")
    o.head_distance=7.1
    local guide=step(c,o,5.33,"cDash","cStungun")
    assert(guide and guide.from_read and guide.action=="approach")
    c:invalidate()
    assert(not c.front)
end
for _,change in ipairs({{mounted=true},{guard_active=true},{head_age=.3},{head_facing_player_deg=120},
    {health_ratio=.23},{stamina=12},{ground_events={{at=3}}},{beam_events={{}}},{target_profile="generic"},
    {enemy_intent={change_requested=true}},{body_attack_shapes=2},{storm={}}}) do
    local c,o=sample()
    for k,v in pairs(change) do o[k]=v end
    assert(not step(c,o,3,"cDash","cDash"))
end
do
    -- A missed slash can reach guard at f80 whereas the roll starts f54
    -- and only reaches guard after another 38 frames.
    local c,o=sample()
    c.incoming_jab={uid=6,owner="boss",serial=1,at=2}
    c.hunter_move="cVerticalSlash"
    o.hunter_action_name="app.Wp00Action.cVerticalSlash"
    o.action_name="app.Em0156_00Action.cStungun"
    o.gs_tracks.guard={source="bits",pre=false,open=false}
    o.drawn,o.targeting_player=true,true
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,213,46
    o.motion_id,o.action_frame,o.rey_tempo.rate=175,56,70
    local function response()return F.guard_after_cut(c,o,2.6,"cVerticalSlash","cStungun")end
    local i,note=response()
    assert(not i and note and o.jab_recovery.guard<o.jab_recovery.lead and o.jab_recovery.roll_guard>o.jab_recovery.lead)
    o.motion_bank_id,o.motion_id,o.action_frame=2,78,9
    o.hunter_action_frame=66
    o.gs_tracks.guard.pre=true
    o.targeting_player=false
    assert(not select(2,response()))
    o.targeting_player=true
    assert(response().action=="guard" and o.jab_recovery.pressed and not c.incoming_jab)
end
print("Rey frontal priors, short charge, confirmed release and wrong-branch shoulder passed")
