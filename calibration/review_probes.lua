-- Reconstructed from the public examples in the shared review. No game or
-- input API is loaded. Run in its own Lua VM against either code directory.
local clock,now=os.clock,0
local function obj(methods,addr)
    return {call=function(_,k,...)
        local v=methods[k]
        if type(v)=="function" then return v(...) end
        return v
    end,get_address=function()return addr end}
end
local function vec(x,y,z)return {x=x,y=y,z=z} end
local function array(t)return {get_size=function()return #t end,get_element=function(_,i)return t[i+1] end} end
local function actor(s)return {get_type_definition=function()return {get_full_name=function()return s end}end} end
local pos,parts,weak,face=vec(0,0,0),{}, {},0
local mat={[0]=vec(1,0,0),[1]=vec(0,1,0),[2]=vec(0,0,-1),[3]=vec(0,0,0)}
local ht=obj({get_Position=function()return pos end,get_WorldMatrix=function()
    return {[2]=vec(-math.sin(math.rad(face)),0,math.cos(math.rad(face))),[3]=pos} end})
local hm=obj({get_Transform=ht})
local hunter={get_WeaponType=0,get_IsWeaponOn=true,get_GameObject=hm,checkEnableMoveAction=true,
    get_IsCombat=true,get_IsPorterRiding=false}
local tr=obj({getJointByName=function(k)if parts[k] then return obj({get_Position=parts[k]}) end end})
local browser=obj({getActiveWeakPointPos=function()return array(weak)end})
local foe=obj({get_Object=obj({get_Transform=tr},123),get_Pos=vec(0,0,6),get_CharacterValid=true,
    get_Character=obj({getCurrentAction=actor("app.Em0156_00Action.cWalk")})})
local singletons={["app.MissionManager"]=obj({get_IsPlayingQuest=true,get_ActiveQuestData=obj({get_MissionId=450})}),
    ["app.PlayerManager"]=obj({getMasterPlayer=obj({get_Object=hm,get_Character=obj(hunter)})})}
sdk={get_managed_singleton=function(k)return singletons[k]end,
     get_primary_camera=function()return obj({get_WorldMatrix=mat})end,
     find_type_definition=function(k)
        if k=="app.EnemyDef.ID" then return {get_field=function(_,n)
            if n=="EM0156_00_0" then return {get_data=function()return 23 end} end end} end
     end}
package.loaded["orange.targets"]={inspect=function()return {uid=4,species=23,legendary=2},obj({}),obj({}),browser end,
    compatible=function()return true end,matches_instance=function()return true end,find=function()return foe,"mock"end}
package.loaded["orange.items"]={available=function()return {}end}
package.loaded["orange.threats"]={sample=function()end,reset=function()end}
package.loaded["orange.cancel_windows"]={pre=function()end}
package.loaded["orange.intent_sensor"]={reset=function()end,observe=function()end,conditions=function()end}
local Sensors,Combat=require("orange.sensors"),require("orange.combat")
local function setup(head,foot,active,dash)
    parts={Head=head,L_Foot0=foot}
    weak=active and head and {head} or {}
    hunter.get_IsWeaponOn=not dash
    hunter.get_BaseActionController=obj({get_CurrentAction=actor(dash and "app.PlayerCommonAction.cDash" or "app.Wp00Action.cIdle")})
    face=0
    return {mission_id=450,asset_id="600100"}
end
local function snap(g)
    local o=Sensors.sample(true,g)
    o.health_ratio,o.stamina_ratio=1,1
    return o
end
local function policy(config)return Combat.new(config) end
local function play(o,controller,t)
    local a,why=controller:step(o,t)
    return a and a.action or "-",why,a
end
local function run(config)
    local r={}
    local function aim(label,h,f,lit,dash,heading)
        local g=setup(h,f,lit,dash)
        face=heading or 0
        local s=snap(g)
        local a=play(s,policy(config),0)
        r[label]={s.aim_kind or "-",a,(s.aim_decision or {}).selected or s.aim_kind or "-"}
    end
    local foot=vec(0,0,3.5)
    aim("A_dim",vec(0,0,6.5),foot,false)
    aim("B_far_weak",vec(0,0,6.5),foot,true)
    aim("C_close_weak",vec(0,0,4),foot,true)
    aim("D_draw",vec(0,0,5.7),foot,true,true)
    aim("E_off_axis",vec(-3.686,0,2.581),foot,true)
    aim("F_high",vec(0,5,3),foot,true)
    aim("G_empty",vec(0,0,7.5),vec(0,0,6),true)
    aim("H_rear",vec(0,0,-3.7),foot,true)
    aim("I_no_weak",vec(0,0,4),nil,false)
    aim("J_turn",vec(-3.686,0,2.581),nil,true)
    aim("K_wrong_facing",vec(0,0,3.2),nil,true,false,130)
    for _,lit in ipairs({false,true}) do
        local g,c=setup(vec(0,0,6.5),foot,lit),policy(config)
        local count={}
        for tick=0,1199 do
            now=tick*.05
            local a=play(snap(g),c,now)
            count[a]=(count[a] or 0)+1
        end
        r[lit and "static_lit" or "static_dim"]={count.attack or 0,count.approach or 0,count["-"] or 0}
    end
    local function base(m,dist)
        return {target_profile="rey_dau",target_anatomy="rey_dau",target_found=true,target_unique_index=4,
            quest_id=450,action_name="app.Em0156_00Action."..m,playing=true,weapon_type=0,
            hunter_action_name="app.Wp00Action.cIdle",drawn=true,mounted=false,health_ratio=1,
            stamina_ratio=1,distance=dist,bearing_deg=0,facing_bearing_deg=0,move_action_enabled=true,
            player_position=vec(0,0,0),target_position=vec(0,0,dist),in_combat=true,
            aim_kind="head",aim_reachable=true,aim_distance=dist,aim_bearing_deg=0,aim_age=0,aim_height=0}
    end
    for k,x in ipairs({{20,19,0},{20,19,1.1},{6,6,0}}) do
        local c,o=policy(config),base("cWalk",x[1])
        local counts={}
        for tick=0,1199 do
            o.aim_distance=x[2]+(tick%2)*x[3]
            local a=play(o,c,tick*.05)
            counts[a]=(counts[a] or 0)+1
        end
        r[({"fixed_root","swinging_joint","near_blocked"})[k]]={counts.mount or 0,counts.approach or 0,counts.strafe or 0}
    end
    local c=policy(config)
    local o=base("cRailgunPetitFly",4)
    o.motion_bank_id,o.motion_id,o.action_frame=50,206,0
    local first=play(o,c,0)
    o.motion_bank_id,o.motion_id,o.action_frame=2,137,0
    local second=play(o,c,1.4)
    o.action_frame=21
    o.hunter_action_name,o.move_action_enabled="app.Wp00Action.cDodgeFront",false
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,60,6
    local third=play(o,c,1.75)
    r.S1_petit={first,second,third}
    for _,a in ipairs({"cDodge","cDodgeFront","cDodgeLeft","cDodgeRight","cDodgeBack"}) do
        o=base("cWalk",3);o.hunter_action_name="app.Wp00Action."..a;o.move_action_enabled=false
        o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,60,5
        r["S2_"..a]={(play(o,policy(config),0))}
    end
    c=policy(config)
    o=base("cWalk",10)
    o.body_attack_shapes,o.body_attack_shape,o.body_attack_set=1,"sphere",7
    o.body_attack_resource,o.body_attack_distance=123,6
    c:body_threat(o,0)
    o.body_attack_resource,o.body_attack_distance=124,3.5
    local threat,eta=c:body_threat(o,.1)
    r.S3_switch={tostring(threat),eta or "-"}
    o=base("cDamageDown",3)
    local waits=0
    local release
    c=policy(config)
    for tick=0,56 do
        local a,why=play(o,c,tick*.05)
        if a=="release" then release=tick*.05;break end
        if why=="charging great sword" then waits=waits+1 end
    end
    r.S4_no_charge={waits,release or "-"}
    for _,f in ipairs({190,419}) do
        o=base("cToRailgunAttack",3);o.motion_bank_id,o.motion_id,o.action_frame=50,163,f
        local a,_,i=play(o,policy(config),0)
        r["S5_enter_"..f]={a,i and i.duration or "-",o.rey_recovery_frames or "-"}
    end
    o=base("cToRailgunAttack",3)
    o.motion_bank_id,o.motion_id,o.action_frame=2,47,235
    o.hunter_action_name="app.Wp00Action.cStrongVerticalSlash"
    o.hunter_motion_bank_id,o.hunter_motion_id,o.hunter_action_frame=20,237,62
    r.S6_late={(play(o,policy(config),0))}
    o=base("cDamageDown",3)
    c=policy(config)
    play(o,c,0);o.hunter_action_name="app.Wp00Action.cCharge";o.charge_level=3
    r.S7_confirmed={(play(o,c,1.8))}
    return r
end
return function(config)
    now=0
    os.clock=function()return now end
    local ok,r=pcall(run,config)
    os.clock=clock
    if not ok then error(r) end
    return r
end
