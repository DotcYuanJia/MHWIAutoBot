-- Track body attacks only. A request is observed at ColliderSwitcher.activateAttack;
-- the corresponding shapes are read after physics has updated their transforms.
local Threats = {}
local watch, installed, install_error
local LEASE, RECENT, MAX_PAIRS = 0.35, 0.18, 24

local function call(object, name, ...)
    if type(object) ~= "userdata" and type(object) ~= "table" then return nil end
    local ok, value = pcall(object.call, object, name, ...)
    if ok then return value end
end

local function distance(p, a, b, radius, kind, cylinder)
    if not a or not b or type(radius) ~= "number" or radius < 0 then return end
    local dx, dy, dz = b.x-a.x, b.y-a.y, b.z-a.z
    local px, py, pz = p.x-a.x, p.y+1-a.y, p.z-a.z
    local len = dx*dx + dy*dy + dz*dz
    local projection = len > 0 and (px*dx + py*dy + pz*dz)/len or 0
    local u = math.min(1, math.max(0,projection))
    local x, y, z = px-u*dx, py-u*dy, pz-u*dz
    local length = math.sqrt(x*x+y*y+z*z)
    local clearance = math.max(0,length-radius)
    -- A penetrating shape has no unique closest outside contact, and the
    -- bounding capsule's end caps are not the cylinder's physical surface.
    if clearance<=0.05 or (cylinder and (len<0.001 or projection<=0 or projection>=1)) then return clearance,kind end
    return clearance,kind,-x*clearance/length,-z*clearance/length
end

local function shape_distance(shape, p)
    if not shape then return end
    local name = shape:get_type_definition():get_full_name()
    if name == "via.physics.SphereShape" or name == "via.physics.ContinuousSphereShape" then
        local sphere = name == "via.physics.SphereShape" and shape or call(shape, "get_Sphere")
        local center = call(sphere, "get_Center")
        return distance(p, center, center, call(sphere, "get_Radius"),name)
    end
    if name == "via.physics.ContinuousCapsuleShape" then
        local capsule = call(shape, "get_Capsule")
        return distance(p, call(capsule, "get_StartPosition"), call(capsule, "get_EndPosition"),
                        call(capsule, "get_Radius"),name)
    end
    if name == "via.physics.CapsuleShape" or name == "via.physics.CylinderShape" then
        -- A cylinder uses its bounding capsule at the end caps.
        return distance(p, call(shape, "get_PosA"), call(shape, "get_PosB"),
                        call(shape, "get_Radius"),name,name=="via.physics.CylinderShape")
    end
    if name == "via.physics.BoxShape" then
        local m, e = call(shape, "get_Coord"), call(shape, "get_Extent")
        if not m or not e then return end
        local x, y, z = p.x-m[3].x, p.y+1-m[3].y, p.z-m[3].z
        local function outside(i, extent)
            local axis = m[i]
            local v=x*axis.x+y*axis.y+z*axis.z
            return v-math.max(-extent,math.min(extent,v))
        end
        local a, b, c = outside(0,e.x), outside(1,e.y), outside(2,e.z)
        local d=math.sqrt(a*a+b*b+c*c)
        if d<=0.05 then return d,name end
        local function dot(u,v)return u.x*v.x+u.y*v.y+u.z*v.z end
        for i=0,2 do
            if math.abs(dot(m[i],m[i])-1)>0.02 then return d,name end
            for j=i+1,2 do if math.abs(dot(m[i],m[j]))>0.02 then return d,name end end
        end
        return d,name,-(a*m[0].x+b*m[1].x+c*m[2].x),-(a*m[0].z+b*m[1].z+c*m[2].z)
    end
    return nil, name
end

local function activated(args)
    local w = watch
    if not w or sdk.to_int64(args[2]) ~= w.switcher then return end
    local now = os.clock()
    if now > w.until_time then return end
    local res = sdk.to_int64(args[4]) & 0xffffffff
    local req = sdk.to_int64(args[5]) & 0xffffffff
    local key = (res << 32) | req
    local pair = w.pairs[key]
    if (sdk.to_int64(args[3]) & 1) == 0 then
        -- Finish the final physics read before retiring the pair.
        if pair then pair.off = true end
        return
    end
    w.events, w.last_resource, w.last_request = w.events + 1, res, req
    if not pair and w.size >= MAX_PAIRS then w.dropped = w.dropped+1; return end
    local sw = sdk.to_managed_object(args[2])
    local rsc = call(sw,"get_RequestSetCollider") or sw:get_field("_RequestSetCollider")
    if not rsc then w.event_error = "request_set_collider_unavailable"; return end
    if not pair then
        pair = {resource=res, request=req}
        w.pairs[key], w.size = pair, w.size+1
    end
    pair.rsc, pair.at, pair.off, pair.seen_on = rsc, now, false, false
end

local function inspect_pair(pair, w, frame)
    local n = call(pair.rsc, "getNumCollidables", pair.resource, pair.request)
    if type(n) ~= "number" or n<0 or n>64 then frame.incomplete=true; return end
    local live = false
    for i=0,n-1 do
        local col = call(pair.rsc,"getCollidable",pair.resource,pair.request,i)
        local enabled = call(col,"get_Enabled")
        frame.candidates = frame.candidates+1
        if type(enabled) ~= "boolean" then
            frame.incomplete=true
        else
            frame.readable = frame.readable+1
            if enabled then
                live, pair.seen_on = true, true
                frame.active = frame.active+1
                local ok,d,kind,dx,dz = pcall(shape_distance,call(col,"get_TransformedShape"),frame.origin or w.position)
                local angle
                if ok and frame.forward and dx and dz and dx*dx+dz*dz>=0.01 then
                    local f=frame.forward
                    angle=math.deg(math.atan(f.x*dz-f.z*dx,f.x*dx+f.z*dz))
                end
                if not ok or not d then frame.unknown_geometry=true end
                if ok and d and frame.distance and math.abs(d-frame.distance)<=0.05 then
                    if not angle or not frame.angle or math.abs((angle-frame.angle+180)%360-180)>15 then frame.ambiguous=true end
                elseif ok and d and (not frame.distance or d<frame.distance-0.05) then frame.ambiguous=false end
                if ok and d and (not frame.distance or d<frame.distance) then
                    frame.distance,frame.shape,frame.resource,frame.request=d,kind,pair.resource,pair.request
                    frame.angle=angle
                end
            end
        end
    end
    return live
end

local function physics()
    local w = watch
    if not w then return end
    local now = os.clock()
    if now>w.until_time then watch=nil; return end
    local frame = {at=now, active=0, candidates=0, readable=0}
    if w.size>0 and w.hunter_transform then
        -- One read for all pending shapes, after physics, independent of
        -- camera motion. Matrix origin and +Z are from the same hunter pose.
        local matrix=call(w.hunter_transform,"get_WorldMatrix")
        if matrix then
            local f,p=matrix[2],matrix[3]
            if p and f and f.x*f.x+f.z*f.z>=0.001 then frame.origin,frame.forward=p,f end
        end
    end
    for key,pair in pairs(w.pairs) do
        local live=inspect_pair(pair,w,frame)
        if not live and (pair.off or pair.seen_on or now-pair.at>2) then
            w.pairs[key],w.size=nil,w.size-1
        end
    end
    if frame.active>0 then
        w.active_frames=w.active_frames+1
        w.recent=frame
    end
    w.frame=frame
end

local function install()
    local t=sdk.find_type_definition("app.ColliderSwitcher")
    local signature="activateAttack(System.Boolean, System.UInt32, System.UInt32, " ..
        "System.Nullable`1<System.Boolean>, app.Hit.HIT_ID_GROUP, System.Nullable`1<System.Single>, System.Nullable`1<System.Single>)"
    local method=t and t:get_method(signature)
    if not method then return false,"activation_overload_unavailable" end
    -- The observer never changes arguments or skips the original. Match the
    -- exact overload used by kmy0/MHWildsHitboxViewer (5d427ce).
    sdk.hook(method,function(args)
        if watch then
            local ok,err=pcall(activated,args)
            if not ok and watch then watch.event_error=tostring(err) end
        end
    end,function(retval)return retval end)
    re.on_application_entry("EndPhysics",function()
        local ok,err=pcall(physics)
        if not ok and watch then watch.frame=nil; watch.physics_error=tostring(err) end
    end)
    return true
end

function Threats.sample(enemy, obs, now, hunter_transform)
    if installed==nil then
        local ok,result,detail=pcall(install)
        installed=ok and result==true
        if not installed then install_error=ok and detail or tostring(result) end
    end
    if not installed then obs.body_attack_diag={state=install_error}; return end
    if not obs.target_object_address or not obs.player_position then watch=nil; return end
    local sw=call(enemy,"get_ColSwitcherComponent")
    local owner=call(call(sw,"get_HitController"),"get_Owner")
    if not owner or tostring(owner:get_address())~=obs.target_object_address then
        watch=nil
        obs.body_attack_diag={state="owner_unmatched"}
        return
    end
    local addr=sw:get_address()
    if not watch or watch.owner~=obs.target_object_address or watch.switcher~=addr or now>watch.until_time then
        watch={owner=obs.target_object_address,switcher=addr,pairs={},size=0,events=0,active_frames=0,dropped=0}
    end
    local w=watch
    w.hunter_transform=hunter_transform
    w.position,w.until_time=obs.player_position,now+LEASE
    local f=w.frame
    local diag={events=w.events,tracked=w.size,active_frames=w.active_frames,last_resource=w.last_resource,
                last_request=w.last_request,dropped=w.dropped,error=w.physics_error or w.event_error}
    obs.body_attack_diag=diag
    if not f or now-f.at>RECENT then diag.state="waiting_for_physics"; return end
    diag.candidates,diag.readable=f.candidates,f.readable
    if f.active>0 or (f.readable>0 and not f.incomplete) then
        obs.body_attack_shapes=f.active
        obs.body_attack_distance,obs.body_attack_shape=f.distance,f.shape
        obs.body_attack_resource,obs.body_attack_set=f.resource,f.request
        if f.angle and f.active>0 and not f.ambiguous and not f.incomplete and not f.unknown_geometry and now-f.at<=0.075 then
            obs.body_attack_facing_deg,obs.body_attack_facing_age=f.angle,now-f.at
        end
        diag.state=f.active>0 and "enabled" or "disabled"
    elseif w.events==0 then diag.state="no_activation"
    elseif f.incomplete then diag.state="collidable_state_unreadable"
    elseif w.size>0 then diag.state="request_without_shapes"
    else diag.state="no_current_request" end
    -- A shape can live for a single physics tick between two controller
    -- samples. Preserve a short, age-labelled observation for offline timing;
    -- this is deliberately separate from the live defense fields above.
    local recent=w.recent
    if recent and now-recent.at<=RECENT then
        diag.recent_age,diag.recent_distance=now-recent.at,recent.distance
    end
end

return Threats
