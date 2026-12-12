package.path="./?.lua;"..package.path
local Flash=require("orange.flash")
local goal={mission_id=473,enemy_symbol="EM0002_00_0",enemy_id=1,legendary_id=0}
local ammo={type=0,loaded=0,pouch=3,flash=6,item=15}
local loads=0
local source={read=function()return ammo end,equip=function(id) assert(id==15);loads=loads+1;return true end}
local function sample()
    return {playing=true,quest_id=473,in_combat=true,mounted=false,drawn=false,health_ratio=1,
        target_found=true,target_id=1,target_legendary=0,target_proof="main_target",target_unique_index=3,
        target_airborne=true,target_airborne_source="enemy_native",distance=19,head_facing_player_deg=25,
        flash_target_in_front=true,flash_aim_source="head_joint",flash_aim_age=0.03,
        flash_yaw_deg=1,flash_pitch_deg=-2,slinger_aim_active=false,slinger_aim_option=0}
end
local o=sample()
local flash=Flash.new(goal,source)
local function step(t,allow) return flash:step(o,t,allow~=false) end
assert(step(0)==nil and step(.8)==nil)
assert(step(1.1,false)==nil and loads==0)
o.flash_pitch_deg=19;assert(step(1.2)==nil and loads==0);o.flash_pitch_deg=0
o.head_facing_player_deg=100;assert(step(1.3)==nil and loads==0);o.head_facing_player_deg=10
o.drawn=true;assert(step(1.4).action=="sheathe");o.drawn=false
local i,phase=step(2.7);assert(not i and phase=="requested_flash_load" and loads==1)
step(3.1);assert(loads==1)
ammo.type,ammo.loaded=6,3
assert(step(3.3).action=="focus")
o.slinger_aim_active=true
o.damage_action=true;assert(step(3.4)==nil);o.damage_action=false
local shot,_,before=step(3.5);assert(shot.action=="slinger_shot" and shot.hold_aim and before.attempts==1)
o.target_airborne=false;ammo.pouch,ammo.loaded=2,2
local _,_,receipt=step(3.7);assert(receipt.verified==1 and receipt.last.pouch_before==3 and receipt.last.pouch_after==2)
assert(step(4.5)==nil)
o.target_airborne=true
step(6);assert(step(18)==nil)
assert(step(39).action=="slinger_shot")
ammo.pouch,ammo.loaded=1,1;o.target_airborne=false;step(40);step(41)
o.target_airborne=true;step(43);assert(step(76).action=="slinger_shot")
ammo.pouch,ammo.loaded=0,0;ammo.type=0;o.target_airborne=false;step(77);step(78)
o.target_airborne=true;step(90)
local limit,_,third=step(120);assert(limit==nil and third.attempts==3 and third.verified==3)
for _,ed in ipairs({{target_proof=false},{flash_aim_source="root"},{flash_target_in_front=false},
    {flash_aim_age=.3},{target_airborne_source=false},{target_id=5},{mounted=true},{in_combat=false}}) do
    o=sample();for k,v in pairs(ed) do o[k]=v end
    flash=Flash.new(goal,source);step(0);assert(step(2)==nil and loads==1)
end
assert(Flash.new({enemy_symbol="EM0156_00_0"},source):step(sample(),100,true)==nil)
local rey={enemy_symbol="EM0156_00_0",asset_id="600100",mission_id=450,legendary_id=2,enemy_id=23}
flash=Flash.new(rey,source)
o=sample()
o.quest_id,o.target_id,o.target_legendary,o.target_object_address=450,23,2,"ptr"
o.target_profile,o.weapon_type="rey_dau",0
o.enemy_state={flash_active=false,flash_accepted=true,sample_at=10}
o.action_name,o.motion_id,o.motion_bank_id,o.action_frame="app.Em0156_00Action.cToRailgunFly",169,50,15
ammo.pouch,ammo.type,ammo.loaded=3,6,3
assert(not step(10))
assert(not step(10.3),"stale acceptance flag")
o.enemy_state.sample_at=10.3
o.action_frame=72
assert(not step(10.33),"defend imminent cannon")
o.action_frame=18
o.flash_yaw_deg=25
assert(step(10.35).action=="slinger_aim")
o.slinger_aim_active,o.flash_yaw_deg=true,3
o.storm={lead=.08}
assert(not step(10.43))
o.storm=nil
assert(step(10.46).action=="slinger_shot")
ammo.loaded=2
o.enemy_state.flash_active,o.enemy_state.flash_started_at=true,10.52
local _,_,r=step(10.58)
assert(r.verified==1 and r.last.blinded_at==10.52)
o.target_airborne=false
step(10.7)
assert(not step(11.45))
assert(r.last.grounded_at and not step(11.65))
local index=7
source.cursor=function()return index,15,true end
flash=Flash.new(rey,source)
o.in_combat,o.mounted,o.mount_navigating,o.distance=false,true,true,185
o.target_airborne,o.slinger_aim_active=false,false
ammo.type,ammo.loaded=0,0
assert(step(14).action=="next_item")
index=15
assert(step(14.25).action=="release")
assert(not step(14.3))
assert(step(14.4).action=="use_selected")
assert(not step(15))
o.mount_navigating=false
flash=Flash.new(rey,source)
assert(not step(16))
print("Flash Pod: native identity gates, confirmed load and aim, priority, cooldown, conservation and three-shot cap passed")
