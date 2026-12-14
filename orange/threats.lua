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

local Reader=require("orange.hit_reader")
local Preview=require("orange.hit_preview")
local Forecast=require("orange.hit_forecast")
local MAX_PER_REQUEST,MAX_PER_FRAME=256,384
local feedback_ready,feedback_error

local function activated(args)
    local w = watch
    if not w or sdk.to_int64(args[2]) ~= w.switcher then return end
    local now = os.clock()
    if now > w.until_time then return end
    local res = sdk.to_int64(args[4]) & 0xffffffff
    local req = sdk.to_int64(args[5]) & 0xffffffff
    local key = (res << 32) | req
    w.serial=w.serial+1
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
    pair.activation=w.events
end

local function inspect_pair(pair, w, frame)
    local n = call(pair.rsc, "getNumCollidables", pair.resource, pair.request)
    if type(n)~="number" or n<0 or n>MAX_PER_REQUEST or n%1~=0 or frame.candidates+n>MAX_PER_FRAME then
        frame.incomplete=true
        return
    end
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
                local ok,s,kind=pcall(Reader.shape,call(col,"get_TransformedShape"))
                local d,dx,dz
                if ok and s then
                    s.resource,s.request,s.index,s.activation=pair.resource,pair.request,i,pair.activation
                    s.key=pair.activation*MAX_PER_REQUEST+i
                    if col.get_address then s.address=col:get_address() end
                    frame.shapes[#frame.shapes+1]=s
                    d,dx,dz=Reader.legacy(s,frame.origin or w.position)
                else
                    frame.unknown_kind=ok and kind or tostring(s)
                end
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
                    frame.collider,frame.activation=i,pair.activation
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
    if w.size==0 and not w.hint and not w.fields then
        -- Break motion history across blank physics ticks without
        -- allocating empty shape and lookup tables every render frame.
        local blank=w.blank
        if not blank then
            blank={active=0,candidates=0,readable=0,shapes={},by_key={}}
            w.blank=blank
        end
        blank.at,blank.serial=now,w.serial
        w.frame=blank
        return
    end
    local frame = {at=now,active=0,candidates=0,readable=0,shapes={},serial=w.serial,radius_scale=w.radius_scale}
    if (w.size>0 or w.hint or w.fields) and w.hunter_transform then
        -- One read for all pending shapes, after physics, independent of
        -- camera motion. Matrix origin and +Z are from the same hunter pose.
        local matrix=call(w.hunter_transform,"get_WorldMatrix")
        if matrix then
            local f,p=matrix[2],matrix[3]
            if p and f and f.x*f.x+f.z*f.z>=0.001 then
                frame.origin={x=p.x,y=p.y,z=p.z}
                frame.forward={x=f.x,z=f.z}
            end
        end
    end
    for key,pair in pairs(w.pairs) do
        local live=inspect_pair(pair,w,frame)
        if not live and (pair.off or pair.seen_on or now-pair.at>2) then
            w.pairs[key],w.size=nil,w.size-1
        end
    end
    if w.hint then
        local ok,err=pcall(Preview.observe,w,frame)
        if not ok then w.preview_error=tostring(err) end
    end
    if #frame.shapes>0 or w.fields then
        local ok,err=pcall(Reader.hunter,w,frame)
        if not ok then frame.incomplete=true;w.hunter_error=tostring(err) end
    end
    Forecast.track(frame,w.frame)
    if frame.cross then
        w.last_cross={at=now+frame.cross.t,request=frame.cross.request,index=frame.cross.index,
            part=frame.cross.part,gap=frame.cross.gap,activation=frame.cross.activation}
    end
    if frame.active>0 then
        w.active_frames=w.active_frames+1
        w.recent=frame
    end
    frame.cost_ms=(os.clock()-now)*1000
    w.frame=frame
end

local function feedback()
    local t=sdk.find_type_definition("app.HunterCharacter")
    local m=t and t:get_method("evHit_Damage(app.HitInfo)")
    if not m then return false,"damage_callback_missing" end
    sdk.hook(m,function(args)
        if watch then
            local ok,e=pcall(Reader.contact,watch,args)
            if not ok and watch then watch.feedback_error=tostring(e) end
        end
    end,function(retval)return retval end)
    return true
end

local function install()
    local t=sdk.find_type_definition("app.ColliderSwitcher")
    local signature="activateAttack(System.Boolean, System.UInt32, System.UInt32, " ..
        "System.Nullable`1<System.Boolean>, app.Hit.HIT_ID_GROUP, System.Nullable`1<System.Single>, System.Nullable`1<System.Single>)"
    local method=t and t:get_method(signature)
    if not method then return false,"activation_overload_unavailable" end
    local ok,result,detail=pcall(feedback)
    feedback_ready=ok and result==true
    if not feedback_ready then feedback_error=ok and detail or tostring(result) end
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

function Threats.reset() watch=nil; Forecast.reset() end
function Threats.sample(enemy, obs, now, hunter_transform,hunter,lean)
    Forecast.reset()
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
    if not watch or watch.owner~=obs.target_object_address or watch.switcher~=addr or now>watch.until_time
        or watch.uid~=obs.target_unique_index or watch.quest~=obs.quest_id or now<watch.last_at
        or (hunter and watch.hunter_id and hunter:get_address()~=watch.hunter_id) then
        watch={owner=obs.target_object_address,switcher=addr,pairs={},size=0,events=0,active_frames=0,dropped=0,
            uid=obs.target_unique_index,quest=obs.quest_id,serial=0}
    end
    local w=watch
    w.hunter_transform,w.last_at=hunter_transform,now
    w.position,w.until_time=obs.player_position,now+LEASE
    w.hint,w.root=Preview.hint(obs,now),obs.target_position
    w.fields=(obs.ground_uid==w.uid and obs.ground_events~=nil or obs.rail_events~=nil or obs.beam_uid==w.uid and obs.beam_events~=nil)
        and not obs.mounted and not obs.damage_action
    if w.hint and not w.enemy_transform then w.enemy_transform=call(call(enemy,"get_GameObject"),"get_Transform") end
    Reader.bind(w,hunter,now)
    local f=w.frame
    local diag={events=w.events,tracked=w.size,active_frames=w.active_frames,last_resource=w.last_resource,
                last_request=w.last_request,dropped=w.dropped,error=w.physics_error or w.event_error}
    obs.body_attack_diag=diag
    diag.feedback,diag.feedback_error=feedback_ready,w.feedback_error or feedback_error
    diag.hunter_error,diag.preview_error=w.hunter_error,w.preview_error
    if w.receipts then
        local pending={}
        for _,e in ipairs(w.receipts) do if now-e.at<=.55 then pending[#pending+1]=e end end
        if #pending>0 then obs.body_contacts=pending end
    end
    if w.last_cross and now-w.last_cross.at<=.22 then obs.body_swept=w.last_cross end
    if not f or now-f.at>RECENT then diag.state="waiting_for_physics"; return end
    diag.candidates,diag.readable=f.candidates,f.readable
    if w.fields and f.hunter and f.hunter_source=="live" and now>=f.at and now-f.at<=.08 then
        obs.hurt_pose=Forecast.pose(f)
    end
    if f.active>0 or f.preview then
        local start=os.clock()
        diag.physics_ms,diag.unknown_kind=f.cost_ms,f.unknown_kind
        diag.incomplete=f.incomplete or f.unknown_geometry or nil
        f.serial_changed=f.serial~=w.serial or w.dropped>0 or w.physics_error~=nil or w.event_error~=nil
        if not f.preview or (w.hint and w.hint.id==f.preview.id and w.hint.request==f.preview.set
            and math.abs(w.hint.start-f.preview.start)<.15) then
            local ok,err=pcall(Forecast.predict,f,obs,now,w.hint,lean)
            if not ok then diag.forecast_error=tostring(err);obs.hit_forecast=nil end
        end
        diag.forecast_ms=(os.clock()-start)*1000
        if w.checked==f.activation then diag.binding=w.comparison end
    end
    if f.active>0 or (f.readable>0 and not f.incomplete) then
        obs.body_attack_shapes=f.active
        obs.body_attack_distance,obs.body_attack_shape=f.distance,f.shape
        obs.body_attack_resource,obs.body_attack_set=f.resource,f.request
        obs.body_attack_index,obs.body_attack_activation=f.collider,f.activation
        obs.body_attack_at,obs.body_attack_age=f.at,now-f.at
        obs.body_attack_ambiguous=f.ambiguous or f.incomplete or f.unknown_geometry or false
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
