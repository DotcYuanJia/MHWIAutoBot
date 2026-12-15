local Attention=require("orange.rey_target")
-- Delayed electric fields have their own clock. Their owner may have
-- changed action before a pulse. A submitted R is not proof of a guard.
local S={}
-- Previous full traces stored these two values only in ground_diag.
local function sensor(o) return o.ground_status or o.ground_diag end
local Discharge=require("orange.discharge")
local sweeps={cSlashLeftDouble=86,cSlashRightDouble=87,cToSlashLeftDoubleSecond=87,cToSlashRightDoubleSecond=86}
local wing={cBladeSwing=true,cBladeSwingFly=true,cBladeSwingFromGlide=true}
local glide={cBladeGlideFromGlide=true,cBladeGlideFromGlideToGround=true,
    cBladeGlideToGround=true,cToBladeGlideFromGroundToGroundAttack=true}
local paths={[26]={11,22,33,42},[27]={15,30,45,59},[28]={16,26,42,47},[29]={16,26,42,47}}
local function keys(m,i)
    if sweeps[m] and sweeps[m]==i then return {108,117,130,140},12 end
    if (i==96 or i==99) and wing[m] then return {16,40},11 end
    if (i==128 or i==129) and m=="cTurningBite" then return {27},10 end
    if (i==256 or i==257) and m=="cTailSlam" then return {68,77},11 end
    if (i==301 or i==302) and (m=="cBladeSlam" or m=="cBladeSlamTired") then
        return {17,36,50},9
    end
    if glide[m] and paths[i] then return paths[i],8 end
end
local function horiz(a,b)
    return math.sqrt((a.x-b.x)^2+(a.z-b.z)^2)
end
local function point(p)
    return p and type(p.x)=="number" and type(p.z)=="number"
end

function S.observe(c,o,now,m,h)
    o.storm,o.storm_result=nil,nil
    if not o.target_found or not o.target_unique_index or o.target_profile~="rey_dau"
        or not Attention.assigned(o) or o.target_legendary~=2 or not point(o.player_position)
        or o.weapon_type~=0 or o.loading or o.mounted or (o.health_ratio or 0)<=0 then
        c.storm=nil
        return
    end
    local s=c.storm
    if not s or s.uid~=o.target_unique_index or now<s.at or now-s.at>.45 then
        s={uid=o.target_unique_index,pulses={}}
        c.storm=s
    end
    s.at=now
    if c.offset_probe and not c.offset_probe.ok and h and
        (h=="cParrySlash" or h=="cParrySlashForward" or h:match("^cParrySlashHit")) then
        s.offset=now
    end
    local p=o.player_position
    local id,f=o.motion_id,o.action_frame
    local k,reach=keys(m,id)
    local continuous=s.id==id and s.move==m and s.bank==o.motion_bank_id and f and s.frame and f+3>=s.frame
    if not continuous then s.created={} end
    if o.motion_bank_id==2 and f and k then
        for _,emit in ipairs(k) do
            if not s.created[emit] and f>=emit and f-emit<=10 then
                s.created[emit]=true
                if o.distance and o.distance<=reach and ((o.body_attack_distance or 0)<=5.2 or o.distance<7) then
                    s.pulses[#s.pulses+1]={source=m,id=id,frame=emit,at=now+1-(f-emit)/60,
                        x=p.x,z=p.z,y=p.y}
                end
            end
        end
    end
    s.move,s.id,s.frame,s.bank=m,id,f,o.motion_bank_id
    local pending=s.pending
    if pending then
        if o.guard_active then pending.raised=pending.raised or now end
        if (h=="cGuardReaction_Tech" or h=="cGuardReaction_TechMiddle") and o.just_guard_action then pending.tech=now
        elseif h and h:match("^cGuardReaction") then pending.guard=now end
        if o.damage_action or o.prone or now>=pending.last+.18 or pending.tech then
            local result=pending.tech and "perfect" or pending.guard and "guarded" or
                (o.damage_action or o.prone) and "interrupted" or pending.raised and "stance_only" or "unconfirmed"
            o.storm_result={result=result,origin=pending.origin,request=pending.request,at=pending.at,
                guard_delay=pending.raised and pending.raised-pending.request,after_offset=pending.after_offset,
                from=pending.from,source=pending.source}
            s.pending=nil
        end
    end
    local first,last
    local function include(event)
        if event.at<now-.08 or event.at>now+1.13 then return end
        if not first or event.at<first.at then first=event end
        last=math.max(last or event.at,event.at)
    end
    -- Use matching measured points instead of a proximity fallback.
    local fields=o.ground_uid==s.uid and not o.ground_sensor_error and o.ground_events or {}
    local status=sensor(o)
    local pose=Discharge.pose(o,now)
    for _,e in ipairs(fields) do
        local gap=pose and Discharge.gap(pose,e,0)
        local drift=pose and Discharge.gap(pose,e,math.max(0,math.min(.23,e.at-pose.at)))
        -- e67c96 L1789..1793. A turn briefly arrested the velocity
        -- sample. The same measured warning was still beside the leg.
        -- Keep a reserved guard only for this point, not another pulse.
        local old=s.reserve
        local bound=old and pose and now>=old.sample and now-old.sample<=.17 and e.at-now>=-.025
            and math.abs(old.at-e.at)<.065 and (old.id==e.id or old.child==e.id)
            and (old.x-e.x)^2+(old.z-e.z)^2<.35^2 and gap<.75 and drift<=gap+.05
        if bound or (pose and math.min(gap,drift)<.30)
            or (not pose and p.y and math.abs(e.y-p.y)<=e.radius+(e.uncertain_y and 12 or 1.4) and horiz(p,e)<=e.radius+.65) then
            include({at=e.at,origin=m,source="point",id=e.id,radius=e.radius,gap=gap,drift=drift,
                     x=e.x,z=e.z,child=e.child,reserved=bound or nil})
        end
    end
    for i=#s.pulses,1,-1 do
        local q=s.pulses[i]
        if q.at<now-.09 then
            table.remove(s.pulses,i)
        elseif horiz(q,p)<4.25 and (not q.y or not p.y or math.abs(q.y-p.y)<3.5) then
            local seen=0
            for _,e in ipairs(fields) do if math.abs(e.at-q.at)<.13 then seen=seen+1 end end
            if seen==0 and not (status and status.last_ready
                and now>=status.last_ready and now-status.last_ready<=1.40) then
                include({at=q.at,origin=q.source,source="timing",id=q.id,frame=q.frame})
            end
        end
    end
    if not first then return end
    o.storm={source=first.source,origin=first.origin,id=first.id,frame=first.frame,at=first.at,
        lead=first.at-now,last=math.min(last,first.at+.56),after_offset=s.offset and now-s.offset<1.55 or false,
        gap=first.gap,drift=first.drift,reserved=first.reserved,x=first.x,z=first.z,child=first.child}
end

local neutral={cIdle=true,cIdleTurn=true,cMove=true,cMoveStop=true,cRun=true,cDash=true,
    cDashStop=true,cRunStop=true,cWalk=true,cAimIdle=true,cAimWalk=true,cDodgeToRun=true,cDodgeToDash=true}
local function guard_time(o,h,base)
    if o.guard_active then return 0 end
    if base then return base end
    if o.move_action_enabled~=false and neutral[h] then return o.drawn and .09 or .13 end
    if h=="cGuardEnd" and o.cancel_pre_guard and (o.hunter_action_frame or 0)>=15 then return .10 end
end

function S.guard(c,o,now,h,delay,blocked)
    local s,q=c.storm,o.storm
    if not s or blocked or o.damage_action or o.prone or (o.stamina_ratio or 0)<.22 then return end
    if s.cover and now<s.cover then
        if now-s.sent<.19 or o.guard_active or (h or ""):match("^cGuard") then
            return nil,"hold guard through the discharge"
        end
        s.cover=nil
    end
    if not q then return end
    local status=sensor(o)
    if q.source=="timing" and status and status.spawn and not q.after_offset then return end
    if q.source=="point" and o.ground_escape and o.ground_escape.clear and q.lead>.24 and not q.after_offset then return end
    local start=guard_time(o,h,delay)
    if not start or (o.drawn==false and math.abs(o.facing_bearing_deg or 180)>75 and not q.after_offset) then return end
    if q.lead<-.02 or q.lead>start+(o.guard_active and .54 or .31) then return end
    local padding=q.reserved and .123 or .075
    if q.lead>start+padding then
        -- Avoid turning a held guard into a permanent block. Reset only
        -- when no physical body is nearby and the end animation fits.
        if o.guard_active and h=="cGuard" and q.lead>.28 and not s.released then
            s.released=true
            c.guard_until=nil
            return c:emit(now,.06,"release","reset guard before delayed current")
        end
        if not o.guard_active and q.lead<=start+.23 and (o.drawn or q.source=="point") then
            if q.source=="point" and q.x and q.z and not q.reserved then
                s.reserve={at=q.at,sample=now,x=q.x,z=q.z,id=q.id,child=q.child}
            end
            return nil,"reserve precise guard for discharge"
        end
        return
    end
    if q.lead+.055<start or s.request_at and math.abs(s.request_at-q.at)<.14 then return end
    local hold=math.max(.32,q.last-now+.24)
    s.request_at,s.cover,s.sent,s.released,s.reserve=q.at,now+hold,now,nil,nil
    s.pending={at=q.at,last=q.last,request=now,origin=q.origin,source=q.source,from=h,
        after_offset=q.after_offset}
    c.guard_until,c.next_evade=s.cover,now+.23
    c.charge_until=nil
    q.guard_delay,q.hold=start,hold
    return c:emit(now,.10,"guard",q.after_offset and "guard discharge after offset" or
        "time guard against ground current",{duration=hold+.045,storm_guard=true})
end
return S
