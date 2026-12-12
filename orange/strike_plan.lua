-- Press and intercept decisions are made from one hunter/monster sample.
-- A forecast is never a replacement for a collision or an enabled cancel.
local Cost=require("orange.gs_cost")
local GS=require("orange.gs_planner")
local Reach=require("orange.reachability")
local Paths=require("orange.landing")
local Ground=require("orange.discharge")
local P={}
local abs,max,min=math.abs,math.max,math.min
local function clamp(x,a,b)return min(b,max(a,x))end
local function angle(x)return (x+180)%360-180 end
local dirs={"forward","forward_right","right","back_right","back","back_left","left","forward_left"}
local function sector(yaw)return math.floor((yaw+22.5)/45)%8 end
local function same(a,b)return a and b and a.kind==b.kind and a.index==b.index end
local weak={open_wound=true,active_head=true,active_weak_point=true}
local running={cDash=true,cRun=true,cRunStop=true,cDashStop=true,cDodgeToDash=true,cDodgeToRun=true,
    cWalk=true,cWalkStop=true,cMove=true,cMoveStop=true,cIdle=true}
local standing={cIdle=true,cMove=true,cMoveStop=true,cIdleTurn=true,cAimWalk=true,cAimWalkStop=true,cAimIdle=true,cCloseMove=true}
local recovery={cAttackToWalk=true,cAttackToWalkLater=true}
local horizon={draw=62,cut=125,guard_cut=156,strong=196,spirit=358}
local function route(o,h)
    if o.drawn==false then return running[h] and "draw" end
    if not o.drawn then return end
    if h=="cGuardReaction_Tech" or h=="cGuardReaction_TechMiddle" then return "guard_cut" end
    if recovery[h] then return o.exchange.link or "cut" end
    if h=="cVerticalSlash" or h=="cStrongVerticalSlash" or h=="cTackle" then return GS.chain(o,h) end
    if standing[h] then return "cut" end
end

local function fresh(c,o,h)
    return o.exchange and o.rey_tempo and o.quest_id==450 and o.target_legendary==2 and o.target_id==23
        and o.target_found and o.target_profile=="rey_dau" and o.target_unique_index and o.target_object_address
        and o.weapon_type==0 and not o.mounted and not o.prone and not o.damage_action and not o.item_pending
        and not o.loading and not o.ending and not o.wakeup and not o.result and o.in_combat==true
        and o.aim_candidate_uid==o.target_unique_index and type(o.aim_candidates)=="table"
        and o.bearing_deg and o.facing_bearing_deg and (o.aim_age or 1)<=.18 and (o.aim_age or 1)>=0
        and not c.charge_until and not c.offset_cast and not c.tackle_setup
        and not (o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name
            or o.enemy_intent.end_requested)) and route(o,h)
end

-- The planned input is always a tap. Long holds, offsets and wake
-- combos own their own time budgets. Never treat an upper percentile
-- as an exact animation frame; the active tracks win during the stroke.
local function timing(o,kind,h,t)
    local cost=Cost[kind]
    local x=o.exchange
    local left=x.frames and x.frames/60
    local exit=cost.roll_q75 or cost.exit_q75
    local lead=cost.touch
    local sec=horizon[kind]
    local delay=0
    if kind=="strong" and h=="cVerticalSlash" and o.hunter_motion_id==213 then
        delay=clamp((48-(o.hunter_action_frame or 48))/60,0,.27)
        -- The measured median already includes one buffer. A later
        -- transition may regain at most those observed frames.
        lead=lead-clamp(((o.hunter_action_frame or 36)-36)/60,0,.17)
    end
    local plan={kind=kind,seconds=lead,buffer=delay,exit=exit,shoulder=cost.shoulder_q75,
        remaining=left,stage=x.stage,horizon=sec,source=cost.n}
    if left then
        plan.contact_slack=left-lead
        plan.cancel_slack=left-exit
    end
    if h=="cTackle" and Cost.leap then
        -- A fast hit does not end the animation. For 20/218 the
        -- first guard and dodge switch is f130 after the leap starts.
        local leap=Cost.leap
        local free=leap.entry_q75+130/60
        plan.leap={touch=leap.touch_q75,cancel=free,
            fit=left and left>=free+.04 and left<lead and kind=="spirit" or false,
            late=left and left<leap.touch and x.stage~="roar" or false}
    end
    local pred=o.rey_forecast
    if pred and pred.reliable and pred.source=="prior" and pred.at and t>=pred.at then
        plan.change_in=max(0,pred.lead-(t-pred.at))
        plan.follow=pred.first
    end
    return plan
end

local function geometry(bearing,dx)
    local r=math.rad(angle(bearing))
    return dx*math.cos(r),math.abs(dx*math.sin(r))
end
-- For a running draw the keyboard direction is sampled at LMB-down.
-- Compare BOTH the live point and the path against the same chosen
-- sector. A pivot that would point away from the current joint is illegal.
local function draw_sector(part,p)
    local d=math.sqrt(part.forward^2+part.lateral^2)
    local yaw=part.bearing_deg
    local best,loss
    for j=0,7 do
        local f,side=geometry(yaw-j*45,d)
        if f>.10 and f<=5.95 and side<=2.25 and abs(angle(yaw-j*45))<=28 then
            local f2,s2=f,side
            if p then f2,s2=geometry(p.bearing-j*45,p.gap) end
            local cost=side*.46+s2+2*max(0,f2-5.6)+3*max(0,.25-f2)
            if not loss or cost<loss then
                best,loss={sector=j,forward=f,side=side,at_contact=f2,cross=s2},cost
            end
        end
    end
    return best
end

local function overhang(forward,side,limit)
    return max(0,side-2.25)+max(0,-forward)+max(0,forward-limit)
end
local function rate(q,previous)
    local p=q.prediction
    local projected=q.sector_fit
    local forward=projected and projected.at_contact or p and p.forward or q.forward
    local side=projected and projected.cross or p and abs(p.lateral) or abs(q.lateral)
    local miss=overhang(forward,side,projected and 5.95 or q.limit)
    local evidence=p and clamp(p.n/(p.n+3),0,.82) or 0
    local reliable=p and p.n>=4 and p.travel<=7
    local static=(weak[q.kind] and 5.3 or q.kind=="head" and 1.9 or 0)
        +(same(q,previous) and .65 or 0)-.18*q.distance-.32*abs(q.lateral)
    local score=static-evidence*(3.4*min(5,miss)+.4*min(4,side))
    if reliable and miss==0 and side<1.8 then score=score+.65 end
    if q.kind=="left_wing" or q.kind=="right_wing" then
        if q.height>2.75 and q.distance>4.5 then score=score-.9 end
    end
    q.contact_error=miss
    return score
end

local function can_turn(o,c,h,plan)
    return plan.kind=="draw" and (h=="cDash" or h=="cRun") and o.move_action_enabled
        and o.stamina_ratio and o.stamina_ratio>=.26 and (o.health_ratio or 0)>=.48
        and not (o.ground_events or o.ground_escape or o.storm or o.beam_events or o.beam_risk)
        and (o.body_attack_shapes or 0)==0 and not o.body_attack_read_error
        and not o.exchange.reserve and (plan.remaining or 0)>=plan.exit+.12
        and (plan.stage=="recovery" or plan.stage=="stagger" or plan.stage=="topple" or plan.stage=="roar")
end

local function advance_point(q,path)
    if not path or q.distance<3.1 or q.distance>14.5 or q.height< -1 or q.height>4 then return end
    local p=Paths.point(path,q)
    if not p or p.n<4 or p.travel>5.8 or p.gap<1.1 or p.gap>15.5 or abs(p.change)>58 then return end
    -- Favour the nearest reachable landing point over an out-of-range wound.
    local cost=math.max(0,p.gap-3.1)+.18*q.distance+.009*abs(p.bearing)
        +.032*max(0,abs(p.change)-19)+(q.height>3.2 and 1 or 0)
        -(weak[q.kind] and 1.0 or q.kind=="head" and .7 or 0)
    return {kind=q.kind,index=q.index,goal=p.bearing,gap=p.gap,origin=q.bearing_deg,change=p.change,
        n=p.n,travel=p.travel,score=cost}
end
function P.select(c,o,now,h,primary,candidate,report,frames,hit)
    o.strike_plan=nil
    local kind=fresh(c,o,h)
    if not kind or not report or not candidate then return candidate end
    local plan=timing(o,kind,h,now)
    o.strike_plan=plan
    local path=Paths.read(o,plan.horizon)
    local movable=(running[h] or standing[h] or recovery[h]) and o.move_action_enabled
    local near=movable and (kind=="draw" and path or Paths.read(o,62)) or nil
    local best,score,route
    local turn=can_turn(o,c,h,plan)
    for _,part in ipairs(o.aim_candidates) do
        local q=Reach.check(o,part,h,frames,hit)
        if q then
            local steer=advance_point(q,near)
            if steer and (not route or steer.score<route.score) then route=steer end
            q.prediction=Paths.point(path,q)
            if kind=="draw" and q.level and q.height<=2.8 and q.distance<=6.15 then
                local sector=draw_sector(q,q.prediction)
                q.sector_fit=sector
                if turn and not q.reachable and sector and q.prediction and q.prediction.n>=4
                    and q.prediction.travel<=3.2 and math.abs(q.relative)<=62
                    and sector.side<=1.82 and sector.at_contact>=.7 and sector.at_contact<=5.45
                    and sector.cross<=1.75 and math.abs(angle(q.bearing_deg-sector.sector*45))<=17 then
                    q.route,q.sector="projected_draw",sector.sector
                    q.reachable,q.aligned,q.correction=true,true,nil
                end
            end
            if q.reachable then
                local value=rate(q,candidate)
                if not best or value>score then best,score=q,value end
            end
        end
    end
    plan.approach=route
    if not best then return candidate end
    local old=candidate
    local shift=not same(best,old)
    local promote=best.route=="projected_draw"
    -- Preserve a real focus target and preserve normal selection when
    -- two equally speculative paths have no clear advantage.
    if shift and old.reachable and (weak[old.kind] or not old.prediction
        or not old.prediction.leaving or not best.prediction or best.contact_error>.15) then
        best=old;shift=false;promote=false
    end
    if not old.reachable and not promote then return candidate end
    plan.replaced=shift or promote or nil
    plan.point=best.kind
    plan.error=best.contact_error
    local p=best.prediction
    if p then
        plan.predicted_gap,plan.samples,plan.out=p.gap,p.n,p.leaving
        if kind=="draw" and best.sector_fit then
            local s=best.sector_fit
            if s.at_contact>=0 and s.at_contact<5.95 and s.cross<=2.25 then
                plan.direction=s.sector
                plan.out=false
            end
        end
    end
    if shift or promote then
        plan.prior=old.kind
        report.selected,report.index,report.route=best.kind,best.index,best.route
        report.distance,report.relative,report.bearing=best.distance,best.relative,best.bearing_deg
        report.ready,report.applied,report.changed=true,not same(best,primary),not same(best,primary)
        report.prediction,report.reranked=p,true
        if promote then report.available=(report.available or 0)+1 end
    end
    return best
end
local function clear(o)
    return not (o.storm or o.ground_escape or o.beam_risk or o.ground_events or o.beam_events
        or o.rail_escape or o.rey_spark_frame or (o.body_attack_shapes or 0)>0 or o.guard_active
        or o.body_attack_read_error or o.item_pending or o.prone or o.damage_action
        or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.end_requested))
end

function P.step(c,o,t,h,m,part)
    local x=o.strike_plan
    if not x or not x.approach or not clear(o) or not part or not o.move_action_enabled
        or not (running[h] or standing[h] or recovery[h])
        or (o.health_ratio or 0)<.46 or o.exchange.reserve or o.wakeup or o.exchange.press=="draw_before_contact"
        or c.charge_until or c.tackle_setup or c.offset_cast or (c.guard_until or 0)>t
        or (o.stamina_ratio or 0)<.24 or (o.combat_plan or {}).prepare then return end
    local a=x.approach
    local seeking=not part.reachable
    local separating=part.reachable and x.out and x.error and x.error>=1.1 and (x.samples or 0)>=4
        and not weak[part.kind] and x.kind~="spirit" and x.kind~="strong"
    if not (seeking or separating) then c.intercept=nil;return end
    if not x.remaining and not (m=="cDamageDown" or m=="cDamageCriticalHit" or m=="cDamageMax"
        or m=="cToDamageSleepCancel" or m=="cRoarShort") then return end
    if x.remaining and (x.remaining<.27 or x.stage=="windup" or x.stage=="slam") then return end
    if seeking and abs(a.change)<7 and a.kind==part.kind and abs(a.origin)<35 then return end
    local state=c.intercept
    local id=o.rey_tempo.serial
    if not state or state.uid~=o.target_unique_index or state.owner~=o.target_object_address or state.serial~=id
        or t<state.at or t-state.at>.42 then
        state={uid=o.target_unique_index,owner=o.target_object_address,at=t,serial=id,start=t}
        c.intercept=state
    end
    -- Cap a voluntary re-aim even if the path is imperfect. Keep
    -- navigation's stall detection and genuine attacks available.
    if t-state.start>(separating and .27 or .63) then return end
    state.at=t
    local yaw=angle(a.origin+clamp(.76*a.change,-33,33))
    local sprint=not o.drawn and a.gap>6.2
    x.choice=separating and "track_departing" or "lead_approach"
    return c:emit(t,.083,"approach","intercept moving strike point",
        {duration=a.gap>6.5 and .21 or .13,direction=dirs[sector(yaw)+1],move_yaw=yaw,
         steer_degrees=clamp(yaw*.43,-18,18),sprint=sprint})
end

local airborne={cTakeOffDash=true,cTakeOffTurnFlight=true,cTakeOffDashTurn=true,
    cDyingGlide=true,cTakeOff=true,cGlide=true,cGlideHightNavi=true}
function P.before(c,o,t,h,m,part)
    local x=o.strike_plan
    if not x or not part or not part.reachable or c.charge_until then return end
    local long=x.kind=="strong" or x.kind=="spirit"
    local finisher=x.kind=="spirit"
    local function reserve(why)
        x.choice,x.blocked="preserve_cancel",why
        return "save cancel before "..why
    end
    local pocket=part.distance<=3.25 and o.distance<=5.7 and not x.out
    local close_cut=pocket and (c.stroke_hit or part.kind=="head" or part.kind=="left_foot" or part.kind=="right_foot")
    if long and airborne[m] and not o.weak_damage_action and not (m=="cTakeOffDash" and close_cut and not finisher) then
        return reserve("departing monster")
    end
    if long and x.stage=="landing" and x.remaining and x.remaining<.92 and x.out then
        return reserve("outbound wing")
    end
    if long and x.remaining and x.remaining>0 and not o.weak_damage_action then
        -- The prior is a reason to keep a cancel, never a promise of safety.
        local soon=o.exchange.reserve or x.follow
        local roar_hit=x.stage=="roar" and x.remaining>=1.45 and h=="cTackle" and close_cut
            and part.kind=="head" and (o.hunter_action_frame or 99)<=64
        if finisher and not roar_hit and x.cancel_slack<-.90 and x.contact_slack<-.48 and
            (soon or x.out or x.stage=="landing" or x.stage=="roar" or x.stage=="tail_end") then
            return reserve("short finisher window")
        end
        if x.kind=="strong" and not close_cut and soon and x.cancel_slack<-.90 and x.shoulder and x.remaining<x.shoulder
            and (x.out or not c.stroke_hit or abs(part.relative)>35) then
            return reserve("late strong transition")
        end
    end
    -- A withdrawing outer wing is a weak reason to buffer a two-second
    -- charge. Preserve a real hit-confirm and turn through the native
    -- recovery window instead of trying to roll before it opens.
    if long and x.out and (x.error or 0)>=1.35 and (x.samples or 0)>=5 and not c.stroke_hit
        and not o.weak_damage_action and x.stage~="stagger" and (x.remaining or 0)<x.seconds+.2
        and (part.kind=="left_wing" or part.kind=="right_wing") then
        return reserve("retracting wing")
    end
    if finisher and (o.hunter_action_frame or 0)<81 and x.remaining and x.remaining<x.seconds-1
        and abs(part.relative)>56 and not o.weak_damage_action then return reserve("sideways finisher") end
    x.choice=x.choice or "attack"
end

-- A confirmed guard reaction can survive beyond the last discharge.
-- Only return directly to a tap in a long physical recovery. No raw
-- timer, estimated discharge or guard request authorises this shortcut.
function P.riposte(c,o,t,h,m,near,eta,ground,spark)
    local plan,x,part=o.strike_plan,o.exchange,o.aim_decision
    local held=c.counter_edge
    if held then
        local safe=t>=held.at and t<=held.expires and held.uid==o.target_unique_index
            and held.owner==o.target_object_address and held.move==m and o.rey_tempo
            and o.rey_tempo.serial==held.serial and o.motion_id==held.id and o.motion_bank_id==held.bank
            and not (o.storm or spark or ground or o.beam_risk or near or eta or o.prone or o.damage_action
                or o.body_attack_read_error or o.ground_sensor_error or (o.body_attack_shapes or 0)>0
                or o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name))
        if safe then
            for _,e in ipairs(o.ground_events or {}) do if e.at>=t-.05 then safe=false;break end end
        end
        if safe then return nil,"preserve confirmed counter input" end
        c.counter_edge=nil
    end
    if not plan or plan.kind~="guard_cut" or not x or not x.riposte or not part or not part.ready
        or weak[part.selected] or (part.distance or 99)>5.15 or abs(part.relative or 180)>42
        or (o.health_ratio or 0)<.46 or (o.stamina_ratio or 0)<.26
        or h~="cGuardReaction_Tech" or o.just_guard_action~=true or o.guard_active~=true
        or o.hunter_motion_id~=129 or (o.hunter_action_frame or 99)>43
        or c.last_counter==c.hunter_since or c.block_carry or c.offset_cast or c.tackle_setup or c.charge_until
        or c.last_input=="attack" and t-c.last_input_at<.52 or o.storm or spark or near or eta and eta<.55
        or ground or o.beam_risk or o.ground_sensor_error or (o.body_attack_shapes or 0)>0
        or (o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.next_name))
        or (o.threat_timeline and o.threat_timeline.phase) or o.body_attack_read_error then return end
    local i,f,b=o.motion_id,o.action_frame,o.motion_bank_id
    local until_frame
    if b==2 and (i==256 or i==257) and m=="cTailSlam" and f>=128 then until_frame=260
    elseif b==2 and (i==96 or i==99) and m=="cBladeSwingFly" and f>=106 then until_frame=342
    elseif b==2 and (i==86 or i==87) and (m=="cToSlashLeftDoubleSecond" or m=="cToSlashRightDoubleSecond")
        and f>=207 then until_frame=326 end
    if not until_frame then return end
    local free=(until_frame-f)/o.rey_tempo.rate
    if free<Cost.guard_cut.touch_q75+.04 or plan.out then return end
    if o.ground_events then
        if o.ground_uid~=o.target_unique_index or not Ground.pose(o,t) then return end
        for _,e in ipairs(o.ground_events) do
            if e.at>=t-.05 then return end
        end
    end
    if not Ground.commit(o,t,"cut",max(0,x.start-o.hunter_action_frame)/60) then return end
    plan.choice,plan.remaining="guard_punish",free
    c.last_counter,c.guard_until,c.ground_guard=c.hunter_since,nil,nil
    c.counter_edge={at=t,expires=t+.34,move=m,uid=o.target_unique_index,owner=o.target_object_address,
        id=i,bank=b,serial=o.rey_tempo.serial}
    if c.storm then c.storm.cover=nil end
    return c:emit(t,.54,"attack","counter after the last confirmed pulse",
        {forward=abs(part.bearing or 180)<=15,guard_punish=true})
end

function P.aim(o)
    local x=o.strike_plan
    if x and x.direction and x.kind=="draw" then return angle(x.direction*45) end
end
-- Use a continuous heading between the measured joint and its expected
-- position. Keep the same blade envelope on both ends of the draw.
function P.stick_aim(part,bearing)
    local p=part and part.prediction
    if not p or (p.n or 0)<4 or not part.forward or not part.lateral or not p.bearing
        or (p.gap or 99)>5.95 or (p.travel or 99)>3 or abs(p.change or 180)>42 then return bearing end
    local yaw=angle(bearing+.6*p.change)
    local distance=math.sqrt(part.forward^2+part.lateral^2)
    local f,side=geometry(bearing-yaw,distance)
    local final,cross=geometry(p.bearing-yaw,p.gap)
    if f>=0 and f<=5.95 and side<=2.25 and final>=0 and cross<=2.25 then return yaw end
    return bearing
end
return P
