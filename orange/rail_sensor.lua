local Attention=require("orange.rey_target")
-- Read-only control samples for the assigned Rey Dau. No retained shell
-- or collider objects. The warning, beam and ground child are distinct.
local Rail={}
local Discharge=require("orange.discharge")
local Beam=require("orange.beam_geometry")
local ground
local hashes={
    [2872789760]={kind="warning",id=20,collision=-1},
    [3882583282]={kind="beam",id=18,collision=13},
    [1892637248]={kind="impact",id=19,collision=14},
}
local watch,installed,method_error
local function read(obj,method)
    if not obj then return end
    local ok,v=pcall(obj.call,obj,method)
    if ok then return v end
end
local function vec(v)
    if not v then return end
    local x,y,z=v.x,v.y,v.z
    if type(x)~="number" or type(y)~="number" or type(z)~="number" then return end
    local s=x*x+y*y+z*z
    if s>.0001 and s<1e10 then return {x=x,y=y,z=z} end
end
local function dist(a,b)
    return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2)
end
local function matches(shell,w)
    local owner=read(shell,"get_ShellOwner")
    return owner and tostring(owner:get_address())==w.owner
end
local function capture(w,shell,laser,now,when)
    local hash=read(shell,"get_NameHash")
    if type(hash)~="number" then return end
    local spec=hashes[hash%4294967296]
    if not spec or not (matches(shell,w) or (spec.id==19 and matches(read(shell,"get_ParentShell"),w))) then return end
    local setup=read(shell,"get_Setting")
    local collision=read(setup,"get_AttackCollisionID")
    if collision~=spec.collision then return end
    local e=w.events[spec.kind]
    if not e then
        e={at=now,id=spec.id,collision=collision,first=when}
        w.events[spec.kind]=e
    end
    if e.contact then return end
    if laser then e.laser=true end
    if not e.start and (not e.checked or (when=="post" and not e.rechecked)) then
        local info=read(setup,"get_ShootingInfo") or read(shell,"get_ShootingInfo")
        e.info=info~=nil
        e.start=vec(read(info,"get_StartPos"))
        e.target=vec(read(info,"get_TargetPos"))
        e.ground_hint=vec(read(info,"get_GroundPos"))
        e.checked=true
        if when=="post" then e.rechecked=true end
    end
    if spec.id==19 then
        local tr=read(read(shell,"get_GameObject"),"get_Transform")
        local p=vec(read(tr,"get_Position"))
        if p and dist(p,w.root)<65 then e.child_position=p end
        return
    end
    -- A start transform is at VFX_Breath. Neither it nor TargetPos is
    -- sufficient evidence of a terrain impact. Check the contact flag.
    local col=laser or read(shell,"get__ColHitComponent")
    if read(col,"get_IsContactTerrain")~=true then return end
    e.terrain=true
    local p=vec(read(col,"get_ContactTerrainPos"))
    local n=vec(read(col,"get_ContactTerrainNormal"))
    if not p or not n or n.y<.3 or dist(p,w.root)>65 then return end
    -- A valid game terrain flag, point and surface normal are required
    -- even when the initial shooting info is absent. A fresh jaw may
    -- bound the length, but is never used as a predicted contact point.
    local origin=e.start or (w.head and now>=w.head_at and now-w.head_at<=.15 and w.head)
    if not origin then return end
    local length=dist(p,origin)
    if length<.2 or length>(spec.id==20 and 26 or 61) then return end
    e.contact,e.contact_at,e.stage=p,now,when
    e.bound=e.start and "start" or "jaw"
end

local function inc(w,k)
    w.counts[k]=(w.counts[k] or 0)+1
end
local function notice_position(w,shell,spec,now,stage,col)
    local tr=read(read(shell,"get_GameObject"),"get_Transform")
    local p=vec(read(tr,"get_Position"))
    if p and spec.delay>0 then
        local info=read(read(shell,"get_Setting"),"get_ShootingInfo") or read(shell,"get_ShootingInfo")
        local projected=vec(read(info,"get_GroundPos"))
        local normal=vec(read(info,"get_GroundNormal"))
        if projected and normal and normal.y>=.25 and math.abs(p.y-projected.y)<18
            and (p.x-projected.x)^2+(p.z-projected.z)^2<.36 then
            p,stage=projected,"ground_hint"
        end
    end
    if col and spec.delay==0 then
        local collider=read(col,"get_FirstCollider")
        if read(collider,"get_Enabled")==true then
            local live=read(collider,"get_TransformedShape")
            local center=vec(read(live,"get_Center"))
            local r=read(live,"get_Radius")
            if center and p and dist(center,p)<4 and type(r)=="number" and math.abs(r-spec.radius)<.2 then
                p,stage=center,"sphere"
            end
        end
    end
    if p then
        local result=Discharge.add(w,spec,p,now,stage)
        inc(w,result or "outside")
        if result=="added" then
            w.last={id=spec.id,stage=stage,at=now,x=p.x,y=p.y,z=p.z}
        end
    else inc(w,"no_position") end
end
local function identify(w,shell,stage,args)
    local hash=read(shell,"get_NameHash")
    local spec=type(hash)=="number" and Discharge.types[hash%4294967296]
    if not spec then return end
    inc(w,stage.."_"..spec.id)
    if not (matches(shell,w) or matches(read(shell,"get_ParentShell"),w)) then
        inc(w,"foreign_"..spec.id)
        return
    end
    local id=read(read(shell,"get_Setting"),"get_AttackCollisionID")
    if id==nil and args and read(args,"get_NameHash")==hash then id=read(args,"get_AttackCollisionID") end
    if id~=spec.collision then
        inc(w,"collision_"..spec.id.."_"..tostring(id))
        return
    end
    return spec
end
local function observe(args,laser)
    local w=watch
    local now=os.clock()
    if w and now>w.expires then watch,w=nil,nil end
    if ground and now>ground.expires then ground=nil end
    if not w and (not ground or laser and (not ground.beam_until or now>ground.beam_until)) then return end
    local obj=sdk.to_managed_object(args[laser and 2 or 3])
    if not obj then return end
    local shell=obj
    if laser then shell=read(obj,"get_Shell") end
    if not laser and ground then
        -- In 95fea6, 31/34 HighSparkReady shells already had a name
        -- but no setting before onActivateShell. Recheck after setup.
        if thread and thread.get_hook_storage then
            local entry=thread.get_hook_storage()
            entry.field,entry.projectile=ground,shell
        else
            local spec=identify(ground,shell,"activate")
            if spec then notice_position(ground,shell,spec,now,"activate") end
        end
    end
    if laser and thread and thread.get_hook_storage then
        local storage=thread.get_hook_storage()
        storage.rail,storage.laser=w,obj
    end
    if w and shell then capture(w,shell,laser and obj or nil,now,laser and "pre" or "activation") end
end
local function updated()
    local storage=thread.get_hook_storage()
    if storage.field and storage.field==ground and storage.projectile then
        local spec=identify(ground,storage.projectile,"activate")
        if spec then notice_position(ground,storage.projectile,spec,os.clock(),"activate") end
        if watch then capture(watch,storage.projectile,nil,os.clock(),"post") end
        return
    end
    local w,obj=storage.rail,storage.laser
    if ground and obj then Beam.updated(ground,obj,os.clock()) end
    if not w or w~=watch or not obj then return end
    local now=os.clock()
    if now>w.expires then return end
    w.updates=(w.updates or 0)+1
    local shell=read(obj,"get_Shell")
    if shell then capture(w,shell,obj,now,"post") end
end
local function lookup(t,m)
    local def=sdk.find_type_definition(t)
    return def and def:get_method(m)
end
-- Some children are spawned by the parent shell. Observe their
-- collision setup too. Do not keep a projectile past this callback.
local setup_error,setup_ready,spawn_ready
local function bind_spawn()
    local method=lookup("ace.ShellBase","setup(via.GameObject, ace.cShellSetupArgs)")
    if not method then return end
    sdk.hook(method,function(args)
        if not ground or os.clock()>ground.expires or not thread or not thread.get_hook_storage then return end
        local info=thread.get_hook_storage()
        info.tracker,info.shell,info.setup_args=ground,sdk.to_managed_object(args[2]),sdk.to_managed_object(args[4])
    end,function(retval)
        if not ground or not thread or not thread.get_hook_storage then return retval end
        local info=thread.get_hook_storage()
        if info.tracker==ground and info.shell and os.clock()<=ground.expires then
            local ok,err=pcall(function()
                local spec=identify(ground,info.shell,"spawn",info.setup_args)
                if spec then notice_position(ground,info.shell,spec,os.clock(),"spawn") end
                Beam.spawn(ground,info.shell,info.setup_args,os.clock())
                if watch then capture(watch,info.shell,nil,os.clock(),"post") end
            end)
            if not ok then setup_error=tostring(err) end
        end
        return retval
    end)
    spawn_ready=true
end
local function bind_ground()
    local method=lookup("app.mcShellColHit","setupCollision()")
    if not method then return end
    sdk.hook(method,function(args)
        if not ground or os.clock()>ground.expires or not thread or not thread.get_hook_storage then return end
        local info=thread.get_hook_storage()
        info.field_owner,info.col=ground,sdk.to_managed_object(args[2])
    end,function(retval)
        if not ground or not thread or not thread.get_hook_storage then return retval end
        local info=thread.get_hook_storage()
        if info.field_owner==ground and info.col and os.clock()<=ground.expires then
            local ok,err=pcall(function()
                local s=read(info.col,"get_Shell")
                local spec=s and identify(ground,s,"setup")
                if spec then notice_position(ground,s,spec,os.clock(),"setup",info.col) end
            end)
            if not ok then setup_error=tostring(err) end
        end
        return retval
    end)
    setup_ready=true
    local update=lookup("app.mcShellColHit","updateCollision(System.Single)")
    if not update then return end
    sdk.hook(update,function(args)
        if not ground or not ground.impact_id or os.clock()>ground.impact_until
            or not thread or not thread.get_hook_storage then return end
        local info=thread.get_hook_storage()
        info.impact_watch,info.impact_component=ground,sdk.to_managed_object(args[2])
    end,function(retval)
        if ground and ground.impact_id and thread and thread.get_hook_storage and os.clock()<=ground.impact_until then
            local info=thread.get_hook_storage()
            if info.impact_watch==ground and info.impact_component then
                local ok,err=pcall(Beam.impact_tick,ground,info.impact_component,os.clock())
                if not ok then setup_error=tostring(err) end
            end
        end
        return retval
    end)
end
function Rail.probe()
    return lookup("app.ShellManager","onActivateShell(ace.ShellBase)")~=nil
        and lookup("app.mcShellColHitLaser","updateMain(System.Single)")~=nil
        and lookup("app.mcShellColHit","get_IsContactTerrain")~=nil
        and lookup("app.mcShellColHit","get_ContactTerrainPos")~=nil
end
local function install()
    local function bind(method,laser)
        sdk.hook(method,function(args)
            if not watch and (not ground or laser and not ground.beam_until) then return end
            local ok,err=pcall(observe,args,laser)
            if not ok and watch then watch.error=tostring(err) end
            if not ok and ground then ground.error=tostring(err) end
        end,function(result)
            if (laser and (watch or ground and ground.beam_until) or not laser and ground) and thread and thread.get_hook_storage then
                local ok,err=pcall(updated)
                if not ok and watch then watch.error=tostring(err) end
                if not ok and ground then ground.error=tostring(err) end
            end
            return result
        end)
    end
    assert(Rail.probe(),"rail observation API missing")
    bind(lookup("app.ShellManager","onActivateShell(ace.ShellBase)"),false)
    bind(lookup("app.mcShellColHitLaser","updateMain(System.Single)"),true)
    local ok,err=pcall(bind_ground)
    if not ok then setup_error=tostring(err) end
    ok,err=pcall(bind_spawn)
    if not ok then setup_error=tostring(err) end
    installed=true
end
function Rail.reset() watch,ground=nil,nil end
function Rail.sample(o,now,lean)
    o.ground_status,o.ground_diag=nil,nil
    local move=(o.action_name or ""):match("([%w_]+)$")
    if o.playing~=true or not Attention.assigned(o) or o.target_legendary~=2 or not o.target_found
        or o.target_profile~="rey_dau" or not o.target_unique_index or not o.target_object_address
        or not o.target_position or not o.distance or o.distance>70 then
        Rail.reset()
        return
    end
    if installed==nil then
        installed=false
        local ok,reason=pcall(install)
        if not ok then method_error=tostring(reason) end
    end
    if not installed then o.rail_sensor_error=method_error;return end
    if not ground or ground.uid~=o.target_unique_index or ground.owner~=o.target_object_address
        or now>ground.expires then
        ground={uid=o.target_unique_index,owner=o.target_object_address,points={},counts={}}
    end
    ground.root,ground.expires,ground.player=o.target_position,now+.24,o.player_position
    Discharge.sample(ground,o,now)
    Beam.sample(ground,o,now)
    if ground.last or next(ground.counts) or setup_error then
        -- Always deliver the current sensor state to defense. Only the
        -- large diagnostic payload can be sampled at a lower frequency.
        o.ground_status={spawn=spawn_ready,last_ready=ground.last_ready}
        if not lean or setup_error or ground.error or now>=(ground.diag_after or 0) then
            ground.diag_after=now+1.0
            o.ground_diag={counts=ground.counts,latest=ground.last,setup=setup_ready,spawn=spawn_ready,error=setup_error,
                last_ready=ground.last_ready,child_match=ground.child_match}
        end
    end
    o.ground_sensor_error=ground.error
    if move~="cRailgunShortRange" and move~="cToRailgunShortRangeTakeOff" then
        watch=nil
        return
    end
    if not watch or watch.owner~=o.target_object_address or watch.uid~=o.target_unique_index
        or now>watch.expires or (move=="cRailgunShortRange" and watch.fired) then
        watch={owner=o.target_object_address,uid=o.target_unique_index,events={}}
    end
    watch.root,watch.expires=o.target_position,now+.24
    watch.head,watch.head_at=vec(o.head_position),now-(o.head_age or 1)
    watch.fired=move=="cToRailgunShortRangeTakeOff"
    o.rail_events,o.rail_sensor_error=watch.events,watch.error
    o.rail_post_updates=watch.updates
    local w,b,c=watch.events.warning,watch.events.beam,watch.events.impact
    if b and b.contact and c and c.child_position then
        o.rail_child_error=dist(b.contact,c.child_position)
    end
    if b and b.contact and w and w.contact then o.rail_warning_error=dist(w.contact,b.contact) end
    -- Prefer the beam's observed ground point. The shorter warning
    -- beam is a prediction and may have no terrain contact at all.
    local e=b and b.contact and b or w
    -- 0c9c62: the paired warning at 2/364 f18 preceded the beam by
    -- .89-.91 s. An age of .75 s dropped it on the exact roll tick.
    -- The scoped watch ends on action exit, owner change or an update gap.
    if e and e.contact and now>=e.contact_at and now-e.contact_at<=(e.id==20 and 1.05 or .45) then
        o.rail_point,o.rail_point_source,o.rail_point_age=e.contact,e.id==20 and "warning" or "beam",now-e.contact_at
    end
end
return Rail
