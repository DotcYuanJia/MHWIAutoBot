-- Each quest has one selected target species, even if other monsters are
-- streaming. A resumed identity is stricter than a same-species match.
local T=require("orange.targets")
local function obj(methods,address)
    return {get_address=function()return address end,
        call=function(_,k,...)local f=methods[k]; if type(f)=="function" then return f(...) end;return f end}
end
local function arr(values)
    return {get_size=function()return #values end,get_element=function(_,i)return values[i+1] end}
end
local function animal(species,uid,rank,main,story,role)
    local data={get_EmID=species,get_UniqueIndex=uid,get_LegendaryID=rank,get_IsBoss=true,
        get_IsMainTarget=main,get_StoryTargetID=story,get_RoleID=role or 0,
        get_ThisTargetAccessKey=obj({get_Valid=true},uid)}
    local b=obj(data)
    return obj({get_Context=obj({get_Em=obj(data)}),get_Browser=b,get_Object=obj({},uid+1000)}),b
end
local actors,issued,lookup={}, {}, {}
local manager=obj({["findEnemy_UniqueIndex(System.Int32)"]=function(uid)return lookup[uid] end,
    ["findEnemyList_EmID(app.EnemyDef.ID)"]=function()return arr(actors) end})
sdk={get_managed_singleton=function()return manager end}
local claims={}
local director=obj({getQuestTargetEmBrowsers=function()return arr(issued) end,
    ["isQuestTarget(app.TARGET_ACCESS_KEY)"]=function(key)return claims[key:get_address()] end})
local normal={asset_id="101000",mission_id=76,enemy_id=19,legendary_id=0,role_id=0,story_target_id=-1}
local pilot={asset_id="600100",mission_id=450,enemy_id=23,enemy_symbol="EM0156_00_0",legendary="KING",legendary_id=2,role_id=0,story_target_id=101}
local training={asset_id="109005",mission_id=811,enemy_id=23,legendary="KING",legendary_id=2,role_id=0,training_only=true,story_target_id=101}
local frog,fb=animal(19,41,0,false,-1)
local decoy,db=animal(19,43,0,true,-1)
actors,issued={decoy,frog},{fb}
local target,proof=T.find(normal,nil,nil,director)
assert(target==frog and proof=="director_uid")
issued={};claims[41]=true
target,proof=T.find(normal,nil,nil,director)
assert(target==frog and proof=="director_target")
claims={};actors={frog}
assert(T.find(normal,nil,nil,director)==nil) -- an unlabeled bystander is insufficient
actors,issued={decoy},{db}
assert(T.find(normal,41,"1041",director)==nil)
lookup[41]=frog;assert(T.find(normal,41,nil,director)==frog)
local rey,rb=animal(23,140,2,false,-1)
local ordinary,ob=animal(23,141,0,true,101)
local other=animal(23,142,2,false,-1)
actors,issued={ordinary,rey},{}
target,proof=T.find(pilot,nil,nil,director)
assert(target==rey and proof=="unique_quest_species_and_rank")
actors={rey,other};assert(T.find(pilot,nil,nil,director)==nil)
actors,issued={ordinary,rey},{ob,rb,fb}
assert(T.find(training,nil,nil,director)==rey)
actors,issued={ordinary,other},{ob}
assert(T.find(training,140,"1140",director)==nil)
local camp=require("orange.camp")
local base={}
assert(camp.choose(obj({get_MissionId=76,getStage=0}),base,normal)==base)

-- Exercise the same sample entry point that the runner calls. A frog without
-- an active wound or weak point uses its own body/root, never Rey Dau joints.
package.loaded["orange.items"]={available=function()return {} end}
package.loaded["orange.threats"]={sample=function()end,reset=function()end}
package.loaded["orange.cancel_windows"]={pre=function()end}
local sampled_quest=76
local asked_for_joint=false
local world=obj({get_Position={x=0,y=0,z=0},getJointByName=function()asked_for_joint=true end})
local frog_b=obj({get_EmID=19,get_RoleID=0,get_LegendaryID=0,get_UniqueIndex=41,
    get_ModelCenterPos={x=1,y=1,z=4}})
local mesh=obj({get_Transform=world},5001)
local frog_info=obj({get_Context=obj({get_Em=obj({get_EmID=19,get_IsBoss=true,get_RoleID=0,
    get_UniqueIndex=41,get_LegendaryID=0})}),get_Object=mesh,get_Browser=frog_b,
    get_Pos={x=1,y=0,z=4},get_CharacterValid=true,get_Character=obj({})})
actors,issued={frog_info},{frog_b}
lookup[41]=frog_info
local hunter_fields={get_WeaponType=0,get_IsWeaponOn=false,get_HunterContext=obj({get_AimType=1,get_IsAim=true})}
local managers={["app.EnemyManager"]=manager,["app.MissionManager"]=obj({get_IsPlayingQuest=true,
    get_QuestDirector=director,get_ActiveQuestData=obj({get_MissionId=function()return sampled_quest end})}),
    ["app.PlayerManager"]=obj({getMasterPlayer=obj({get_Object=mesh,get_Character=obj(hunter_fields)})})}
sdk.get_managed_singleton=function(name)return managers[name]end
sdk.get_primary_camera=function()return nil end
sdk.find_type_definition=function(name)
    if name=="app.HunterDef.AIM_TYPE" or name=="app.Option.ID" then
        return {get_field=function(_,k)
            local id=({SLINGER=1,POINT_ATTACK=3,CAMERA_AIM_TYPE_SLINGER=319})[k]
            if id then return {get_data=function()return id end}end
        end}
    end
    if name=="app.OptionUtil" then return {get_method=function()return {call=function()return 0 end}end}end
    if name=="app.EnemyDef.ID" then return {get_field=function(_,symbol)
        local id=({EM0156_00_0=23,EM0002_00_0=1})[symbol]
        if id then return {get_data=function()return id end}end
    end}end
end
local sensors=require("orange.sensors")
local obs=sensors.sample(true,normal)
assert(obs.target_found and obs.target_id==19 and obs.target_profile=="generic" and obs.target_unique_index==41)
assert(obs.aim_kind=="body_center" and not asked_for_joint and obs.head_facing_player_deg==nil)
sampled_quest=450
assert(sensors.sample(true,normal).target_found==nil)
local airborne={mission_id=580,enemy_id=1,role_id=0,legendary_id=0,story_target_id=101}
local parts={Head=7,Neck2=7,L_IndexW2=5,R_IndexW2=5,Tail4=5,Tail6=4,L_Foot0=2,R_Foot0=2.1}
local wings=obj({getJointByName=function(name)
    assert(parts[name],name)
    local pos=parts[name]
    return obj({get_Position=type(pos)=="table" and pos or {x=0,y=pos,z=2}})
end})
local enemy_body=obj({get_Transform=wings},6002)
local foe_state={get_EmID=1,get_UniqueIndex=55,get_LegendaryID=0,get_RoleID=0,get_IsBoss=true,
    get_IsFly=true,get_IsGround=false}
local foe_browser=obj(foe_state)
local character={isStateFly=true,isStateGround=false}
local foe=obj({get_Context=obj({get_Em=obj(foe_state)}),get_Object=enemy_body,get_Browser=foe_browser,
    get_Pos={x=1,y=6,z=4},get_CharacterValid=true,get_Character=obj(character)})
local basis={[0]={x=-1,y=0,z=0},[1]={x=0,y=1,z=0},[2]={x=0,y=0,z=-1},[3]={x=2,y=1,z=0}}
sdk.get_primary_camera=function()return obj({get_WorldMatrix=basis})end
sampled_quest,actors,issued=580,{foe},{foe_browser}
obs=sensors.sample(true,airborne)
assert(obs.target_profile=="generic" and obs.target_anatomy=="rathalos" and obs.aim_kind=="left_foot"
    and obs.aim_height==2 and obs.aim_reachable==true)
assert(obs.target_airborne and obs.target_airborne_source=="browser_and_character")
assert(obs.slinger_aim_active==true and obs.slinger_aim_option==0 and obs.flash_target_in_front==true)
assert(obs.flash_aim_source=="head_joint" and math.abs(obs.flash_yaw_deg-45)<0.01 and obs.flash_pitch_deg>64)
for k in pairs(parts) do parts[k]=6 end
character.isStateFly,character.isStateGround=false,true
hunter_fields.get_IsWeaponOn=true
sensors.sample(false)
obs=sensors.sample(true,airborne)
assert(obs.target_anatomy=="rathalos" and obs.aim_reachable==false and obs.aim_height==6)
assert(obs.target_airborne==nil and obs.slinger_aim_active==false)
-- Hit-confirmed ground attacks can use the near head/center. During a
-- committed slash keep following the head's *new position*, but release a
-- point that rises out of reach or when a real active weak point opens.
local clock=os.clock
local tick=clock()+1
os.clock=function()return tick end
local function sample_part()
    tick=tick+0.15
    return sensors.sample(true,airborne)
end
parts.Head={x=0,y=1,z=4}
parts.Tail4={x=0,y=0.8,z=2.9}
obs=sample_part()
assert(obs.aim_kind=="head")
local action={get_type_definition=function()return {get_full_name=function()return "app.Wp00Action.cVerticalSlash" end}end}
hunter_fields.get_BaseActionController=obj({get_CurrentAction=action})
parts.Head={x=0,y=1,z=6}
obs=sample_part()
assert(obs.aim_kind=="head" and obs.aim_position.z==6)
parts.Head=6
obs=sample_part()
assert(obs.aim_kind=="tail")
hunter_fields.get_BaseActionController=nil
foe_state.get_ModelCenterPos={x=0,y=1,z=3.1}
obs=sample_part()
assert(obs.aim_kind=="body_center")
foe_state.getActiveWeakPointPos=arr({{x=0,y=1,z=4}})
obs=sample_part()
assert(obs.aim_kind=="active_weak_point")
os.clock=clock
-- Focus loss drops managed objects; only the same UID may be reacquired in
-- the same session, even if the director temporarily lists a different actor.
assert(not sensors.sample(false,airborne).target_found)
local alternate,other_browser=animal(1,56,0,true,101)
actors,issued={alternate},{other_browser}
obs=sensors.sample(true,airborne)
assert(obs.target_found==false and obs.target_object_address==nil)
sensors.sample(false,airborne)
actors,issued,lookup[55]={foe},{foe_browser},foe
obs=sensors.sample(true,airborne)
assert(obs.target_unique_index==55 and obs.target_proof=="tracked_instance")
local next_session={}
for k,v in pairs(airborne) do next_session[k]=v end
actors,issued={alternate},{other_browser}
obs=sensors.sample(true,next_session)
assert(obs.target_unique_index==56 and obs.target_proof=="director_uid")
print("Assigned UID, target access key, same-species ambiguity, raid rank, pilot fallback and generic camp passed")
