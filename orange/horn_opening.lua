-- Temporary horn openings have their own lifetime. A generic melee
-- reach test is not a routing decision for a time-limited focus strike.
local Target=require("orange.rey_target")
local Finish=require("orange.finishers")
local Reach=require("orange.reachability")
local Ground=require("orange.discharge")
local Items=require("orange.policy.items")
local Hunter=require("orange.policy.hunter")
local H={}
local abs,max,min=math.abs,math.max,math.min
local function angle(x)return (x+180)%360-180 end
local function cap(v,n)return max(-n,min(n,v)) end
local mobile={cRun=true,cDash=true,cWalk=true,cIdle=true,cIdleTurn=true,cMove=true,
    cAimIdle=true,cAimWalk=true,cAimWalkStop=true,cMoveStop=true,cDashStop=true,cRunStop=true,
    cWalkStop=true,cAttackToWalk=true,cAttackToWalkLater=true,cGuardEnd=true,
    cDodgeToDash=true,cDodgeToRun=true,cDashTurn=true,cRunTurn=true,cWpMoveOff=true}
local before={cWpMoveOn=true,cIdleToCharge=true,cVerticalSlash=true,cStrongVerticalSlash=true,
    cTackle=true,cAttackToWalk=true,cAttackToWalkLater=true,cSpiritVerticalSlash2=true}
-- Latest observed active frames, not the end of the recoil animation.
-- The first value names the family, the second is time left in frames.
local function clock(o,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not i or not f then return end
    if m=="cToRailgunAttack" then
        if b==50 and i>=163 and i<=166 and f>=148 then return "ground",476-f,f>=215 end
        if b==2 and (i==46 or i==47) then return "ground",43-f,false end
    elseif m=="cToRailgunFly" and b==2 then
        if i==60 then return "air",260-f,true end
        if i==64 or i==65 then return "air",239-f,f<=55 end
    elseif m=="cToRailgunBackStepAttack" then
        if b==50 and i>=274 and i<=277 and f>=115 then return "backstep",377-f,true end
        if b==2 and (i==244 or i==245 or i==246 or i==247) then return "backstep",237-f,true end
        if b==2 and (i==248 or i==249) then return "backstep",209-f,f<=26 end
    end
end
local function live_point(o)
    if o.aim_candidate_uid~=o.target_unique_index then return end
    for _,p in ipairs(o.aim_candidates or {}) do
        if p.kind=="active_head" and p.distance and p.distance>.1 and p.bearing_deg and p.height
            and p.age and p.age>=0 and p.age<=.18 then return p end
    end
end

-- Estimate travel before spending an input on the nearest wing. A
-- prediction can only steer to Head. RB requires a fresh active point.
function H.select(c,o,t,m,h,part,choice)
    o.horn_window=nil
    if not h or not m or c.config.input_backend~="gamepad" or o.quest_asset_id~="650002"
        or o.target_id~=23 or o.target_legendary~=2 or not Target.assigned(o) or not o.target_found
        or not o.in_combat or o.weapon_type~=0 or o.mounted~=false or not o.rey_tempo
        or not o.bearing_deg or not o.facing_bearing_deg or o.slinger_aim_active
        or o.damage_action or o.prone or o.sleep_active or o.wakeup or h:find("^cPenetrateSlash") then return part end
    local family,frames,pre=clock(o,m)
    if not family or frames< -12 then return part end
    local a=live_point(o)
    if not a and (not pre or o.action_frame>300 or not o.head_bearing_deg or not o.head_height
        or not o.head_distance or (o.head_age or 1)>.18) then return part end
    local point=a or {kind="head",age=o.head_age,height=o.head_height,
        bearing_deg=o.head_bearing_deg,distance=o.head_distance}
    local r=Reach.check(o,point,h,frames,c.stroke_hit)
    if not r then return part end
    local left=max(0,frames)/max(45,min(90,o.rey_tempo.rate or 65))
    local horizontal=math.sqrt(max(0,r.distance*r.distance-r.height*r.height))
    local lead=max(0,horizontal-4.9)
    local travel=not o.drawn and lead/6.45 or min(lead/2.7,.58+lead/6.45)
    local estimated=travel+(o.drawn and lead<3 and 1.11 or 2.06)
    local v={family=family,live=a~=nil,age=point.age,left=left,kind=r.kind,index=r.index,
        d=r.distance,flat=horizontal,yaw=r.bearing_deg,rel=r.relative,height=r.height,
        reachable=r.reachable,eta=estimated,prior=part and part.kind}
    o.horn_window=v
    -- Range is measured on the current slope. In 8fa389 the live horn
    -- was 4 m lower at 14 m range. Losing the approach for one sample
    -- handed control to the old lateral dodge after the shot was over.
    -- This only steers. The actual cut still requires the normal height.
    local foot,root=o.player_position,o.target_position
    local rise=foot and root and foot.y and root.y and root.y-foot.y
    local slope=rise and horizontal>6 and left>travel+.40 and o.target_airborne~=true
        and abs(rise)<=horizontal*.60 and r.height-rise>=-1.25 and r.height-rise<=4.3
        and (rise< -2 and r.height< -2.5 or rise>1.2 and r.height>5.1)
    if slope then v.slope=rise end
    -- Do not replace an in-range wound for a head over a cliff or for
    -- a burst that will plainly end before a turn and a single step.
    if (r.height< -2.5 or r.height>5.1) and not slope or horizontal>21 or (o.health_ratio or 0)<=0
        or (not a and part and part.kind=="open_wound" and part.reachable)
        or left+.28<travel+.72 and horizontal>5.9 then v.skip="late_or_high";return part end
    if part and part.kind=="open_wound" and part.reachable and not r.reachable
        and left+.14<estimated then v.skip="near_wound";return part end
    v.claim=true
    if choice then
        choice.selected,choice.index,choice.ready=r.kind,r.index,r.reachable
        choice.relative,choice.distance,choice.bearing=r.relative,r.distance,r.bearing_deg
        choice.route,choice.horn=r.route,true
        choice.changed=choice.original~=r.kind or choice.original_index~=r.index
        choice.applied=choice.changed
    end
    return r
end

local function order(c,o,t,what,a,i,why)
    local v=o.horn_window
    v.choice=what
    i.horn_route=true
    if o.offense then o.offense.goal=what;o.offense.part=v.kind end
    return c:emit(t,a,i.action,why,i)
end

function H.step(c,o,t,d)
    local v,h=o.horn_window,c.hunter_move
    if not v or not v.claim or not h or c.offset_cast or c.tackle_setup or c.block_carry
        or d.ground or d.spark or d.body_eta or d.nearby_shape or d.close_beam or d.fireball
        or o.ground_escape or o.storm or o.rail_escape or o.beam_risk or o.gs_sensor_error
        or o.body_attack_read_error or o.ground_sensor_error or o.guard_active or Items.busy(o)
        or (o.body_attack_shapes or 0)>0 or (o.hit_forecast and (o.hit_forecast.entry or o.hit_forecast.eta))
        or d.timed_shot and d.shot and d.shot.window and o.action_frame<=d.shot.window[2]+8
        or c.finisher and c.finisher.kind=="pierce" and not c.finisher.started and t<c.finisher.expires
        or o.enemy_intent and o.enemy_intent.change_requested then return end
    if o.beam_events then
        for _,b in ipairs(o.beam_events) do
            if not b.at or t-b.at<(b.stage=="warning" and .72 or .4) then return end
        end
    end
    local yaw,rel=v.yaw,v.rel
    local level=v.height>=-1.25 and v.height<=3.70
    local ready=level and v.flat<=5.22 and abs(yaw)<=25 and abs(rel)<=39
    local facing={kind=v.kind,d=v.d,rel=rel,height=v.height,yaw=yaw,weak=v.live,anchored=true}
    o.horn_line=facing
    if c.charge_until then
        -- Sky.drive otherwise holds through f105, which delayed an
        -- aligned 213->focus until the final active frame in 41c2f8.
        if v.live and Hunter.charging[h] and v.flat<7.6 and abs(yaw)<63
            and (h=="cCharge" or h=="cStrongCharge") and not o.ground_events then
            c.charge_until,c.charge_action,c.ordinary_charge,c.instinct_run=nil,nil,nil,nil
            if c.sky then c.sky.attempt=t end
            return order(c,o,t,"release_for_point",.09,{action="release",track_blade=true,
                blade_yaw=cap(yaw*.85,40)},"release early for the exposed horn")
        end
        return
    end
    if v.slope and o.drawn==false and mobile[h] and o.move_action_enabled then
        -- Do not draw at a wing just because the level envelope has
        -- not caught up with the height of the ground under the horn.
        if t<(c.horn_next or 0) then return nil,"keep the slope approach toward the head" end
        c.horn_next=t+.062
        return order(c,o,t,"slope",.064,{action="approach",duration=.16,move_yaw=yaw,
            steer_degrees=cap(yaw*.75,27),sprint=(o.stamina_ratio or 0)>.16},
            "follow elevation toward the horn before drawing")
    end
    if o.drawn and v.live and ready and t>=(c.next_focus_strike or 0) then
        local key,note=Finish.trigger(c,o,t,h,"active_head","strike the temporary horn opening",true)
        if key then
            key.horn_route,key.track_blade,key.blade_yaw=true,true,cap(yaw*.74,22)
            c.block_aim_until=t+(key.duration or .13)+.04
            v.choice="pierce"
            return key,note
        end
        if note then return nil,note end
    end
    if o.drawn and before[h] and not mobile[h] then
        local f=o.hunter_action_frame or 0
        if h=="cTackle" and f>76 or h=="cSpiritVerticalSlash2" and f<125 then return end
        if v.live and v.flat<8.5 and not (h=="cVerticalSlash" and f>=60 and v.flat>5.55)
            and not (h=="cStrongVerticalSlash" and f>=80 and v.flat>5.55) then
            if c.last_input=="dodge" and t-(c.last_input_at or 0)<.20 then return end
            if not o.focus_active or abs(yaw)>4 then
                return order(c,o,t,"track",.046,{action="blade_aim",track_blade=true,
                    blade_yaw=cap(yaw*.87,44)},"keep the horn centered through the draw")
            end
            return nil,"preserve the horn transition through the swing"
        end
        return
    end
    -- A primary can still be buffered in 341/346 when move_action
    -- flickers low. Keep the heading instead of buffering Y at a wing.
    local exit=(h=="cAttackToWalk" or h=="cAttackToWalkLater") and v.live
        and (o.hunter_action_frame or 0)>=5 and o.hunter_motion_bank_id==20
    if not mobile[h] or o.move_action_enabled==false and h~="cWpMoveOff" and not exit then return end
    if o.drawn==false and h~="cWpMoveOff" and level and v.flat<=5.65 and abs(yaw)<=32
        and (v.live or v.family=="air" and o.motion_bank_id==2 and o.motion_id~=60
            or v.family=="ground" and o.action_frame>=223 and o.motion_bank_id==50) then
        if c.last_input=="attack" and t-(c.last_input_at or 0)<.32 then return nil,"await the horn draw" end
        if not Ground.commit(o,t,"cut",0) then return end
        if c.sky then c.sky.attempt=t end
        return order(c,o,t,"draw",.17,{action="attack",draw_yaw=yaw,duration=.094},
            "draw directly toward the horn before the wing")
    end
    if not o.drawn and v.flat<2.5 and not v.live then return end
    if not v.live and v.family=="air" and o.motion_id==60 then return end
    if v.flat>4.2 or abs(yaw)>24 or abs(rel)>39 then
        if c.last_input=="attack" and t-(c.last_input_at or 0)<.19 then return nil,"observe horn draw startup" end
        if c.last_input=="dodge" and t-(c.last_input_at or 0)<.17 then return end
        if t<(c.horn_next or 0) then return nil,"continue closing on the horn" end
        c.horn_next=t+.062
        local sprint=(not o.drawn and v.flat>6.15 or o.drawn and v.flat>8.7 and v.left>2.18)
            and (o.stamina_ratio or 1)>.16
        local i={action="approach",duration=.135,move_yaw=yaw,steer_degrees=cap(yaw*.71,30),
            sprint=sprint,face_step=o.drawn and not sprint or nil,stick=v.flat<3.3 and .46 or 1}
        if o.drawn and not sprint and abs(yaw)>38 and v.flat<5.25 then
            i={action="turn",degrees=cap(yaw*.83,42),track_blade=true,blade_yaw=cap(yaw*.86,42)}
        end
        return order(c,o,t,"close",.063,i,"cut toward the exposed head instead of the near wing")
    end
end
return H
