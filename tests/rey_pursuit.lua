local Combat=require("orange.combat")
local Progress=require("orange.progress_tracker")
local function trial(moving)
    local c=Combat.new()
    local o={target_profile="rey_dau",target_anatomy="rey_dau",target_found=true,target_unique_index=4,
        quest_id=450,action_name="app.Em0156_00Action.cWalk",playing=true,weapon_type=0,
        hunter_action_name="app.Wp00Action.cRun",drawn=false,mounted=false,health_ratio=1,
        stamina_ratio=1,distance=20,bearing_deg=0,facing_bearing_deg=0,move_action_enabled=true,
        player_position={x=0,y=0,z=0},target_position={x=0,y=0,z=20},in_combat=true,
        aim_kind="head",aim_reachable=true,aim_distance=19,aim_bearing_deg=0,aim_age=0,aim_height=0}
    for i=0,120 do
        o.distance=20+i*.05
        o.aim_distance=o.distance+(i%2)*1.1
        o.player_position[moving or "x"]=moving and i*.04 or 0
        local input=c:step(o,i*.05)
        if input and input.action=="mount" then return true end
    end
end
assert(trial(),"stationary with repeated forward orders")
assert(not trial("x") and not trial("y"),"moving on a detour is not an obstacle")
local c,o={},{target_found=true,target_unique_index=1,distance=32,player_position={x=0,y=0,z=0}}
for i=0,27 do
    Progress.read(c,o,i*.2,false)
    if i==12 then Progress.interrupt(c) else Progress.approach(c,o,i*.2) end
    assert(not Progress.obstacle(c,o,i*.2),"interrupted progression clock")
end
print("Rey: separate displacement, root drift, purposeful retreat and actual obstacle passed")
