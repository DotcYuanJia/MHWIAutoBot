local ReyTarget=require("orange.rey_target")
-- One action may change motion banks and contain more than one attack.
-- Native anticipation markers must not consume the roll for a later shot.
local T={}
-- These are owner-checked, collision-checked shell activations, not
-- terrain coordinates. Never schedule a second roll for 365 -> 367.
local function takeoff(o,m,s,now)
    local i=o.motion_id
    if m~="cToRailgunShortRangeTakeOff" or o.target_profile~="rey_dau"
        or not ReyTarget.assigned(o) or o.target_legendary~=2 or o.motion_bank_id~=2
        or (i~=365 and i~=366 and i~=367 and i~=368) or type(o.action_frame)~="number"
        or o.rail_sensor_error then return end
    local events=o.rail_events or {}
    local w,b=events.warning,events.beam
    local warned=w and w.id==20 and w.collision==-1 and type(w.at)=="number"
        and now>=w.at and now-w.at<=1.05
    local fired=b and b.id==18 and b.collision==13 and type(b.at)=="number"
        and now>=b.at and now-b.at<=.45
    local first=i==365 or i==366
    if not s.near_burst and first and (warned or fired) and o.distance and o.distance<=13
        and o.move_action_enabled==true and not o.mounted then
        s.near_burst=true
    end
    if not s.near_burst then return end
    local age=fired and now-b.at or nil
    -- 0c9c62: every committed late roll at 490.03, 707.17, 1266.89
    -- and 1537.69 lost HP by 365/366 f16-18. Later losses on 367/368
    -- can follow a roll through the initial contact. Never wait until
    -- f19 just because the jaw is off axis. Escape the sphere as well.
    if first and o.action_frame>=4 and o.action_frame<=15 and (o.head_age or 1)<=.14
        and (o.head_axis_along or 0)>=6 and math.abs(o.head_axis_signed or 99)<=2.8 then
        s.direct=true
    end
    local ready=not first or age~=nil or o.action_frame>=(s.direct and 9 or 10)
    local late=not first and o.action_frame>13 or age and age>.30
    return {age=age,source=age and "beam" or "animation",direct=s.direct or false,ready=not not (ready and not late),
        expired=not not late}
end

local function shot(o,m,plan)
    if o.target_profile~="rey_dau" then return end
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not (b and i and type(f)=="number") then return end
    if m=="cRailgunPetitFly" then
        if b==50 and (i==205 or i==206) then
            -- The fitted event at follower f22 creates a warning. The
            -- damaging projectiles are at f75 and f153 of 2/137.
            return 1,75,math.max(0,(plan and plan.transition_frames or 84-f))+75,true
        end
        if b==2 and (i==136 or i==137) then
            local n=f<106 and 1 or 2
            local fire=n==1 and 75 or 153
            return n,fire,fire-f,false
        end
    elseif m=="cRailgunPetitDouble" and b==50 and (i==343 or i==344) then
        local n=f<132 and 1 or 2
        local fire=n==1 and 100 or 177
        return n,fire,fire-f,false
    end
end

function T.read(c,o,now,m,plan)
    if not o.target_found or not o.target_unique_index or not m then
        c.timeline=nil
        return
    end
    local s=c.timeline
    if not s or s.uid~=o.target_unique_index or now<s.at or now-s.at>2 then
        s={uid=o.target_unique_index,action=0,motion=0}
        c.timeline=s
    end
    local same=s.name==m and s.bank==o.motion_bank_id and s.id==o.motion_id
    local restarted=same and s.frame and o.action_frame and o.action_frame+8<s.frame
    if s.name~=m or restarted then
        s.action=s.action+1
        s.phase,s.response,s.near_burst,s.direct=nil,nil,nil,nil
    end
    if not same or restarted then s.motion=s.motion+1 end
    s.name,s.frame,s.bank,s.id,s.at=m,o.action_frame,o.motion_bank_id,o.motion_id,now
    local phase,fire,left,prep=shot(o,m,plan)
    local change=phase and phase~=s.phase
    if change then s.phase,s.response=phase,nil end
    local r={action_id=s.action,motion_id=s.motion,phase=phase,release=fire,remaining=left,
        preparation=prep,changed=change,response=s.response,forecast=plan and plan.event_frames}
    -- Keep the short gap between shots occupied. At 2/136 f104 the
    -- unprotected gap in ab5b83 let Shift turn a roll into cWpDodgeOff
    -- before the second release. The two rolls remain independent.
    if phase==1 and not prep and left and left < -14 then
        r.between=true
        r.next_release=m=="cRailgunPetitFly" and 153 or 177
    end
    r.takeoff=takeoff(o,m,s,now)
    o.threat_timeline=r
    return r
end

function T.respond(c,o,result)
    if not c.timeline or not o.threat_timeline then return end
    c.timeline.response=result
    o.threat_timeline.response=result
end
return T
