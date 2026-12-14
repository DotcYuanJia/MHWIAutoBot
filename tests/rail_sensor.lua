local Rail=require("orange.rail_sensor")
local Rey=require("orange.rey")
local callbacks,afters={},{}
local now=3
os.clock=function() return now end
local function obj(t)
    return {call=function(_,k)return t[k] end,get_address=function() return t.id end}
end
sdk={
    find_type_definition=function()return {get_method=function(_,n)return n end} end,
    hook=function(m,pre,post)callbacks[m]=pre;afters[m]=post;assert(post(123)==123)end,
    to_managed_object=function(v)return v end
}
local function shell(hash,id,owner)
    return obj({get_NameHash=hash,get_ShellOwner=obj({id=owner}),get_Setting=obj({
        get_AttackCollisionID=id,get_ShootingInfo=obj({get_StartPos={x=10,y=4,z=0},
        get_GroundPos={x=10,y=1,z=5},get_TargetPos={x=10,y=1,z=5}})})})
end
local function laser(s,contact,pos)
    callbacks["updateMain(System.Single)"]({[2]=obj({get_Shell=s,get_IsContactTerrain=contact,
        get_ContactTerrainPos=pos,get_ContactTerrainNormal={x=0,y=1,z=0}})})
end
local function frame()
    return {target_object_address="44",target_unique_index=17,target_profile="rey_dau",
        target_position={x=10,y=0,z=0},player_position={x=0,y=0,z=0},bearing_deg=0,
        action_name="app.Em0156_00Action.cRailgunShortRange",target_legendary=2,
        motion_id=363,motion_bank_id=2,action_frame=35,drawn=false,
        quest_id=450,playing=true,target_found=true,distance=10}
end
local o=frame()
Rail.sample(o,now)
local warning=shell(2872789760,-1,44)
local at={x=-1,y=0,z=5}
laser(shell(2872789760,-1,45),true,at)
laser(shell(2872789760,13,44),true,at)
assert(not o.rail_events.warning,"exclude another owner and mismatched collision ID")
laser(warning,false,at)
Rail.sample(o,now)
assert(o.rail_events.warning.ground_hint and not o.rail_point,"ground hint is not proof")
laser(warning,true,{x=100,y=0,z=0})
Rail.sample(o,now)
assert(not o.rail_point,"invalid telegraph length")
laser(warning,true,at)
o=frame()
Rail.sample(o,now)
assert(o.rail_point_source=="warning")
local a=Rey.escape_step({},o,now,90)
assert(a>=180 and a<=270,"move away from terrain warning despite previous right strafe")
assert(o.rail_escape.source=="warning")
now=3.1
o=frame()
o.action_name="app.Em0156_00Action.cToRailgunShortRangeTakeOff"
o.motion_id,o.action_frame=365,14
laser(shell(3882583282,13,44),true,{x=-1,y=0,z=-4})
Rail.sample(o,now)
assert(o.rail_point_source=="beam" and o.rail_warning_error==9)
local b=Rey.escape_step({},o,now,-90)
assert(b>=90 and b<=180,"prefer the observed beam contact over its warning")
local child=obj({get_NameHash=1892637248,get_ParentShell=shell(3882583282,13,44),
    get_Setting=obj({get_AttackCollisionID=14}),
    get_GameObject=obj({get_Transform=obj({get_Position={x=-1,y=0,z=-4}})})})
callbacks["onActivateShell(ace.ShellBase)"]({[3]=child})
Rail.sample(o,now)
assert(o.rail_child_error==0)
o=frame()
o.target_unique_index=99
Rail.sample(o,now)
assert(not o.rail_point and not o.rail_events.impact,"target isolation")
now=4
laser(warning,true,at)
o=frame()
Rail.sample(o,now)
assert(not o.rail_point and not o.rail_events.warning,"expired watch")
local q=Rey.escape_step({},o,now,-90)
assert(q==225 and o.rail_escape.source=="geometry")
o.rail_point,o.rail_point_source,o.rail_point_age=at,"beam",.7
assert(Rey.escape_step({},o,now,-90)==q and o.rail_escape.source=="geometry")
o=frame();o.action_name="app.Em0156_00Action.cToRailgunAttack"
o.motion_bank_id,o.motion_id,o.action_frame=50,166,310
o.mounted,o.hunter_action_name=true,"app.PlayerCommonAction.cPorterRideRun"
o.distance,o.aim_distance,o.health_ratio=17.7,11.6,1
o.aim_age,o.aim_reachable,o.aim_bearing_deg=.05,true,6
assert(Rey.land_for_opening(o,"cToRailgunAttack",354))
assert(not Rey.land_for_opening(o,"cToRailgunAttack",76))
o.hunter_action_name="app.PlayerCommonAction.cPorterRideStepFallJump"
assert(not Rey.land_for_opening(o,"cToRailgunAttack",354))

-- The activation event can lack ShootingInfo and a terrain result can
-- first appear after updateMain. Require a fresh geometric bound.
local function post_contact(age,normal,other)
    Rail.reset()
    now=now+1
    local storage={}
    thread={get_hook_storage=function()return storage end}
    local x=frame()
    x.head_position,x.head_age={x=9,y=4,z=0},age
    Rail.sample(x,now)
    local v={get_NameHash=3882583282,get_ShellOwner=obj({id=44}),
        get_Setting=obj({get_AttackCollisionID=13})}
    local c={get_Shell=obj(v),get_IsContactTerrain=false,get_ContactTerrainPos=at,
        get_ContactTerrainNormal=normal}
    local key="updateMain(System.Single)"
    callbacks[key]({[2]=obj(c)})
    assert(not x.rail_events.beam.contact)
    c.get_IsContactTerrain=true
    if other then x.target_unique_index=10;Rail.sample(x,now) end
    assert(afters[key](456)==456)
    Rail.sample(x,now)
    return x
end
local m=post_contact(.05,{x=0,y=1,z=0})
assert(m.rail_point_source=="beam" and m.rail_events.beam.bound=="jaw")
assert(m.rail_events.beam.stage=="post" and m.rail_post_updates==1)
assert(not post_contact(.22,{x=0,y=1,z=0}).rail_point)
assert(not post_contact(0,{x=1,y=0,z=0}).rail_point)
assert(not post_contact(0,{x=0,y=1,z=0},true).rail_point)
Rail.reset()
now=8
local mark=frame()
mark.action_name="app.Em0156_00Action.cSlashLeftDouble"
local function activate(owner,hash,id,x)
    local storage={}
    thread={get_hook_storage=function()return storage end}
    local emitter=obj({get_NameHash=hash,get_ShellOwner=obj({id=owner}),
        get_Setting=obj({get_AttackCollisionID=id}),
        get_GameObject=obj({get_Transform=obj({get_Position={x=x,y=0,z=1}})})})
    local key="onActivateShell(ace.ShellBase)"
    callbacks[key]({[3]=emitter})
    assert(afters[key](55)==55)
end
Rail.sample(mark,now)
activate(45,611639840,-1,1)
activate(44,611639840,12,1)
activate(44,611639840,-1,150)
Rail.sample(mark,now)
assert(not mark.ground_events)
activate(44,611639840,-1,1)
Rail.sample(mark,now)
assert(#mark.ground_events==1 and mark.ground_events[1].at==9)
for k=1,5 do
    now=8+k*.2
    mark=frame()
    mark.action_name="app.Em0156_00Action.cToSlashLeftDoubleSecond"
    Rail.sample(mark,now)
end
activate(44,1029343015,12,1)
Rail.sample(mark,now)
assert(#mark.ground_events==1 and mark.ground_events[1].id==17)
local setup="setup(via.GameObject, ace.cShellSetupArgs)"
local new_shell=obj({get_NameHash=611639840,get_ShellOwner=obj({id=44}),
    get_GameObject=obj({get_Transform=obj({get_Position={x=4,y=0,z=2}})})})
local params=obj({get_NameHash=611639840,get_AttackCollisionID=-1})
local data={}
thread={get_hook_storage=function()return data end}
callbacks[setup]({[2]=new_shell,[4]=params})
assert(afters[setup](63)==63)
Rail.sample(mark,now)
assert(#mark.ground_events==2 and mark.ground_diag.last_ready==now)
local lean=frame()
lean.action_name=mark.action_name
Rail.sample(lean,now,true)
assert(lean.ground_status and lean.ground_status.last_ready==mark.ground_status.last_ready)
assert(lean.ground_status.spawn==mark.ground_status.spawn and not lean.ground_diag)
data={}
callbacks[setup]({[2]=new_shell,[4]=obj({get_NameHash=611639840,get_AttackCollisionID=9})})
assert(afters[setup](64)==64)
Rail.sample(mark,now)
assert(mark.ground_diag.counts.collision_16_9==1)
mark=frame()
mark.target_unique_index=110
Rail.sample(mark,now)
assert(not mark.ground_events)
print("Ground activation: verified caster, collision ID, terrain, handover and target change passed")
print("Rey: owner, terrain validation, position priority, exit geometry, stale and mounted opening passed")
