-- Strike-first policy for short, uncertain openings. Never run a macro:
-- use one input, then re-read the blade, the incoming action and the floor.
local W=require("orange.instinct_windows")
local GS=require("orange.gs_planner")
local Hunter=require("orange.policy.hunter")
local Cost=require("orange.gs_cost")
local Travel=require("orange.approach_cost")
local Ground=require("orange.discharge")
local Life=require("orange.action_lifecycle")
local Offset=require("orange.offset")
local Field=require("orange.field_route")
local Items=require("orange.policy.items")
local F=require("orange.finishers")
local I={}
local abs,min,max=math.abs,math.min,math.max
local function clamp(x,m) return max(-m,min(m,x)) end
local function angle(x) return (x+180)%360-180 end
local free={cIdle=true,cMove=true,cRun=true,cDash=true,cWalk=true,cMoveStop=true,cDashStop=true,
    cRunStop=true,cWalkStop=true,cAimIdle=true,cAimWalk=true,cAimWalkStop=true,cGuardEnd=true,
    cDodgeToRun=true,cDodgeToDash=true,cAttackToWalk=true,cAttackToWalkLater=true}
local exposed={open_wound=true,active_head=true,active_weak_point=true}
local function aim(o,d,w)
    local strike=d.strike
    if not strike or not strike.bearing_deg or not strike.distance or (o.aim_age or 1)>.20
        or o.aim_candidate_uid~=o.target_unique_index then return end
    local yaw=strike.bearing_deg
    local a={part=strike.kind,d=strike.distance,yaw=yaw,ready=strike.reachable,
        rel=strike.relative or angle(o.facing_bearing_deg+yaw-o.bearing_deg)}
    if exposed[a.part] or not o.tail_joints or o.tail_joints.age>.18 or w.phase=="before"
        or (w.zone=="front" and w.kind~="double") or (w.kind~="double" and w.kind~="wing"
        and w.kind~="fly" and w.kind~="land" and w.kind~="tail" and w.kind~="slam") then return a end
    local p,r=o.player_position,o.target_position
    local cam=math.atan(r.z-p.z,r.x-p.x)-math.rad(o.bearing_deg)
    local best=a.d+.018*abs(a.rel)+(a.ready and -1.25 or 0)
    local tail=o.tail_joints
    for j=1,2 do
        local v=tail[j==1 and "base" or "tip"]
        if v and v.y-p.y>=-1.25 and v.y-p.y<=3.7 then
            local dx,dz=v.x-p.x,v.z-p.z
            local dist=math.sqrt(dx*dx+dz*dz)
            local head=angle(math.deg(math.atan(dz,dx)-cam))
            local rel=angle(o.facing_bearing_deg+head-o.bearing_deg)
            local score=dist+.018*abs(rel)+(j==2 and .45 or 0)-(w.kind=="double" and 2.8 or .7)
            if score<best and dist>=.7 and dist<=11 and abs(head)<135
                and (not a.ready or dist<=4.9 or a.part~="head" and w.left>2.0) then
                a={part=j==1 and "Tail2" or "Tail5",d=dist,yaw=head,rel=rel,
                    ready=dist<=(o.drawn and 4.45 or 5.45),tail=true}
                best=score
            end
        end
    end
    return a
end

local function report(o,w,p,act,exit)
    local s={choice=act,exit=exit,phase=w.phase,kind=w.kind,left=w.left,contact=w.contact,
        prediction=w.next,probability=w.prob,n=w.n,zone=w.zone,part=p.part,d=p.d,yaw=p.yaw}
    o.instinct=s
    if o.offense then o.offense.early=true;o.offense.goal=act end
    return s
end

local function clear(o,d,t)
    if d.nearby_shape or d.body_eta and d.body_eta<.38 or d.fireball or o.ground_sensor_error
        or o.body_attack_read_error or o.gs_sensor_error or o.rail_escape or o.storm or o.ground_escape
        or d.ground or o.beam_risk or d.spark and not o.remote_current then return false end
    local q=o.hit_forecast
    if q and (q.entry or q.eta or q.overlap or q.state=="stale") then return false end
    if (o.body_attack_shapes or 0)>0 then
        return q and q.source=="active" and q.uid==o.target_unique_index and q.at and t-q.at<=.07
            and q.complete and q.tracks==q.total and (q.pairs==0 and (q.gap or 0)>3
                or (q.lower or 0)>1.3 and (q.gap or 0)>2.8)
    end
    return true
end

local function turn(c,o,t,w,p)
    report(o,w,p,"line_up","move")
    local yaw=clamp(p.yaw*.75,38)
    if o.drawn and o.focus_active and abs(p.rel)<50 then
        return c:emit(t,.065,"blade_aim","steer into the next strike",
            {track_blade=true,blade_yaw=yaw,instinct=true})
    end
    return c:emit(t,.07,"approach","turn into the open attack line",
        {move_yaw=p.yaw,steer_degrees=clamp(yaw,24),duration=.13,stick=.77,instinct=true})
end

-- Closing moves compete by time to first contact. Limit an offensive
-- roll to one per entry, and allow any actual contact to pre-empt it.
local function close(c,o,t,h,w,p)
    local drawn=o.drawn
    if w.left<.22 or p.d>15.5 or abs(p.yaw)>145 or not o.move_action_enabled then return end
    local travel=max(0,p.d-(drawn and 4.1 or 5.3))
    local step=travel/(drawn and 2.25 or Travel.dash[1])
    local roll=Travel.roll_t[1]+max(0,travel-Travel.roll_d[1])/2.25
    local run=(drawn and .64 or 0)+travel/Travel.dash[1]
    local rush=not drawn or p.d>9.6 and run<step and w.contact>=run+.55
    local mobile=free[h] and not o.guard_active
    local exit=(h=="cGuardReaction_Tech" and o.hunter_motion_id==129 or h=="cVerticalSlash"
        and o.hunter_motion_id==213 or h=="cStrongVerticalSlash" and o.hunter_motion_id==237)
        and Hunter.input_ready(o,h,"dodge") and o.cancel_pre_dodge==true
    -- Save the roll for a tracked projectile or moving wing. The
    -- approach/defence planner already owns the sidestep on these tells.
    if w.phase=="before" and (w.set=="beam" or w.set==7 or w.set==5) then return end
    if w.phase=="before" and w.set==2 and drawn and w.contact<step+Cost.cut.touch then
        -- During a sweep the head crosses the blade line. Chasing it
        -- rotated the hunter 100 degrees before the incoming wing.
        -- Move with the weapon facing the incoming body instead.
        if mobile and w.contact>.46 and not o.ground_events and abs(o.bearing_deg)<=80 then
            local v=report(o,w,p,"face_pass","guard")
            v.lane=o.bearing_deg
            return c:emit(t,.068,"approach","keep the blade facing the sweep during approach",
                {face_step=true,move_yaw=o.bearing_deg,steer_degrees=clamp(o.bearing_deg*.65,17),
                 duration=.113,stick=.72,instinct=true})
        end
        return
    end
    if drawn and (mobile or exit) and p.d>=6.1 and p.d<=10.8 and abs(p.yaw)<=88
        and (exit or roll+.05<step) and w.contact>roll+.57 and w.left>=.61
        and (o.stamina_ratio or 0)>.3 and not c.evaded and t>=(c.next_evade or 0)
        and (c.instinct_roll or 0)<=t and not o.beam_events then
        local window=exit and Hunter.gs_window(o,h,"dodge")
        local delay=window and max(0,window[2]-o.hunter_action_frame)/60 or 0
        local yaw=Ground.chase_exit(o,t,p.yaw,delay)
        if yaw and Field.opening_roll(o,yaw) then
            local v=report(o,w,p,"roll_in","move")
            v.close,v.lane=roll,yaw
            c.instinct_roll,c.next_evade=t+1.4,t+.42
            c.closing_path=nil
            return c:emit(t,.13,"dodge","roll into a punish before the recovery ends",
                {move_yaw=yaw,duration=.14,steer_degrees=clamp(p.yaw*.55,16),instinct=true})
        end
    end
    if not mobile or w.contact<.52 or (o.ground_events and not o.remote_current) then return end
    if p.d<4.9 then return turn(c,o,t,w,p) end
    if w.contact<min(step,run) and not p.tail then return end
    local v=report(o,w,p,rush and "run_in" or "step_in",rush and "draw" or "guard")
    v.close=rush and run or step
    return c:emit(t,.08,"approach","close during the remaining enemy animation",
        {move_yaw=p.yaw,sprint=rush,steer_degrees=clamp(p.yaw*.62,19),duration=.168,instinct=true})
end

-- Evaluate the offensive branch and its first real cancel separately.
-- Recovery plus expected startup funds one short action, never a true
-- charge. A before-contact read receives no borrowed time.
local function choose(o,w,p,link)
    local route=link and "strong" or o.drawn and "cut" or "draw"
    local cost=Cost[route]
    local touch,roll=cost.touch_q75,cost.roll_q75
    local next_hit=w.contact
    local front=abs(p.rel)<58
    local early=w.phase=="before"
    local melee=w.set and w.set~="beam" and w.set~=5 and w.set~=7
    local shoulder=link and cost.shoulder_q75 or o.drawn and .82 or .69
    local reveal=not early and w.prob>=.40
    local can_pivot=melee and (o.stamina_ratio or 0)>.23 and front and next_hit>=shoulder+.06
    local exit=w.set=="beam" and "roll" or not front and "roll" or "guard"
    if w.set==1 or w.set==2 or w.set==6 or w.set==8 or w.set==12 then exit="offset" end
    if early and w.set=="beam" and (w.kind~="cRailgun" or next_hit<roll+.06) then return end
    if early and (w.set==5 or w.set==7) and (o.drawn or next_hit<roll+.06) then return end
    if early and w.set==9 and not front then return end
    -- If the next attack may land before the swing can roll, start its
    -- charge, watch the real contact, then tackle or release for damage.
    if can_pivot and (next_hit<roll+.09 or w.kind=="dash" and w.prob>=.30) and next_hit<=2.34
        and (early or reveal or next_hit>=1.26)
        and (not early or w.set~=9 or next_hit>1.2) then
        return "wind","tackle",min(1.86,next_hit+.13),route
    end
    if next_hit<touch-.03 or next_hit<roll-(early and .025 or .28) then return end
    if early or w.left<=touch+.38 or not o.drawn or w.kind=="link" then
        return "cut",exit,nil,route
    end
    -- A short charged punish may bridge into the next interaction.
    -- Leave long knockdowns, exposed wounds and true charges to their
    -- existing specialist controller.
    if w.left>=touch+.42 and w.left<=3.92 and next_hit>roll+.13 and front then
        local release=min(link and 1.48 or 1.39,w.left-(link and 1.01 or .66),next_hit-1.21)
        if release>=.88 and not (o.charge_level and o.charge_level>=3) then
            return "load","tackle",release,route
        end
    end
    return "cut",exit,nil,route
end

local function begin(c,o,t,h,m,w,p,link)
    local mode,exit,hold,route=choose(o,w,p,link)
    if not mode or not Ground.commit(o,t,link and "strong" or "cut",0) then return end
    if hold and t<(c.next_charge_allowed or 0) then return end
    if link then
        c.chain_attempts,c.next_chain=c.chain_attempts+1,t+.5
    end
    c.instinct_seen=c.hunter_since
    local v=report(o,w,p,mode,exit)
    v.route,v.hold,v.touch,v.cancel=route,hold,Cost[route].touch_q75,Cost[route].roll_q75
    local keys={instinct=true}
    if not o.drawn then keys.draw_yaw=p.yaw
    else
        keys.forward=abs(p.yaw)<50
        keys.track_blade,keys.blade_yaw=true,clamp(p.yaw*.86,40)
    end
    c.instinct_route={at=t,origin=m,next=w.next,exit=exit,uid=o.target_unique_index,
        index=o.hit_count or 0,part=p.part,phase=w.phase}
    if not hold then
        return c:emit(t,.40,"attack","take a quick cut with a cancel available",keys)
    end
    local until_at=t+min(2.18,hold+.31)
    c.charge_action=link and "cStrongCharge" or "cCharge"
    c.charge_until=until_at
    Life.charge_request(c,o,t)
    local job=c.ordinary_charge
    if not job then c.charge_until,c.charge_action=nil,nil;return end
    c.instinct_run={at=t,release=t+hold,origin=m,mode=mode,expected=w.next,
        deadline=until_at,job=job,kind=w.kind,part=p.part,uid=o.target_unique_index}
    keys.duration=until_at-t+.07
    return c:emit(t,.085,"charge","load a strike before the next contact",keys)
end

local function end_charge(c,o,t,p,why,action,keys)
    c.instinct_run,c.charge_until,c.charge_action,c.ordinary_charge=nil,nil,nil,nil
    o.instinct={choice=action,origin=p.origin,prediction=p.expected,elapsed=t-p.at,reason=why,part=p.part}
    keys=keys or {}
    keys.instinct=true
    if action=="tackle" then
        c.shoulder_request={started=c.move_started,at=t}
        c.next_evade=t+.38
        keys.confirmed_charge=true
    end
    return c:emit(t,action=="release" and .17 or .18,action,why,keys)
end

-- A live cancel wins over the prediction, including on an unexpected
-- next move. If the turn did not enter a charge, never synthesize B.
local function hold(c,o,t,h,m,d,p)
    if p.job~=c.ordinary_charge or not c.charge_until or p.uid~=o.target_unique_index then
        c.instinct_run=nil
        return
    end
    local committed=h==c.charge_action
    if Life.charge_check(c,o,t,h) then
        return end_charge(c,o,t,p,"stop an unconfirmed precharge","release")
    end
    local threat,set=W.lead(o,m)
    local q=o.hit_forecast
    if q and q.entry and q.uid==o.target_unique_index and q.source=="active" then
        threat,set=q.entry,q.danger_set
    elseif d.body_eta and d.body_eta<(threat or 99) then
        threat,set=d.body_eta,o.body_attack_set
    end
    local changed=p.origin~=m
    local mismatch=changed and p.expected and p.expected~=m
    local delay,kind=GS.shoulder(o,h)
    local body=set==1 or set==2 or set==3 or set==6 or set==8 or set==9 or set==12 or set==15
    local ready=committed and kind=="charge" and delay and delay<=14
    if committed and ready and body and threat and threat<=delay/60+.19 and threat>=.025
        and not (o.storm or d.ground or d.timed_shot or d.close_beam)
        and (o.distance or 99)<13 and (o.stamina_ratio or 0)>.2
        and not (q and q.complete and q.state=="separated" and (q.gap or 0)>3.8) then
        o.tackle_lead_frames=delay
        return end_charge(c,o,t,p,"shoulder into the actual contact","tackle")
    end
    if ready and body and threat and threat>delay/60+.19 and threat<.48
        and t+threat<p.deadline and not (d.ground or o.storm or d.timed_shot or d.close_beam or o.beam_risk)
        and not (q and q.overlap) then
        p.release=max(p.release,t+threat-.10)
        o.instinct={choice="track_charge",origin=p.origin,elapsed=t-p.at,contact=threat,exit="tackle"}
        return nil,"keep charge through the measured shoulder approach"
    end
    if d.ground or o.storm or d.nearby_shape or q and (q.entry or q.overlap or q.eta)
        or d.timed_shot and (not threat or threat<.8) or d.close_beam or o.beam_risk
        or o.rail_escape or c.tackle_setup then
        c.instinct_run=nil
        return
    end
    local lost=(o.aim_distance or 99)>7.1 and o.distance>8.3
    -- A long wind-up can start while our charge is already open.
    -- Continue the same Y hold until the actual shoulder window rather
    -- than spending it when the moving wing first leaves reach.
    if ready and changed and (mismatch or lost) and body and threat and threat>.39 and threat<1.78
        and p.mode=="wind" and not p.extended and not o.max_charge and not o.ground_events
        and t+threat>p.deadline-.10 and t+threat<p.at+2.54 and (o.charge_level or 0)<3 then
        p.deadline,p.release,p.extended=t+threat+.09,t+threat-.065,true
        p.job.until_at,c.charge_until=p.deadline,p.deadline
        o.instinct={choice="sustain",origin=p.origin,actual=m,contact=threat,exit="tackle"}
        return c:emit(t,.06,"charge","keep Y through a changed melee windup",
            {sustain=true,duration=threat+.16,instinct=true})
    end
    if ready and changed and (lost or mismatch and threat and threat<.82)
        and (o.stamina_ratio or 0)>.25 and not o.weak_damage_action and not o.ground_events
        and not (body and threat and threat>.25 and t+threat<=p.deadline+.10) then
        return end_charge(c,o,t,p,"cancel a changed attack line into shoulder","tackle")
    end
    if committed and ready and body and threat and threat>.20 and threat<1.78 and t+threat<=p.deadline+.10
        and (p.mode=="wind" or changed) and not o.weak_damage_action and not o.max_charge then
        p.release=max(p.release,t+threat-.085)
    end
    if t>=p.deadline or committed and (o.max_charge or (o.charge_level or 0)>=3 or t>=p.release
        or changed and p.mode=="wind" and not threat and not lost and (o.charge_level or 0)>=1) then
        return end_charge(c,o,t,p,"release the prepared cut into reach","release")
    end
    o.instinct={choice="track_charge",origin=p.origin,elapsed=t-p.at,part=p.part,
        contact=threat,exit=ready and "tackle" or "pending"}
    return nil,"track the opening while the charge remains cancelable"
end

-- Once the current attack has a verified exit, re-plan from the actual
-- next move. Melee offset, shoulder and precise guard keep their own
-- clocks. If a whiff leaves the weapon on the wrong side, use the roll
-- to face a safe line rather than starting another long primary.
local function follow(c,o,t,h,m,d)
    local p=c.instinct_route
    if not p then return end
    if t<p.at or t-p.at>3.6 or p.uid~=o.target_unique_index or o.damage_action or o.prone then
        c.instinct_route=nil;return
    end
    if c.offset_cast or c.charge_until or o.guard_active or c.tackle_setup or m==p.origin
        or not clear(o,d,t) or d.timed_shot or d.close_beam then return end
    local lead,set=W.lead(o,m)
    if not lead then return end
    if (set==1 or set==2 or set==3 or set==6 or set==8 or set==12) and lead>=.95
        and Offset.body_tell(m,o) and not c.offset_cast and not o.ground_events then
        local i,note=c:plan_offset(o,t,m,false,true)
        if i then
            c.instinct_route=nil
            o.instinct={choice="offset",origin=p.origin,prediction=p.next,actual=m,contact=lead,part=p.part}
            return i,note
        end
    end
    if (p.next~=m or not p.next) and lead>=.54 and lead<1.65 and o.drawn
        and (abs(o.facing_bearing_deg)>90 or (o.aim_distance or 0)>7.2)
        and (h=="cVerticalSlash" or h=="cStrongVerticalSlash") and o.cancel_pre_dodge
        and t>=(c.next_evade or 0) and (o.stamina_ratio or 0)>.24 and not o.ground_events then
        local bit=GS.measured(o,"dodge")
        if bit and (bit.open or bit.pre) and Hunter.input_ready(o,h,"dodge") then
            local yaw=angle(o.bearing_deg+(o.bearing_deg<0 and 80 or -80))
            c.instinct_route,c.recovery_sent,c.next_evade=nil,true,t+.41
            o.instinct={choice="roll_out",origin=p.origin,prediction=p.next,actual=m,contact=lead}
            return c:emit(t,.13,"dodge","cancel the cut while the next attack turns",
                {move_yaw=yaw,duration=.135,instinct=true})
        end
    end
end

function I.step(c,o,t,d)
    local h,m=c.hunter_move,d.move
    if not d.offense or not h or not m or not W.enabled(c,o) or not o.rey_tempo.rate
        or not o.bearing_deg or not o.facing_bearing_deg or not o.target_position or not o.player_position
        or o.damage_action or o.prone or o.wakeup or o.slinger_aim_active or o.sleep_active
        or (o.health_ratio or 0)<=0 or c.rescue or c.offset_cast or c.block_carry then return end
    if c.instinct_run then
        local i,note=hold(c,o,t,h,m,d,c.instinct_run)
        if note then return i,note end
    end
    local key,why=follow(c,o,t,h,m,d)
    if why then return key,why end
    if o.horn_window and o.horn_window.claim then return end
    if c.charge_until or c.tackle_setup or c.closing_path or c.front or o.guard_active
        or (c.guard_until or 0)>t or c.expected_defense or Items.busy(o) or o.air_rail and o.air_rail.control
        or not clear(o,d,t) or o.distance>16.5 or o.drawn==nil
        or o.drawn and (not o.gs_flags or not o.gs_tracks)
        or c.offset_probe and c.offset_probe.ok and Offset.reaction(h) then return end
    local w=W.read(c,o,t,m)
    if not w or w.contact<.45 or w.kind=="stagger" and w.left<.30 then return end
    if w.kind=="shot" and (o.drawn==false and o.distance>8 or F.in_range(o)) then return end
    if w.phase=="before" and (w.set==2 or w.set==7 or w.set==5 or Offset.body_tell(m,o))
        and o.drawn and w.left>1.03 and abs(o.facing_bearing_deg)<43 and o.distance<11.8
        and (o.stamina_ratio or 0)>.3 and (o.health_ratio or 0)>.52 then
        -- Do not steal a viable rising-slash intercept with an ordinary Y.
        if w.set==2 or w.set==7 or w.set==5 then return end
        if not o.ground_events and Offset.initiative(o,m) then
            local i,note=c:plan_offset(o,t,m,false,true)
            if i then o.instinct={choice="offset",phase="before",kind=m,contact=w.left};return i,note end
        end
    end
    local p=aim(o,d,w)
    if not p or exposed[p.part] and p.ready or p.d<.15 then return end
    local link=h=="cVerticalSlash" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==213
    if h=="cTackle" and o.hunter_motion_bank_id==20 and o.hunter_motion_id==217 and o.drawn
        and w.phase=="after" and w.left>.37 and w.left<1.58 and w.contact>=1.57
        and p.ready and p.d<=4.4 and abs(p.yaw)<=44 and abs(p.rel)<78
        and c.strong_end~=c.hunter_since and not o.ground_events and not o.beam_events then
        local f=o.hunter_action_frame or 0
        if f>=30 and f<=62 then
            local bit=GS.measured(o,"offset")
            if bit and (bit.pre or bit.open) and Ground.commit(o,t,"cut",max(0,42-f)/60) then
                report(o,w,p,"rise","roll")
                c.strong_end,c.next_chain=c.hunter_since,t+.35
                return c:emit(t,.33,"attack","use the short rising slash after a shoulder",
                    {quick_rise=true,duration=.105,track_blade=true,blade_yaw=clamp(p.yaw,35),instinct=true})
            end
            if f<35 and bit and not bit.open then return nil,"finish the shoulder before the short rising slash" end
        end
    end
    if not (free[h] or link or h=="cStrongVerticalSlash" or h=="cGuardReaction_Tech") then return end
    if link and c.chain_attempts>0 then return end
    if c.last_input and t-(c.last_input_at or 0)<.06 and not link and not p.ready then return end
    if t<(c.next_input or 0) and not link and c.last_input~="turn" and c.last_input~="approach"
        and c.last_input~="strafe" then return end
    if not p.ready then
        if w.kind=="link" or w.kind=="hook" or w.kind=="bite" then return end
        return close(c,o,t,h,w,p)
    end
    if h=="cStrongVerticalSlash" or h=="cGuardReaction_Tech" then return end
    if link then
        if c.chain_attempts>0 or t<(c.next_chain or 0) or (o.hunter_action_frame or 0)<39
            or not c.stroke_hit and (o.hunter_action_frame or 0)<42 or c.instinct_seen==c.hunter_since then return end
        local bit=GS.measured(o,"strong")
        if not bit or not (bit.pre or bit.open) or not Hunter.input_ready(o,h,"strong") then return end
        -- Keep specialist true-charge routing on long openings.
        if w.kind=="shot" and w.left>=3.1 or w.kind=="stagger" and w.left>=2.65 then return end
    elseif not o.move_action_enabled or c.instinct_seen==c.hunter_since then return end
    if h=="cAttackToWalk" or h=="cAttackToWalkLater" then
        -- 341/345/346 can still route Y into a long chain. Move through
        -- the transition until the new primary is unambiguous.
        if o.exchange and o.exchange.link or (o.hunter_action_frame or 0)<19 then return end
        -- 344 after strong side slash still branches directly to 328.
        -- Treating that Y as a normal short charge loses its early exit.
        local bit=GS.measured(o,"spirit")
        if o.hunter_motion_id==344 and bit and bit.open
            and o.exchange and o.exchange.from=="cStrongSideSlash" then return end
    end
    local on_axis=w.kind=="dash" and abs(p.rel)<37 and (o.head_axis_offset or 99)<2.8
    if o.drawn and (abs(p.yaw)>64 and not on_axis or abs(p.rel)>61) then
        if free[h] and w.left>.45 and w.phase=="after" and t>=(c.next_input or 0) then
            return turn(c,o,t,w,p)
        end
        return
    end
    if w.kind=="link" and not link and o.drawn then
        -- Keep a facing offset on the second wing. A sheathed hunter
        -- can steal a moving draw if the time to roll is still available.
        return
    end
    if w.phase=="before" and o.drawn==false and (abs(p.yaw)>45 or not (h=="cDash" or h=="cRun")) then return end
    return begin(c,o,t,h,m,w,p,link)
end

-- Preserve actual dispatch and readback independently of the forecast.
function I.record(c,o,t,i)
    local p=c.instinct_route
    if not p then return end
    local action=i and i.action
    local a=o.instinct
    local h=c.hunter_move
    local hit=(o.hit_count or 0)>p.index and not p.hit
    local interrupted=o.damage_action or o.prone
    local exit=action=="tackle" or action=="guard" or action=="offset" or action=="dodge"
    if hit or interrupted or exit or t-p.at>3.6 or t<p.at then
        a=a or {}
        a.result=interrupted and "interrupted" or exit and action or hit and "contact" or "expired"
        a.origin,a.prediction,a.actual,a.elapsed=p.origin,p.next,c.last_move,t-p.at
        a.entered=h
        o.instinct=a
        if hit then p.hit=true end
        if interrupted or exit or t-p.at>3.6 or t<p.at then
            c.instinct_route,c.instinct_run=nil,nil
        end
    end
end
return I
