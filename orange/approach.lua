local ItemBusy=require("orange.policy.items").busy
local ReyTarget=require("orange.rey_target")
-- Compare the first usable strike rather than comparing running speeds.
-- All distances are horizontal. A score is in equivalent seconds. It is
-- an estimate conditional on the observed opening, never a contact claim.
local M={}
local Fit=require("orange.approach_cost")
local Cost=require("orange.gs_cost")
local GS=require("orange.gs_planner")
local Defense=require("orange.gs_defense")
local Terrain=require("orange.field_route")
local Sky=require("orange.sky_rail")
local abs,min,max,sqrt=math.abs,math.min,math.max,math.sqrt
local function clamp(x,a,b)return min(b,max(a,x))end
local function angle(x)return (x+180)%360-180 end
local free={cMove=true,cMoveStop=true,cIdle=true,cAimIdle=true,cAimWalk=true,cAimWalkStop=true,
    cAttackToWalk=true,cAttackToWalkLater=true}
local migration={cGlide=true,cSearchFly=true,cSmellSearchMaxFly=true,cSmellSearchMinFly=true,
    cDyingGlide=true,cGlideHightFlappingNavi=true,cGlideHightNavi=true}

-- A short action is finer than a full sprint. For the two sheath routes
-- interpolate from the first *legal draw* to the first observed dash.
local function arrival(gap,edge_t,edge_d,run_t,run_d)
    if gap<=edge_d then return edge_t end
    if gap<=run_d then return edge_t+(run_t-edge_t)*(gap-edge_d)/(run_d-edge_d) end
    return run_t+(gap-run_d)/Fit.dash[1]
end

local function sheathe(gap,rate,rolling)
    local edge=rolling and 40 or 51
    local dist=rolling and Fit.roll_edge[1] or Fit.stow_edge[1]
    local duration=rolling and Fit.roll_exit_t[1] or Fit.stow_t[1]
    local travel=rolling and Fit.roll_exit_d[1] or Fit.stow_d[1]
    return arrival(gap,edge/rate,dist,duration*(60/rate),travel)
end

function M.score(d,speed,stamina,seconds,heading,rate)
    if not d or d<=0 or not stamina or not seconds then return end
    rate=rate or 60
    local p={distance=d,closing=speed,window=seconds,yaw=heading,sheathe_rate=rate}
    local walk=Fit.walk[1]
    local draw,cut=Fit.draw_touch[1],Fit.cut_touch[1]
    local reach,edge=Fit.cut_reach[3]-.24,Fit.draw_reach[3]-.35
    local reserve=clamp((.70-stamina)*1.3,0,.6)
    local roll_penalty=.055+reserve+.0027*abs(heading)
    local function method(label,travel,windup,damage,recover,cost)
        local eta=travel(d)+windup
        -- One short lead correction only. The running actor and rotating
        -- head make longer constant-velocity extrapolation unreliable.
        local future=d-clamp(speed*min(eta,.70),-2.5,2.5)
        local contact=travel(future)+windup
        local late=max(0,contact-seconds)
        local exposed=max(0,contact+recover-seconds)
        -- Prefer a prompt hit. Value the extra damage of a drawn slash
        -- only up to .3 s. Never use DPS to legalise a late input.
        local score=contact+cost+.60*late+.24*exposed-clamp((damage-Cost.draw.damage)/245,0,.30)
        p[label]={eta=contact,score=score}
    end
    method("walk",function(x)return max(0,x-reach)/walk end,cut,Cost.cut.damage,.56,.03)
    method("run",function(x)return sheathe(x-edge,rate,false) end,
        draw,Cost.draw.damage,.58,.04)
    method("roll",function(x)return Fit.roll_t[1]+max(0,x-Fit.roll_d[1]-reach)/walk end,
        cut,Cost.cut.damage,.48,roll_penalty)
    local start=Fit.to_stow_t[1]
    method("roll_stow",function(x)
        return start+sheathe(x-Fit.to_stow_d[1]-edge,rate,true)
    end,draw,Cost.draw.damage,.58,roll_penalty+.055)
    local baseline=p.walk.score<=p.run.score and "walk" or "run"
    p.choice=baseline
    for _,k in ipairs({"roll","roll_stow"}) do
        local r=p[k]
        if r and stamina>=.52 and r.eta<=seconds+.08 and r.score+.068<p[p.choice].score
            and (k~="roll_stow" or abs(heading)<=38) and d-speed*.52>5.9 then p.choice=k end
    end
    p.gain=p[baseline].score-p[p.choice].score
    return p
end
local function active(c,o,t)
    return c.config and c.config.input_backend=="gamepad" and ReyTarget.assigned(o) and o.target_id==23
        and o.target_legendary==2 and o.target_profile=="rey_dau" and o.weapon_type==0
        and o.target_found and o.target_unique_index and o.target_object_address and o.in_combat and o.mounted==false
        and o.target_hp and o.target_hp>0 and o.distance and o.distance<33 and (o.health_ratio or 0)>.44
        and o.bearing_deg and o.facing_bearing_deg and not (o.loading or o.ending or o.result
            or o.damage_action or o.wakeup or o.prone or o.guard_active or o.guard_sensor_error or ItemBusy(o)
            or o.gs_sensor_error or o.slinger_aim_active or c.guard_until and c.guard_until>t
            or c.offset_cast or c.charge_until or c.tackle_setup or c.block_carry or c.rescue)
end
local function clear(o)
    local i=o.enemy_intent
    return not (o.ground_escape or o.storm or o.ground_sensor_error or o.beam_risk
        or o.beam_events or o.rail_escape or o.rey_spark_frame or o.roar_frames_left or o.wing_plan
        or o.body_attack_read_error or (o.body_attack_shapes or 0)>0
        or o.hit_forecast and (o.hit_forecast.entry or o.hit_forecast.eta) or o.threat_timeline and o.threat_timeline.phase
        or i and (i.change_requested or i.next_name or i.end_requested)
        or o.exchange and o.exchange.reserve or o.combat_plan and o.combat_plan.prepare)
end
local function target(o)
    local a=o.air_rail
    if a and (a.stage=="rise" or a.stage=="pivot" or a.stage=="shot" and a.left>72) then
        return a.range,o.bearing_deg,"flight"
    end
    local p=o.aim_decision
    local k=p and p.selected or o.aim_kind
    if o.aim_candidate_uid==o.target_unique_index then
        for _,v in ipairs(o.aim_candidates or {}) do
            if v.kind==k and (v.age or 1)<=.18 and v.distance and v.height and v.bearing_deg
                and abs(v.height)<3.75 then
                return sqrt(max(0,v.distance^2-v.height^2)),v.bearing_deg,k
            end
        end
    end
    if (o.head_age or 1)<=.16 and o.head_distance and o.head_bearing_deg and abs(o.head_height or 99)<3.6 then
        return sqrt(max(0,o.head_distance^2-o.head_height^2)),o.head_bearing_deg,"head"
    end
end
local function budget(o,m)
    local a=o.air_rail
    if a then
        if a.left and a.left>72 and o.target_airborne==true then return a.left/68-.15 end
        return
    end
    if migration[m] then return 4 end
    local x=o.exchange
    local frames=o.rey_recovery_frames or x and x.frames
    if m and m:find("Sleep",1,true) then return end
    if not frames or frames<70 or x and (x.stage=="windup" or x.stage=="slam") then return end
    return min(4.5,frames/63+.49)
end

local function ground_clock(o)
    local a=o.air_rail
    local rate=clamp((o.rey_tempo or {}).rate or 63,56,75)
    -- First targetable head samples after the physical fan were seen
    -- at +1.70..2.01 s. This lower bound can never authorize a strike.
    return max(0,a.left/rate)+1.70
end
local function in_flight(model,o,s)
    -- The ground race ends at the next credible guard or evasion.
    -- A sheath can still win without the hunter being able to hit yet.
    local time=model.window
    local future=s.distance-clamp(s.speed*min(1.1,time),-4.4,2.5)
    local gap=max(0,future-3.25)
    local rate=model.sheathe_rate
    local stow=sheathe(gap,rate,false)
    local roll=Fit.to_stow_t[1]+sheathe(gap-Fit.to_stow_d[1],rate,true)
    local turn=abs(s.yaw)*.003
    model.goal,model.ground="flight",ground_clock(o)
    model.run.position,model.roll_stow.position=stow,roll
    for _,k in ipairs({"run","roll_stow"}) do
        local z=model[k]
        z.eta=max(z.eta,model.ground,z.position+Fit.draw_touch[1])
    end
    local gain=stow-roll-turn-.10
    local valid=time>=Fit.to_stow_t[3]+40/rate+.20 and s.distance>=6.6 and gain>.12
        and o.stamina_ratio>=.58 and abs(s.yaw)<=36 and future>7.7
    model.choice=valid and "roll_stow" or "run"
    model.gain=valid and gain or 0
end

function M.observe(c,o,t,m)
    o.approach_cost=nil
    local d,y,k=target(o)
    local last=c.reach_sample
    if not d or not y or not active(c,o,t) then
        c.reach_sample=nil
        if not o.target_found or o.mounted or o.damage_action or o.prone or o.loading then c.closing_path=nil end
        return
    end
    local s={distance=d,yaw=y,kind=k,t=t,uid=o.target_unique_index,speed=0}
    if last and s.uid==last.uid and k==last.kind and t>last.t and t-last.t<.31 then
        local dt=t-last.t
        local delta=last.distance-d
        if dt>=.03 and abs(delta)<3.9 then
            local run=(c.hunter_move=="cMove" or c.hunter_move=="cAimWalk") and Fit.walk[1] or 0
            s.speed=clamp(.58*last.speed+.42*(delta/dt-run),-4,5)
        else s.speed=last.speed end
    end
    c.reach_sample=s
end

local function safe_path(o,t,s,span)
    if abs(s.yaw)>46 or not Terrain.can_roll(o,s.yaw,span) then return false end
    if o.ground_events then return Sky.corridor(o,t,{jaw=min(7,s.distance),yaw=s.yaw}) end
    return true
end

-- Called only for a proposed walking order. The attack, guard, offset,
-- healing, narrow-terrain exit and emergency roll paths get first refusal.
function M.choose(c,o,t,h,m,i,why)
    if not i or i.action~="approach" or i.side_item or i.use_selected or i.from_read
        or i.track_blade or i.wing_step or i.face_step or i.rear_step or i.guard_punish or o.field_route
        or o.front_read and o.front_read.choice or o.gs_route=="keep_drawn" or o.roll_sheathe
        or not active(c,o,t) or not clear(o) or not o.drawn or not free[h]
        or not o.move_action_enabled or not o.gs_flags or o.gs_flags.guard_locked
        or (o.stamina or 0)<48 or t<(c.next_evade or 0) or t<(c.next_close_roll or 0)
        or c.closing_path or o.pursuit and (o.pursuit.block or o.pursuit.reachable) then return i,why end
    local s=c.reach_sample
    if not s or s.t~=t or s.distance<5.9 or s.distance>21 or s.speed>4.5
        or abs(angle(o.facing_bearing_deg+s.yaw-o.bearing_deg))>48
        or abs(angle(s.yaw-(i.move_yaw or o.bearing_deg)))>36 or not safe_path(o,t,s) then return i,why end
    local seconds=budget(o,m)
    if not seconds or seconds<1.43 then return i,why end
    if o.hunter_motion_bank_id==20 and (h=="cAttackToWalk" or h=="cAttackToWalkLater") then
        local bit=GS.measured(o,"dodge")
        if not (bit and (bit.pre or bit.open) or o.cancel_pre_dodge) then return i,why end
    end
    local model=M.score(s.distance,s.speed,o.stamina_ratio,seconds,s.yaw,o.sheathe_rate)
    if not model then return i,why end
    if s.kind=="flight" then in_flight(model,o,s) end
    o.approach_cost=model
    local k=model.choice
    if k=="walk" or k=="run" then
        if k=="walk" and i.sprint and s.distance<7 then
            model.chosen=true
            i.sprint=false
        elseif k=="run" and not i.sprint and s.distance>=6.9 and s.kind~="flight"
            and seconds>=model.run.eta+.28 and model.run.score+.24<model.walk.score
            and not o.target_airborne and (o.stamina_ratio or 0)>.43 then
            if c.melee_focus then i.exit_focus=true
            else
                i.stick,i.sprint=1,true
                if GS.keep_drawn(o,h,i) then return i,why end
            end
            model.chosen=true
            return i,"switch to the faster running draw"
        end
        return i,why
    end
    c.closing_path={uid=s.uid,owner=o.target_object_address,at=t,last=t,route=k,until_at=t+2.1}
    c.next_close_roll=t+2.7
    model.chosen=true
    return c:emit(t,.085,"dodge","roll forward to shorten time to the next hit",
        {direction="forward",move_yaw=s.yaw,duration=.14,steer_degrees=clamp(s.yaw*.55,-17,17),
         close_route=k})
end

-- Movement commands cannot own a future button. Every continuation
-- starts with the actual hunter clip, its permitted transition and the
-- live opening. On a new threat the ordinary defense is free to act.
function M.follow(c,o,t,h,m)
    local q,s=c.closing_path,c.reach_sample
    -- A defensive roll can become a pursuit after the hit has passed.
    -- Compare the remaining cost only: the roll already spent its stamina.
    if not q and s and s.t==t and o.drawn and o.hunter_motion_bank_id==20 and o.hunter_motion_id==60
        and GS.roll(h,60) and (o.hunter_action_frame or 0)>=18 and o.hunter_action_frame<=43
        and s.distance>=6.45 and s.distance<22 and abs(s.yaw)<37 and (o.stamina_ratio or 0)>=.34
        and active(c,o,t) and clear(o) and safe_path(o,t,s,max(.75,Fit.roll_d[1]*(1-o.hunter_action_frame/48))) then
        local left=budget(o,m)
        local f=o.hunter_action_frame
        local d=s.distance-clamp((42-f)*.066,0,1.6)
        local roll_exit=max(0,42-f)/60+sheathe(d-Fit.draw_reach[3]+.35,o.sheathe_rate or 60,true)+Fit.draw_touch[1]
        local keep=max(0,52-f)/60+max(0,d-Fit.cut_reach[3]+.24)/Fit.walk[1]+Fit.cut_touch[1]
        if left and roll_exit+.12<keep and left>=max(1.32,min(2.0,roll_exit-.25)) then
            q={uid=s.uid,owner=o.target_object_address,at=t,last=t,route="roll_stow",rolling=true,
                until_at=t+1.55,keep=keep,exit=s.kind=="flight" and max(roll_exit,ground_clock(o)) or roll_exit,
                ground=s.kind=="flight" and ground_clock(o) or nil}
            c.closing_path=q
        end
    end
    if not q then return end
    local a={route=q.route,age=t-q.at,adopted=q.rolling,roll_exit=q.exit,keep=q.keep,ground=q.ground}
    o.approach_cost=a
    local function cancel(reason)
        a.stop=reason
        c.closing_path=nil
    end
    if t<q.last or t-q.last>.28 or t>=q.until_at or q.uid~=o.target_unique_index
        or q.owner~=o.target_object_address or not active(c,o,t) or not clear(o) or not s or s.t~=t
        or (o.stamina_ratio or 0)<.21 or not o.hunter_action_frame then return cancel("changed") end
    q.last=t
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    local roll=o.drawn and o.hunter_motion_bank_id==20 and id==60 and GS.roll(h,id)
    local stow=h=="cWpDodgeOff" and o.hunter_motion_bank_id==20 and id==4
    local left=budget(o,m)
    if not roll and not stow then
        if not q.rolled and t-q.at<.24 and free[h] then return nil,"verify the forward roll" end
        return cancel(q.rolled and "next_action" or "no_roll")
    end
    q.rolled=true
    a.distance,a.yaw,a.window=s.distance,s.yaw,left
    -- ca85c7 L5726: checking a second complete roll at f13 reached
    -- across the opposite ledge even though the remaining roll did not.
    local span=roll and max(.75,Fit.roll_d[1]*(1-f/48)) or 1.65
    if not left or not safe_path(o,t,s,span) then return cancel("no_line") end
    if stow then
        if o.drawn==false and f>=40 then return cancel("draw_ready") end
        if f>63 or left<.40 or s.distance<2.1 then return cancel("exit") end
        a.choice="stow_steer"
        return c:emit(t,.085,"approach","track the target through rolling sheath",
            {move_yaw=s.yaw,duration=.16,sprint=s.distance>5.8,steer_degrees=clamp(s.yaw*.48,-15,15)})
    end
    if q.route=="roll_stow" and s.distance>5.8 then
        local w=Defense.window(h,id,"sheathe")
        local bit=GS.measured(o,"sheathe")
        local wait=max(0,w[2]-f)
        if f>w[3] or left<(wait+57)/60 then return cancel("too_late") end
        if f<w[1] then return nil,"wait for rolling sheath window" end
        if not bit or bit.index~=4 or not (bit.open or bit.pre) then
            if f<=w[2] then return nil,"verify live sheath bit" end
            return cancel("no_sheath_bit")
        end
        a.choice="roll_stow"
        return c:emit(t,.061,"approach","sheathe inside the forward roll",
            {sprint=true,duration=.205,move_yaw=s.yaw,close_route="roll_stow",
             steer_degrees=clamp(s.yaw*.5,-14,14)})
    end
    if q.route=="roll_stow" and s.distance>=2.1 and s.distance<=5.95
        and abs(s.yaw)<25 and left>=1.65 and f<53 and s.kind~="flight" then
        local delay,route=GS.shoulder(o,h)
        if delay and route=="roll_tackle" then
            c.closing_path=nil
            c.roll_entry=c.hunter_since
            a.choice="roll_tackle"
            return c:emit(t,.142,"tackle","close from the roll into the shoulder window",
                {tackle_source=route,duration=.115,track_blade=true,blade_yaw=clamp(s.yaw*.72,-18,18)})
        end
        if f<37 then return nil,"wait for shoulder cancel" end
    end
    if f>=45 then return cancel("free") end
    return nil,"finish repositioning inside the roll"
end
return M
