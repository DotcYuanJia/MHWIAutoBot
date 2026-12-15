-- Independent decision probes, patterned on tests/tempo.lua and tests/wing_intercept.lua.
local Combat=require("orange.combat")
local M={}
M.moves={
    {"cHook",261,46},{"cHookRightWing",266,65},{"cTurningBite",202,64},
    {"cStungun",175,70},{"cTailSlam",281,43},{"cTailAttackBackStep",187,82},
    {"cSlashLeftDouble",179,39},{"cToSlashLeftDoubleSecond",180,39}
}
M.hunters={{"cMove",31,9},{"cVerticalSlash",213,42},{"cStrongVerticalSlash",237,64},{"cAttackToWalk",341,7}}
function M.sample(ten,r,f,h)
    h=h or M.hunters[1]
    local mission=ten and 912345 or 450 -- synthetic, NOT a game ID
    local o={quest_id=mission,selected_mission_id=mission,quest_asset_id=ten and "650002" or "600100",
        target_unique_index=22,target_object_address="monster A",target_found=true,
        target_id=23,target_profile="rey_dau",target_legendary=2,target_hp=9000,playing=true,
        in_combat=true,health_ratio=.90,stamina_ratio=.95,weapon_type=0,mounted=false,drawn=true,
        move_action_enabled=true,action_name="app.Em0156_00Action."..r[1],
        player_position={x=0,y=0,z=0},target_position={x=7,y=0,z=0},distance=7,
        head_position={x=4,y=2,z=0},head_age=.04,bearing_deg=0,facing_bearing_deg=0,
        aim_kind="head",aim_distance=4,aim_bearing_deg=0,aim_age=.04,aim_height=2,
        head_axis_offset=1,head_axis_along=4,head_facing_player_deg=8,
        hunter_action_name="app.Wp00Action."..h[1],hunter_motion_bank_id=20,hunter_motion_id=h[2],hunter_action_frame=h[3],
        motion_bank_id=50,motion_id=r[2],action_frame=f,motion_leaf=r[3] and {bank=2,tree_end=r[3]} or nil,
        gs_flags={guard=false,guard_locked=false},gs_tracks={slot=0,slots=3,offset={open=true,source="bits"}},
        targeting_player=true,hostile_target_is_player=true,target_parry_activated_count=0,parry_success=false}
    if h[2]==213 and h[3]<48 then o.gs_tracks.offset={open=false,pre=true,source="bits"} end
    return Combat.new({input_backend="gamepad"}),o
end
return M
