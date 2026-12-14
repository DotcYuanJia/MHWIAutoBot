local F=require("orange.hit_forecast")
local P=require("orange.hit_policy")
local V=require("orange.hit_preview")
local C=require("orange.combat")
local function vec(x,y,z) return {x=x,y=y,z=z} end
local function atk(i,x,z,y,r,set)
    local s={x,y or 1,z,x,y or 1,z,r or .4}
    s.index,s.kind,s.activation,s.resource,s.request,s.key=i,1,4,1,set or 6,i
    return s
end
local function frame(t,shapes,x)
    x=x or 0
    return {at=t,hunter_source="live",shapes=shapes,forward=vec(0,0,1),origin=vec(x,0,0),active=#shapes,
        hunter={{x,1.5,0,x,.9,0,.27},{x,.25,0,x,.6,0,.27}}}
end
local function obs(f)
    return {target_found=true,quest_id=450,target_unique_index=99,target_profile="rey_dau",target_legendary=2,
        motion_id=225,motion_bank_id=2,action_frame=23,action_name="app.Em0156_00Action.cHookLeftWing",
        body_attack_shapes=f.active,body_attack_set=6,body_attack_at=f.at,body_attack_distance=1.2,body_attack_activation=4,
        drawn=true,weapon_type=0,player_position=f.origin,target_position=vec(0,0,9),distance=9,bearing_deg=0,
        facing_bearing_deg=0,health_ratio=1,stamina_ratio=1,move_action_enabled=true,guard_active=false,
        mounted=false,hunter_action_name="app.PlayerCommonAction.cIdle",aim_distance=5,aim_reachable=true}
end
local function sample(a,b,adjust)
    local o=obs(b)
    if adjust then adjust(o) end
    F.track(a)
    F.track(b,a)
    local hint=V.hint(o,b.at)
    local q=F.predict(b,o,b.at,hint)
    return q,o
end
-- The nearer ball is receding to the left. The second ball hits first.
local a=frame(1,{atk(1,-1.2,0),atk(2,0,4.4)})
local b=frame(1.04,{atk(2,0,3.6),atk(1,-1.6,0)})
local q,o=sample(a,b)
assert(q.tracks==2 and q.complete and q.closest==1 and q.danger_index==2)
assert(q.state=="intercept" and math.abs(q.entry-.1465)<.002)
-- Even a roll has too little physical travel time. Do not claim i-frames.
assert(q.angle==0 and #q.roll.routes==8 and #q.walk.routes==8 and not q.roll.clear)
do
    local lite=obs(b)
    local function evaluate()return F.predict(b,lite,b.at,V.hint(lite,b.at),true) end
    local v=evaluate()
    assert(not v.walk and not v.roll and v.entry==q.entry and v.eta==q.eta)
    assert(not lite.hit_volumes and lite.hurt_pose.hunter[1][8]==1)
    local walk=P.route(v,"walk")
    assert(not v.roll and walk.clear==q.walk.clear and walk.sector==q.walk.sector)
    assert(walk.margin==q.walk.margin and not walk.routes)
    local roll=P.route(v,"roll")
    assert(roll.sector==q.roll.sector and roll.margin==q.roll.margin)
    assert(P.route(v,"roll")==roll)
    local old=evaluate()
    evaluate()
    assert(not F.route(old,"roll"),"a previous observation cannot use a different pose")
    F.reset()
end
assert(P.read(o,1.04)==q and P.read(o,1.13)==nil)
assert(P.choose(o,q,"cIdle",.11,false)=="guard")
assert(P.choose(o,q,"cIdle",.11,true)==nil)
local c=C.new()
local near,eta=c:body_threat(o,1.04)
assert(near and math.abs(eta-.1465)<.003)
local intent,note=c:step(o,1.04)
assert(intent and intent.action=="guard" and o.hit_route=="guard",note)
o.target_unique_index=100
assert(P.read(o,1.04)==nil)
o.target_unique_index=99
-- Contact only with the lower capsule.
local low=frame(2,{atk(1,0,.21,.17,.1)})
local q2=sample(frame(1.96,{atk(1,0,.21,.17,.1)}),low)
assert(q2.overlap and q2.part==2 and q2.entry==0)
low.hunter[2].disabled=true
local q3=sample(frame(1.96,{atk(1,0,.21,.17,.1)}),low)
assert(not q3.overlap and q3.part==1 and not q3.complete)
low.hunter[1].disabled=true
assert(sample(frame(1.96,{atk(1,0,.21,.17,.1)}),low).state=="disabled")
-- Verify the model only authorizes stepping when the trajectory is covered.
local high=frame(3.04,{atk(1,0,0,3.7,.4)})
local hp,ho=sample(frame(3,{atk(1,0,0,3.7,.4)}),high)
assert(hp.state=="separated" and hp.complete and hp.advance_clear and hp.walk.clear)
assert(P.choose(ho,hp,"cIdle",.11,false)=="walk")
local hi,hn=C.new():step(ho,3.04)
assert(hi and hi.action=="strafe" and ho.hit_route=="walk",hn)
high.incomplete=true
local unknown=sample(frame(3,{atk(1,0,0,3.7,.4)}),high)
assert(not unknown.complete and unknown.state=="uncertain" and not unknown.advance_clear)
high.incomplete=false
high.hunter_source="joints"
assert(not sample(frame(3,{atk(1,0,0,3.7,.4)}),high).complete)
high.hunter_source="live"
-- Never mix two same-index activations, assets, resources, shape kinds, addresses or ages.
for k,v in pairs({activation=2,request=4,resource=2,kind=3,address=21,index=2}) do
    local prior=frame(3,{atk(1,0,0,3.7,.4)})
    prior.shapes[1][k]=v
    local mixed=sample(prior,high)
    assert(mixed.tracks==0 and not mixed.complete,k)
end
assert(sample(frame(2.8,{atk(1,0,0,3.7,.4)}),high).tracks==0)
local air=frame(3.04,{atk(1,0,0,3.7,.4)})
local not_known=sample(frame(3,{atk(1,0,0,3.7,.4)}),air,function(o)o.motion_id=999 end)
assert(not not_known.complete)
local before=frame(4,{atk(0,-2.5,0)})
local after=frame(4.05,{atk(0,2.5,0)})
local crossed=sample(before,after)
assert(crossed.swept and crossed.swept.t<0 and not crossed.overlap)
local move,mo=sample(frame(5,{atk(1,1.45,0)},-.2),frame(5.04,{atk(1,1.45,0)}))
assert(move.entry and move.stay>0 and move.continue<0)
assert(move.walk.clear and P.choose(mo,move,"cMove",.11,false)=="walk")
-- The localized field covers the best walking direction, so move elsewhere.
local function adjust(o)
    local angle=math.pi/2+math.pi*move.walk.sector/4
    o.ground_uid=99
    o.ground_events={{x=.35+.30*math.cos(angle),y=0,z=.30*math.sin(angle),radius=.3,at=5.27}}
end
local covered=sample(frame(5,{atk(1,1.45,0)},-.2),frame(5.04,{atk(1,1.45,0)}),adjust)
assert(not covered.walk.clear)
local clone=obs(b)
clone.motion_id,clone.action_frame,clone.action_name=98,6,"app.Em0156_00Action.cBladeSwingFly"
local hint=V.hint(clone,10)
assert(hint.id==99 and hint.request==5 and hint.binding==11 and math.abs(hint.start-10-7/60)<.001)
local tr={call=function(_,k,name)
    assert(k=="getJointByName" and not name:match("^L_"))
    return {call=function(_,call)
        assert(call=="get_WorldMatrix")
        return {[0]=vec(1,0,0),[1]=vec(0,1,0),[2]=vec(0,0,1),[3]=vec(0,0,9)}
    end}
end}
local f={at=10.02,active=0}
V.observe({hint=hint,root=clone.target_position,enemy_transform=tr},f)
assert(#f.shapes==14 and f.shapes[1].index==14 and f.shapes[14].index==27)
clone.action_name="app.Em0156_00Action.cOther"
assert(not V.hint(clone,10))
print("Multi-shape TTC, direction, disabled parts, complete windows, stale inputs, ground hazards and mirrored preview passed")
