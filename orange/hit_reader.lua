-- Read the current world shape and copy numbers immediately. No transformed
-- shape or joint reference is retained in a physics snapshot.
local G=require("orange.hit_geometry")
local Guard=require("orange.gs_sensor")
local R={}
local function call(obj,name,...)
    if not obj then return nil end
    local ok,v=pcall(obj.call,obj,name,...)
    if ok then return v end
    return nil
end
local function address(obj)
    if not obj or not obj.get_address then return nil end
    return obj:get_address()
end
local identity={[0]={x=1,y=0,z=0},[1]={x=0,y=1,z=0},[2]={x=0,y=0,z=1}}
local function sphere(s)
    local a=call(s,"get_Center")
    return G.capsule(a,a,call(s,"get_Radius"))
end
local function capsule(s)
    return G.capsule(call(s,"get_StartPosition"),call(s,"get_EndPosition"),call(s,"get_Radius"))
end
function R.shape(object)
    if not object then return end
    local name=object:get_type_definition():get_full_name()
    local s,old,kind
    if name=="via.physics.SphereShape" then
        s,kind=sphere(object),1
    elseif name=="via.physics.ContinuousSphereShape" then
        s,old,kind=sphere(call(object,"get_Sphere")),sphere(call(object,"get_PreviousSphere")),2
    elseif name=="via.physics.CapsuleShape" or name=="via.physics.CylinderShape" then
        s=G.capsule(call(object,"get_PosA"),call(object,"get_PosB"),call(object,"get_Radius"))
        kind=name=="via.physics.CapsuleShape" and 3 or 5
    elseif name=="via.physics.ContinuousCapsuleShape" then
        s,old,kind=capsule(call(object,"get_Capsule")),capsule(call(object,"get_PreviousCapsule")),4
    elseif name=="via.physics.BoxShape" then
        local m=call(object,"get_Coord")
        if m then s=G.box(m[3],m,call(object,"get_Extent")) end
        kind=6
    elseif name=="via.physics.AabbShape" then
        local b=call(object,"get_Aabb")
        local lo,hi=call(b,"get_minpos"),call(b,"get_maxpos")
        if G.valid(lo) and G.valid(hi) then
            s=G.box({x=(lo.x+hi.x)/2,y=(lo.y+hi.y)/2,z=(lo.z+hi.z)/2},identity,
                    {x=(hi.x-lo.x)/2,y=(hi.y-lo.y)/2,z=(hi.z-lo.z)/2})
        end
        kind=7
    end
    if s then
        s.name,s.kind,s.old=name,kind,old
        -- A cylinder's enclosing capsule is conservative at both ends.
        s.bound=kind==5
    end
    return s,name
end

-- Preserve the original point distance for old telemetry, replay files
-- and consumers calibrated to that quantity. Never label it as hurtbox gap.
function R.legacy(s,p)
    local h={p.x,p.y+1,p.z,p.x,p.y+1,p.z,0}
    local gap,x,y,z=G.gap(h,s,0,0,0,0)
    if gap<=.05 then return math.max(0,gap) end
    if s.bound then
        local u,v,w=s[4]-s[1],s[5]-s[2],s[6]-s[3]
        local d=(h[1]-s[1])*u+(h[2]-s[2])*v+(h[3]-s[3])*w
        if d<=0 or d>=u*u+v*v+w*w then return gap end
    end
    local k=gap/(gap+s[7])
    return gap,x*k,z*k
end

local function close_to(s,p)
    if not s or s.kind~=3 and s.kind~=4 or s[7]<.12 or s[7]>.60 then return false end
    for k=1,4,3 do
        if (s[k]-p.x)^2+(s[k+1]-p.y)^2+(s[k+2]-p.z)^2>3.5^2 then return false end
    end
    return true
end
function R.bind(w,hunter,now)
    if not hunter then return end
    local id=address(hunter)
    if w.hunter_id==id and w.bound_at and now-w.bound_at<1 then return end
    local go=call(hunter,"get_GameObject")
    local sw=call(hunter,"get_ColSwitcherComponent")
    local rsc=call(sw,"get_RequestSetCollider")
    local via="switcher"
    if not rsc and go and sdk.typeof then
        rsc=call(go,"getComponent(System.Type)",sdk.typeof("via.physics.RequestSetCollider"))
        via="game_object"
    end
    w.rsc,w.hunter_id,w.hunter_owner,w.bound_at=rsc,id,address(go),now
    w.hunter_via,w.damage_resource=via,call(sw,"get_DamageResourceIndex")
end
local function joint(tr,key)
    return call(call(tr,"getJointByName",key),"get_Position")
end

function R.hunter(w,frame)
    -- PRESS_DAMAGE = resource index 0. DamageTop and DamageBottom = 1/2,
    -- not Push (0), LaserGuard or either HealDamage group.
    local a,b
    local p=frame.origin or w.position
    local d={via=w.hunter_via,resource=w.damage_resource}
    local function part(k)
        local col=call(w.rsc,"getCollidableFromIndex",0,k,0)
        if not col then return end
        local flag=call(col,"get_Enabled")
        d[k==1 and "top" or "bottom"]=flag
        if flag~=true then return end
        local s=R.shape(call(col,"get_TransformedShape"))
        if close_to(s,p) then s.address=address(col);return s end
    end
    if w.rsc then a,b=part(1),part(2) end
    local source=a and b and "live" or "joints"
    if not a then
        a=G.capsule(joint(w.hunter_transform,"Neck_1"),joint(w.hunter_transform,"Hip"),.27)
        if a then
            a.kind=3
            if not close_to(a,p) then a=nil end
        end
        if not a then
            a={p.x,p.y+1.50,p.z,p.x,p.y+.91,p.z,.30}
            source="proxy"
        else source="joints" end
    end
    if not b then
        local m=call(call(w.hunter_transform,"getJointByName","root"),"get_WorldMatrix")
        local root,axis=m and m[3],m and m[1]
        if not G.valid(root) or not G.valid(axis) or (root.x-p.x)^2+(root.y-p.y)^2+(root.z-p.z)^2>1.5^2
            or math.abs(axis.x^2+axis.y^2+axis.z^2-1)>.1 then root,axis=p,identity[1] end
        b={root.x+.25*axis.x,root.y+.25*axis.y,root.z+.25*axis.z,
            root.x+.60*axis.x,root.y+.60*axis.y,root.z+.60*axis.z,.27}
        if source~="proxy" then source="joints" end
    end
    -- Keep disabled parts for visualisation only. The predictor may not
    -- use them to declare an overlap or a verified clear path.
    a.disabled,b.disabled=d.top==false,d.bottom==false
    frame.hunter={a,b}
    frame.hunter_source,frame.hunter_diag=source,d
end

-- The damage callback reports contact, not necessarily loss of HP. Compare
-- object identity here and retain only numbers, not pointers, in the log.
function R.contact(w,args)
    local at=os.clock()
    if not w or at>w.until_time or not w.hunter_owner or sdk.to_int64(args[2])~=w.hunter_id then return end
    local hit=sdk.to_managed_object(args[3])
    if address(call(hit,"get_DamageOwner"))~=w.hunter_owner then return end
    local actual=call(hit,"getActualAttackOwner") or call(hit,"get_AttackOwner")
    if not actual or tostring(address(actual))~=w.owner then return end
    local dc,ac=call(hit,"get_DamageCollidable"),call(hit,"get_AttackCollidable")
    local p=call(hit,"get_Position")
    local e={at=at,id=call(hit,"get_HitID")}
    local current=sdk.to_managed_object(args[2])
    if current and type(current)~="number" then
        local ok,state=pcall(Guard.protection,current)
        if ok then e.flags=state end
    end
    if w.rsc and dc then
        for j=1,2 do
            local col=call(w.rsc,"getCollidableFromIndex",0,j,0)
            if col and address(col)==address(dc) then e.part=j;break end
        end
    end
    if G.valid(p) then e.position={p.x,p.y,p.z} end
    local f=w.frame
    if f and at>=f.at and at-f.at<=.12 then
        e.frame_age=at-f.at
        for i,h in ipairs(f.hunter or {}) do
            if h.address and h.address==address(dc) then e.part=i end
        end
        for _,s in ipairs(f.shapes or {}) do
            if s.address and s.address==address(ac) then
                e.resource,e.request,e.index,e.activation=s.resource,s.request,s.index,s.activation
                break
            end
        end
    end
    local function compact(col)
        local s=R.shape(call(col,"get_TransformedShape"))
        if s then return {s[1],s[2],s[3],s[4],s[5],s[6],s[7],s.kind} end
    end
    e.hunter,e.attack=compact(dc),compact(ac)
    w.contacts=(w.contacts or 0)+1
    e.sequence=w.contacts
    w.receipts=w.receipts or {}
    if #w.receipts>=6 then table.remove(w.receipts,1) end
    w.receipts[#w.receipts+1]=e
end
return R
