local E=require("orange.exposure")
local Combat=require("orange.combat")
local function object(t)
    t.call=function(self,k,...) local v=self[k];if type(v)=="function" then return v(...) end;return v end
    return t
end
local function list(items)
    return object({get_Count=#items,get_Item=function(i)return items[i+1]end})
end
local function array(items)
    return {get_size=function()return #items end,get_element=function(_,i)return items[i+1] end}
end
local origin={x=0,y=0,z=0}
local head={x=3,y=2,z=0}
local parts=object({get__WeakPointParts=array({object({isColEnable=true})})})
local normal=object({get_State=0,get_IsEnableColliderState=true,get_ScarIndex=1})
local raw=object({get_State=2,get_IsEnableColliderState=true,get_ScarIndex=8})
local em=object({get_Parts=parts,get_Scar=object({get_ScarParts=array({normal,raw})})})
local browser=object({getActiveWeakPointPos=array({}),getActiveWeakPointIndexList=list({}),
    getScarIndexListFromState=list({}),getScarPos=function(k)assert(k==8);return head end})
local count=0
local s=E.read(em,browser,head,origin,2,true,function()count=count+1 end)
assert(s.weak==1 and s.wounds==1 and count==2)
raw.get_IsForceDisableCollision=true
parts.get__WeakPointParts=array({object({isColEnable=false})})
s=E.read(em,browser,head,origin,2,true,function()error("inactive")end)
assert(s.weak+s.wounds==0)
browser.getActiveWeakPointIndexList=list({0})
s=E.read(em,browser,head,origin,2,true,function(p,k,i)assert(p==head and k=="active_head" and i==0)end)
assert(s.weak==1 and s.weak_source=="active_index_head")
local live=object({get_State=2,get_IsForceDisableCollision=false,get_ScarIndex=65543,
    get_IsEnableColliderState=true})
local own={get_address=function()return 42 end}
local sc=object({get_Owner=own,get_Parts=live,get_Pos=head})
local bucket=object({get_Parts=live,get__ScarCompList=list({sc})})
local enemy=object({get_ScarManager=object({get_ScarList=array({bucket})})})
local br=object({isHasRawScar=true,getScarIndexListFromState=list({65543}),getScarState=2})
s=E.read(em,br,head,origin,2,true,function(p,k,id)
    assert(k=="open_wound" and id==65543 and p.x==3)
end,enemy,own)
assert(s.wounds==1 and s.wounds_source=="scar_component" and s.first_key==65543)
bucket.isSetuped,bucket.getCenterPos,bucket.get__ScarCompList=true,head,nil
s=E.read(em,br,head,origin,2,true,function(p,k,id)
    assert(k=="open_wound" and id==65543 and p.x==3)
end,enemy,own)
assert(s.wounds==1 and s.wounds_source=="scar_center")
bucket.getCenterPos,bucket.getPosList={x=1000,y=3,z=1},array({head})
s=E.read(em,br,head,origin,2,true,function()end,enemy,own)
assert(s.wounds==1 and s.wounds_source=="scar_point")
bucket.isSetuped=false
s=E.read(em,br,head,origin,2,true,function()error("uninitialized holder") end,enemy,own)
assert(s.wounds==0)
bucket.isSetuped=true
live.get_IsForceDisableCollision=true
s=E.read(em,br,head,origin,2,true,function()error("disabled scar")end,enemy,own)
assert(s.wounds==0)

local function obs()
    return {quest_id=450,target_profile="rey_dau",target_anatomy="rey_dau",target_legendary=2,
        target_found=true,target_unique_index=10,target_hp=15000,weapon_type=0,drawn=true,mounted=false,
        health_ratio=.95,stamina_ratio=.8,damage_action=false,action_name="app.Em0156_00Action.cRoar",
        motion_bank_id=4,motion_id=1,action_frame=148,move_action_enabled=true,focus_active=false,aim_active=false,
        hunter_action_name="app.Wp00Action.cTackle",hunter_motion_bank_id=20,hunter_motion_id=217,
        hunter_action_frame=30.1,aim_kind="head",aim_age=.02,aim_height=1,aim_bearing_deg=0,aim_distance=4,
        distance=6,hit_count=6,hit_tracking=true,bearing_deg=0,facing_bearing_deg=0,in_combat=true}
end
for _,id in ipairs({217,279,280})do
    local o,c=obs(),Combat.new()
    o.hunter_motion_id,o.hunter_action_frame=id,29
    o.aim_kind,o.focus_active,o.aim_active="active_head",true,true
    o.gs_tracks={slot=0,slots=3,focus_strike={index=54,source="bits",open=false,pre=true}}
    local i=c:step(o,0)
    assert(not i or i.action~="focus_strike")
    o.hunter_action_frame=32
    i=c:step(o,.04)
    assert(i and i.action=="focus_strike" and i.focus_active)
    assert(not c:step(o,.13))
    o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cPenetrateSlashHigh",532,4
    c:step(o,.30)
    assert(o.finisher_result.state=="animation" and o.order_result.state=="observed")
    o.hit_count,o.last_hit_action,o.last_hit_time=7,o.hunter_action_name,.49
    c:step(o,.55)
    assert(o.finisher_result.state=="contact","a hit is not yet a stagger")
    o.action_name,o.motion_bank_id,o.motion_id,o.action_frame="app.Em0156_00Action.cDamageMax",3,6,1
    c:step(o,.63)
    assert(o.finisher_result.state=="reaction" and o.finisher_result.reaction=="cDamageMax")
end
local c,o=Combat.new(),obs()
o.hunter_action_name,o.hunter_motion_id,o.aim_kind="app.Wp00Action.cMove",30,"open_wound"
local i=c:step(o,1)
assert(i.action=="focus")
assert(not c:step(o,1.11))
o.hunter_action_name,o.focus_active,o.aim_active="app.Wp00Action.cAimIdle",true,true
i=c:step(o,1.16)
assert(i.action=="focus_strike" and i.focus_active)
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cPenetrateSlashHitWeak",533,17
i=c:step(o,1.51)
assert(i.action=="focus_strike" and i.wound_finish)
assert(not c:step(o,1.56))
o=obs()
o.aim_kind,o.focus_active,o.aim_active="active_head",true,true
o.gs_tracks={slot=0,slots=3,focus_strike={index=54,source="bits",open=true,pre=true}}
o.hunter_action_frame=121.5
assert((Combat.new():step(o,0)or{}).action~="focus_strike")
o.hunter_motion_bank_id,o.hunter_action_frame=21,38
assert((Combat.new():step(o,0)or{}).action~="focus_strike")
print("Weak point index, scar state, tackle routes, actual attack, contact and distinct stagger evidence passed")
o,c=obs(),Combat.new()
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cWpMoveOn",221,7
o.aim_candidate_uid=o.target_unique_index
o.aim_candidates={{kind="active_head",distance=5.78,age=.04,height=1.82,bearing_deg=16.3}}
assert(c:step(o,1).action=="focus","prepare the focus on a confirmed drawn blade")
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cVerticalSlash",302,10
local align=c:step(o,1.09)
assert(align.action=="turn" and align.maintain_focus,"preserve LT until the follow-up can start")
o.aim_candidates[1].bearing_deg=5
o.aim_candidates[1].distance=4.2
o.aim_kind,o.aim_distance="active_head",4.2
o.focus_active,o.aim_active=true,true
o.hunter_motion_id,o.hunter_action_frame=213,35
o.gs_tracks={slot=0,slots=3,focus_strike={index=54,source="bits",open=false,pre=true}}
local queued=c:step(o,1.41)
assert(queued.action=="focus_strike" and queued.duration>.3)
o.hunter_action_frame=39.55
assert(not c:step(o,1.63) and o.focus_buffer.entry==48,"never overwrite a focus strike during hit-stop")
o.hunter_action_frame=47.4
assert(not c:step(o,1.79))
o.hunter_action_name,o.hunter_motion_id,o.hunter_action_frame="app.Wp00Action.cPenetrateSlash",532,2
assert(not c:step(o,1.88) and o.order_result.state=="observed")
