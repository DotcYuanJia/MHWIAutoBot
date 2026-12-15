local Attention=require("orange.rey_target")
-- A pre-activation hypothesis only. RCOL endpoints are attached to distinct
-- joints. Never substitute one rigid monster box for a moving wing.
local data=require("orange.rey_hit_model")
local G=require("orange.hit_geometry")
local P={}
local by_id={}
for _,row in ipairs(data.windows) do
    local k=row[1]*1000+row[2]
    by_id[k]=by_id[k] or {}
    table.insert(by_id[k],row)
end
local function call(o,k,...)
    if not o then return nil end
    local ok,v=pcall(o.call,o,k,...)
    if ok then return v end
    return nil
end

function P.rate(o)
    local rate=o.motion_speed
    return rate and rate>=.75 and rate<=1.40 and 60*rate or 60
end

function P.hint(o,now)
    if not (o.target_profile=="rey_dau" and o.target_legendary==2 and Attention.assigned(o)
        and o.target_found and o.target_unique_index and not o.loading and not o.mounted
        and o.motion_id and o.motion_bank_id and o.action_frame and o.distance and o.distance<34) then return end
    local bank,id,f=o.motion_bank_id,o.motion_id,o.action_frame
    if id<0 or id>=1000 or f<0 then return end
    -- 2/95 -> 96, 2/98 -> 99 in the three archived hunts, 28 each.
    -- The first active key of 96/99 is zero. Waiting until then is late.
    local prior
    local action=(o.action_name or ""):match("[%.%+]([%w_]+)$")
    -- 56/56 and 51/53 of the observed 315/316 trees entered 301/302.
    -- Two were staggered. Project only a near, identified tree boundary;
    -- the current heavy leaf is *not* itself the damaging motion.
    if action=="cBladeSlam" and bank==50 and (id==315 or id==316) then
        local n=o.motion_leaf
        if not n or n.bank~=2 or not n.tree_end or n.tree_end<114 or n.tree_end>141
            or not (n.id==295 or n.id==297 or n.id==298 or n.id==300) then return end
        if n.tree_end-f>16 or f>n.tree_end+.4 then return end
        prior,bank,id,f=id,2,id-14,f-n.tree_end
    end
    if bank==2 and (id==95 or id==98) and f<=13.5 and
        (action=="cBladeSwingFly" or action=="cBladeSwing" or action=="cBladeSwingFromGlide") then
        prior,id,f=id,id+1,f-13
    end
    local rows=by_id[bank*1000+id]
    if not rows then return end
    for _,r in ipairs(rows) do
        if f<=r[5]+4 and f>=r[4]-21 then
            local windup=prior==315 or prior==316
            local rate=windup and ((o.enemy_state or {}).angry and 70 or 63) or P.rate(o)
            return {id=id,bank=bank,from=prior,request=r[3],binding=r[6],
                start=now+(r[4]-f)/rate,finish=now+(r[5]-f)/rate,at=now}
        end
    end
end

-- Matrix rows use the same basis as the in-game hunter/camera transforms.
-- Verify the hypothesis against actual transformed shapes once enabled.
local function bound(tr,cache,key,x,y,z,root)
    local m=cache[key]
    if m==nil then
        m=call(call(tr,"getJointByName",key),"get_WorldMatrix") or false
        cache[key]=m
    end
    if not m then return end
    local u,v,w,p=m[0],m[1],m[2],m[3]
    if not (G.valid(p) and G.valid(u) and G.valid(v) and G.valid(w)) then return end
    local q={x=p.x+x*u.x+y*v.x+z*w.x,y=p.y+x*u.y+y*v.y+z*w.y,z=p.z+x*u.z+y*v.z+z*w.z}
    if (q.x-root.x)^2+(q.y-root.y)^2+(q.z-root.z)^2<35^2 then
        local scale=math.sqrt(u.x*u.x+u.y*u.y+u.z*u.z)
        if scale>.45 and scale<2.5 and math.abs(v.x^2+v.y^2+v.z^2-scale^2)<.02
            and math.abs(w.x^2+w.y^2+w.z^2-scale^2)<.02 then return q,scale end
        return q
    end
end
function P.observe(w,f)
    local hint=w.hint
    if not hint or not hint.binding or not w.enemy_transform or not w.root or f.at-hint.at>.095 then return end
    local live=f.active>0
    if live and (w.checked==f.activation or f.request~=hint.request) then return end
    if not live and (hint.start<f.at-.045 or hint.start>f.at+.34) then return end
    local cache,points={},{}
    local scales=0
    local expected=data.bindings[hint.binding]
    local lookup={}
    for _,r in ipairs(expected) do
        local a,scale=bound(w.enemy_transform,cache,r[3],r[4],r[5],r[6],w.root)
        local b=bound(w.enemy_transform,cache,r[7],r[8],r[9],r[10],w.root)
        local factor=w.radius_scale or scale or 1
        local s=G.capsule(a,b,r[2]*factor)
        if s then
            scales=scales+factor
            s.base_radius=r[2]
            s.index,s.request,s.kind,s.resource,s.activation=r[1],hint.request,3,-1,-1
            s.key="p/"..hint.id.."/"..r[1]
            points[#points+1],lookup[r[1]]=s,s
        end
    end
    local diag={id=hint.id,from=hint.from,set=hint.request,expected=#expected,read=#points,start=hint.start}
    if #points>0 then diag.applied_scale=scales/#points end
    if live then
        local n,worst,sum,scale,lo,hi=0,0,0,0,100,0
        for _,s in ipairs(f.shapes) do
            local b=lookup[s.index]
            if b and s.request==hint.request then
                n=n+1
                local err=0
                for k=1,4,3 do
                    err=math.max(err,math.sqrt((s[k]-b[k])^2+(s[k+1]-b[k+1])^2+(s[k+2]-b[k+2])^2))
                end
                local ratio=s[7]/b.base_radius
                sum,worst,scale=sum+err,math.max(worst,err),scale+ratio
                lo,hi=math.min(lo,ratio),math.max(hi,ratio)
            end
        end
        if n>0 then diag.matches,diag.mean_error,diag.max_error,diag.radius_scale=n,sum/n,worst,scale/n end
        -- 95fea6: 2/225, 2/27 and 2/128 agree on 1.15x. Measure this
        -- hunter assignment separately, never hard-code a monster's size.
        if n>=2 and worst<.08 and hi-lo<.01 and lo>.45 and hi<2.5 then w.radius_scale=scale/n end
        w.checked,w.comparison=f.activation,diag
    else
        f.preview=diag
        if #points>0 then f.shapes=points end
    end
end
return P
