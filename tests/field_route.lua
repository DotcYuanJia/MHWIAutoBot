-- Recorded terrain cases in ST101. No hand-selected destination in the controller.
local G=require("orange.rey_floor")
local F=require("orange.field_route")
local C=require("orange.combat")
local function sample()
    local c=C.new({input_backend="gamepad"})
    local o={target_id=23,quest_id=450,target_profile="rey_dau",target_legendary=2,
        weapon_type=0,target_found=true,target_unique_index=7,target_object_address="same",
        in_combat=true,mounted=false,health_ratio=.82,stamina_ratio=.98,distance=9,
        target_hp=13000,move_action_enabled=true,player_position={x=-669.6,y=-10.4,z=1462.6},
        target_position={x=-661.3,y=-7.6,z=1464.2},bearing_deg=-9.7,enemy_target_age=.1,
        targeting_player=true,rey_attention={player=true},aim_reachable=false,target_airborne=false}
    return c,o
end
local function move(c,o,t)
    return F.guide(c,o,t,"cDash",{action="approach",duration=.15,sprint=true,move_yaw=o.bearing_deg},"close")
end
do
    local c,o=sample()
    F.guide(c,o,2.9,"cDash",nil,"idle")
    local i=move(c,o,3.16)
    assert(i.move_yaw and o.field_route and o.field_route.mode=="lure")
    assert(o.field_route.goal>o.field_route.score and o.field_route.lock)
    o.rey_attention={player=false}
    o.targeting_player=false
    move(c,o,3.31)
    assert(not o.field_route or o.field_route.mode~="lure")
    assert(c.foothold and not c.foothold.lock)
    c:invalidate()
    assert(not c.foothold)
end
do
    local c,o=sample()
    F.guide(c,o,2.9,"cDash",nil,"idle")
    o.action_name="app.Em0156_00Action.cRoarShort"
    move(c,o,3.16)
    assert(not o.field_route,"do not lure during a punishable roar")
end
do
    local c,o=sample()
    o.player_position={x=-666.89,y=-7.54,z=1457.49}
    o.target_position={x=-667.6,y=-.1,z=1452.6}
    o.bearing_deg=12
    o.targeting_player=false
    local i=move(c,o,2)
    assert(i and o.field_route and o.field_route.mode=="bypass")
    assert(math.abs(i.move_yaw-o.bearing_deg)>25)
    local r=F.route(o.player_position,o.target_position,"bypass")
    local last=o.player_position.y
    for _,k in ipairs(r) do
        assert(G[k][6]==0 and math.abs(G[k][2]-last)<2.95)
        last=G[k][2]
    end
end
do
    local c,o=sample()
    o.player_position={x=0,y=0,z=0}
    o.target_position={x=12,y=0,z=0}
    for n=0,4 do move(c,o,n*.21) end
    assert(o.field_route.mode=="unstick")
    o.target_unique_index=9
    local k=move(c,o,1)
    assert(not o.field_route and k.move_yaw==o.bearing_deg)
end
do
    local c,o=sample()
    o.player_position={x=0,y=0,z=0}
    o.target_position={x=10,y=0,z=0}
    for n=0,9 do
        o.slinger_aim_active=n>1 and n<8
        move(c,o,n*.13)
        assert(not o.field_route and not c.foothold.stall)
    end
end
for _,extra in ipairs({{guard_active=true},{damage_action=true},{body_attack_shapes=2},{air_rail={}},
    {target_id=7},{quest_id=9},{mounted=true},{aim_kind="active_head"},{ground_events={{}}},{storm={}}}) do
    local c,o=sample()
    F.guide(c,o,2,"cDash",nil,"idle")
    for k,v in pairs(extra)do o[k]=v end
    local old=move(c,o,2.25)
    assert(old.move_yaw==o.bearing_deg and not o.field_route)
end
for _,k in ipairs({"attack","guard","charge","offset","tackle","dodge","focus_strike"}) do
    local c,o=sample()
    F.guide(c,o,2,"cDash",nil,"idle")
    local i=F.guide(c,o,2.25,"cDash",{action=k,direction="right"},"protect")
    assert(i.action==k and i.direction=="right" and not i.move_yaw and not o.field_route)
end
-- 8fa389, L1714-1717. A was buffered at f4, a turn came at f15,
-- and the game entered the roll at +216 ms. Only the stick persists.
do
    local c,o=sample()
    o.quest_asset_id,o.quest_id,o.selected_mission_id,o.playing="650002",609,609,true
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,122,4.28
    o.gs_tracks={slot=0,dodge={source="bits",index=3,pre=true,open=false}}
    local i=F.roll_input(c,o,1,"cGuardEnd",{action="dodge",direction="right"},"dodge")
    assert(i.duration>.216 and i.duration<.35 and c.roll_heading)
    o.hunter_action_frame=15.21
    assert(not F.roll_input(c,o,1.18,"cGuardEnd",{action="turn",degrees=39},"turn"))
    assert(c.roll_heading and o.roll_buffer.stage=="stick" and o.roll_buffer.yaw==90)
    local block={action="guard"}
    assert(F.roll_input(c,o,1.19,"cGuardEnd",block,"guard")==block and not c.roll_heading)
    o.hunter_action_frame=4.28
    F.roll_input(c,o,2,"cGuardEnd",{action="dodge",direction="right"},"dodge")
    o.hunter_motion_id,o.hunter_action_frame=60,2.23
    local next_={action="approach"}
    assert(F.roll_input(c,o,2.216,"cDodge",next_,"move")==next_ and not c.roll_heading)
end
print("On-foot terrain links, guard exit, buffered direction and defense priority passed")
