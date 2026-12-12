-- Great Sword route arbitration. Every duration is relative to an observed
-- clip, not to the last simulated key. Track bits describe opportunities;
-- only tested input routes can produce a tackle, guard or step here.
local Defense=require("orange.gs_defense")
local P={}
local abs,min,max=math.abs,math.min,math.max
local charging={cCharge=true,cStrongCharge=true,cSpiritCharge=true}
local rolls={[60]="cDodgeFront",[61]="cDodgeLeft",[62]="cDodgeRight",[63]="cDodgeBack"}
local hold_guard={
    [213]={"cVerticalSlash",61,80},[237]={"cStrongVerticalSlash",99,124},
    [217]={"cTackle",43,58},[279]={"cTackle",43,58},[280]={"cTackle",43,58},
}
local steps={cVerticalSlash={213,62,80},cStrongVerticalSlash={237,81,124},
             cSpiritVerticalSlash2={248,184,219}}
local idle={cIdle=true,cIdleTurn=true,cMove=true,cMoveStop=true,cAimIdle=true,cAimWalk=true,
    cAimWalkStop=true,cAttackToWalk=true,cAttackToWalkLater=true}
-- Body resource 1 only. Never reuse those IDs for shells.
local light={[0]=true,[1]=true,[3]=true,[6]=true,[7]=true,[12]=true,[15]=true}
local guardable={[0]=true,[1]=true,[2]=true,[3]=true,[6]=true,[7]=true,[8]=true,[12]=true,[15]=true}
local function pilot(o)
    return o and o.target_profile=="rey_dau" and o.quest_id==450 and o.target_legendary==2
        and o.target_found and o.target_unique_index and o.weapon_type==0 and o.drawn and o.mounted==false
        and not o.prone and not o.damage_action and not o.loading and not o.ending and not o.result and not o.wakeup
        and (o.health_ratio or 0)>0
end
local function measured(o,route)
    local t=o.gs_tracks
    if not t or t.slot~=0 or t.slots~=3 then return end
    local bit=t[route.."_bits"] or t[route]
    if bit and bit.source=="bits" then return bit end
end
P.measured=measured
function P.roll(h,id)
    return rolls[id] and (h==rolls[id] or h=="cDodge")
end
function P.chain(o,h)
    if h=="cStrongVerticalSlash" then return "spirit" end
    local marker=o.gs_flags or {}
    if h=="cTackle" and marker.tackle_category==2 and marker.tackle_index==17 then return "spirit" end
    return "strong"
end
function P.chain_ready(o,h,route,recovery,opening)
    if not pilot(o) or not o.gs_tracks or not o.gs_flags or o.hunter_motion_bank_id~=20 then return true end
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    if not f or not id then return true end
    local w=Defense.window(h,id,route)
    if not w then return true end
    local bit=measured(o,route)
    local live=bit and (bit.pre or bit.open) or false
    local thought={from=h,id=id,route=route,pre=w[1],switch=w[2],last=w[3],bit=bit and live or nil,
        recovery=recovery}
    o.gs_chain=thought
    local function deny(why) thought.block=why;return false end
    if f<w[1] and not live then return deny("before_pre") end
    if f>w[3] and not live then return deny("closed") end
    if bit and not live and f>w[1]+1.5 then return deny("not_live") end
    if (o.gs_clock or {}).frozen and not live then return deny("hit_stop") end
    if o.storm and o.storm.source=="point" and o.storm.lead>=-.08 and o.storm.lead<=1 then
        return deny("current")
    end
    if o.enemy_intent and (o.enemy_intent.change_requested or o.enemy_intent.change_trigger)
        and not opening and not o.weak_damage_action then return deny("changing_attack") end
    if recovery and recovery>0 and not opening then
        -- 096685: tapping into a true charge on the last frame of
        -- recovery left the next two contacts inside uncancellable time.
        local needed=route=="spirit" and 169 or 48
        if recovery<needed then return deny("recovery_too_short") end
    end
    if route=="spirit" and not recovery and not opening and not o.weak_damage_action
        and o.hostile_target_is_player and (o.rey_chain or (o.health_ratio or 0)<.55) then
        return deny("no_finisher_gap")
    end
    thought.allow=true
    return true
end

function P.observe(c,o,h,now)
    o.gs_plan,o.gs_route=nil,nil
    local last=c.blade_observation
    local f,id=o.hunter_action_frame,o.hunter_motion_id
    if not pilot(o) or not f or not id or not h then c.blade_observation=nil;return end
    local sample={name=h,bank=o.hunter_motion_bank_id,clip=id,uid=o.target_unique_index,at=now,frame=f}
    if last and last.name==h and last.bank==sample.bank and last.clip==id and last.uid==sample.uid
        and now>last.at and now-last.at<.18 and f>=last.frame then
        local dt=now-last.at
        local rate=(f-last.frame)/dt
        if rate<10 then
            sample.frozen=(last.frozen or 0)+dt
        elseif rate<=105 then
            sample.rate=last.rate and last.rate*.4+rate*.6 or rate
        end
    end
    c.blade_observation=sample
    o.gs_clock={rate=sample.rate,frozen=sample.frozen}
end
local function frames(o,n)
    local clock=o.gs_clock or {}
    if n<=0 then return 0 end
    local scale=min(1.5,max(.88,60/max(1,clock.rate or 60)))
    -- A frozen strike may resume only after the incoming contact.
    return n*scale+((clock.frozen or 0)>=.047 and 6 or 0)
end
local function afford(o,units,fraction)
    return (o.stamina_ratio or 0)>=fraction and (not o.stamina or o.stamina>=units)
end
local function observed(o,h)
    return (o.hunter_action_name or ""):match("([%w_]+)$")==h
end

-- The game clock for holding R starts at cGuard/cWpSpOn, even when
-- the key was held during the previous animation for several frames.
function P.guard(o,h)
    if not pilot(o) or not observed(o,h) or charging[h] then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    local state=o.gs_flags or {}
    if o.guard_active and h=="cGuard" then return 0,"holding" end
    if state.guard_locked==true or not id or not f or o.hunter_motion_bank_id~=20 then return end
    local w=Defense.window(h,id,"guard")
    local bit=measured(o,"guard")
    if bit and bit.open and (w or idle[h]) then return 3,"live" end
    local r=hold_guard[id]
    if r and r[1]==h and f>=r[2] and f<r[3] then
        return max(3,frames(o,r[3]-f+1)),"hold"
    end
    if w and f<=w[3] and (f>=w[1] or bit and bit.pre) then
        return max(3,frames(o,w[2]-f+1)),bit and bit.pre and "pre" or "track"
    end
    if not w and idle[h] and o.move_action_enabled~=false then return 4,"neutral" end
end

function P.shoulder(o,h)
    if not pilot(o) or not observed(o,h) or not afford(o,25,.22) then return end
    local id,f,b=o.hunter_motion_id,o.hunter_action_frame,o.hunter_motion_bank_id
    if not id or not f then return end
    local kind,action,start,tail
    if charging[h] then
        if b==21 then
            if (h=="cCharge" and (id==10 or id==11)) or (h=="cStrongCharge" and (id==12 or id==13))
                or (h=="cSpiritCharge" and (id==14 or id==15)) then
                return 6,"charge",36
            end
            return
        end
        if b~=20 then return end
        if h=="cCharge" and id==212 then
            if f>=8 then return 6,"charge",36 end
            return
        end
        kind,action,tail="charge",h=="cCharge" and "tackle" or "strong_tackle",36
    elseif b==20 and P.roll(h,id) then
        -- LMB in a drawn roll has a different meaning than RMB in a charge.
        kind,action,tail="roll_tackle","tackle",id==60 and 26 or 20
    elseif b==20 and h=="cSideSlash" and id==214 then
        kind,action,tail="side_tackle","tackle",32
    else
        -- 20/237 has a TACKLE bit. RMB at f56 and f70 both returned
        -- cStrongSideSlash 216. Never count that as an armoured move.
        return
    end
    local w=Defense.window(h,id,action)
    local bit=measured(o,action)
    if not w or f>w[3] or f<w[1] and not (bit and (bit.pre or bit.open)) then return end
    if bit and not bit.open and not bit.pre and f>w[1]+1.5 then return end
    start=max(kind=="roll_tackle" and 3 or 6,frames(o,w[2]-f+2))
    return start,kind,tail
end

local function step_time(o,h)
    local w=steps[h]
    local f=o.hunter_action_frame
    if not w or not f or o.hunter_motion_bank_id~=20 or o.hunter_motion_id~=w[1] or f<w[2]
        or f>=w[3] or o.move_action_enabled==false or abs(o.bearing_deg or 180)>25 then return end
    -- Require the actual 341/345/346 recovery before sending R.
    return 8
end
local function valid_flags(o)
    return o.gs_flags and not o.gs_sensor_error and o.gs_tracks and o.gs_tracks.slot==0
end

function P.keep_drawn(o,h,intent)
    if not pilot(o) or not valid_flags(o) or not intent or not intent.sprint
        or not h or h:find("^cDodge") or h:find("^cWp") then return end
    local m=(o.action_name or ""):match("([%w_]+)$")
    local bank,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not f or not i or not o.distance then return end
    local near=o.distance<32 and (m=="cBladeGlideFromGlide" or m=="cBladeGlideFromGlideToGround"
        or m=="cBladeGlideFromGroundToGround" or m=="cToBladeGlideFromGroundToGroundAttack")
    local shot=o.distance<15 and (m=="cRailgunShortRange" or m=="cToRailgunShortRangeTakeOff")
        and (bank==50 and f>22 or bank==2)
    local shock=o.storm and o.storm.source=="point" and o.storm.lead>=0 and o.storm.lead<.70
    local flight=o.rey_response=="wing_windup" or o.rey_response=="wing_entry"
    if not (near or shot or shock or flight) then return end
    intent.sprint,intent.side_item,intent.item_mode=false,nil,nil
    if intent.action=="sprint" then intent.action="strafe" end
    o.gs_route="keep_drawn"
    return "keep guard available through pending contact"
end

function P.decide(o,h,left,request,source)
    if not pilot(o) or not valid_flags(o) or not h or not observed(o,h) or not left or left<0 or left>46 then return end
    local id,f=o.hunter_motion_id,o.hunter_action_frame
    if not id or not f or not o.hunter_motion_bank_id then return end
    local roar=source=="roar"
    local field=source=="field"
    local body=source=="body"
    local soft=roar or (body and light[request])
    local can_guard=roar or field or body and guardable[request]
    local flags=o.gs_flags
    local guard,origin=P.guard(o,h)
    local shoulder,kind,remaining=P.shoulder(o,h)
    local step=step_time(o,h)
    local dodge=Defense.window(h,id,"dodge")
    local roll=dodge and f>=dodge[1] and f<=dodge[3] and max(3,frames(o,dodge[2]-f+1)) or nil
    local angle=abs(o.facing_bearing_deg or 180)
    local hit=o.hit_forecast
    local front=field or (body and request==12) or (angle<=(roar and 54 or 55)
        and (not body or not hit or not hit.flank and abs(hit.impact_angle or hit.angle or 0)<72))
    local diagnostic={source=source,left=left,request=request,from=h,id=id,frame=f,guard=guard,guard_input=origin,
        shoulder=shoulder,shoulder_kind=kind,roll=roll,step=step,frontal=not not front}
    o.gs_plan=diagnostic
    local function choose(route,delay)
        diagnostic.choice,diagnostic.delay=route,delay
        return route,delay
    end
    if h=="cTackle" and o.hunter_motion_bank_id==20 and (id==217 or id==319 or id==279 or id==280)
        and flags.hyper==true and flags.base_hyper~=false then
        -- 319 feeds into 217 near f18. The clock never restarts at zero.
        diagnostic.armor_left=max(0,39-f)
        if soft and left<=diagnostic.armor_left then return choose("covered",0) end
    end
    if P.roll(h,id) and (flags.no_hit_timer or 0)>0 and flags.no_hit_timer*60>left+2 and soft then
        return choose("evading",0)
    end
    if guard==0 and can_guard then return choose("holding",0) end
    if left<2 then return end
    -- Wait for the protected interval, not just a pre-key change.
    local shield=can_guard and front and afford(o,field and 35 or 25,.21)
    if shield and guard and guard<=left+1 and left<=guard+12 then
        if step and guard>left-1 and step<guard-3 and left>=step+1 then return choose("step",step) end
        return choose("guard",guard)
    end
    if soft and shoulder and shoulder<=left+1 and left<=shoulder+min(remaining,17)
        and (roar or (o.health_ratio or 0)>=.52) and (roar or angle<=78 or request==12)
        and (not o.storm or o.storm.lead>.72 or o.storm.lead<-.08) then
        return choose(kind,shoulder)
    end
    if shield and step and step<=left-1 and left<=32 and (not guard or guard>step) then
        return choose("step",step)
    end
    if shoulder and soft and left>shoulder+17 and charging[h] and (o.health_ratio or 0)>=.52 then
        return choose("prepare",shoulder)
    end
    if shield and guard and origin~="neutral" and left>guard+12 and left<=guard+18 then
        return choose("reserve",guard)
    end
    if body and roll and roll<=left+1 and left<=roll+8 and afford(o,25,.2) then
        return choose("roll",roll)
    end
    diagnostic.choice="fallback"
end

-- Distinguish a tap in a roll from an ordinary attack in both dispatch
-- and feedback, and do not let a tap before the buffer erase a late R.
function P.roll_input(o,h,intent)
    if not pilot(o) or not valid_flags(o) or not intent or intent.action~="attack"
        or o.hunter_motion_bank_id~=20 or not P.roll(h,o.hunter_motion_id) then return end
    local delay,route=P.shoulder(o,h)
    if route~="roll_tackle" or o.storm or o.ground_escape or o.beam_risk or (o.health_ratio or 0)<.45
        or (o.aim_distance or 99)>6 or (o.aim_age or 1)>.18 then return "wait" end
    return route,delay
end
function P.continue_block(o,h,move,now)
    if not pilot(o) or not valid_flags(o) or not h or not h:match("^cGuardReaction")
        or o.guard_active~=true or o.gs_flags.guard~=true or o.gs_flags.guard_locked
        or not afford(o,43,.38) or o.hunter_motion_bank_id~=20 then return end
    local id=o.hunter_motion_id
    if id~=127 and id~=128 and id~=129 and id~=131 then return end
    -- f06b5a, 791.26: a second pulse caused Middle. R expired during
    -- that reaction. The hunter entered GuardEnd four frames before the
    -- new shot, too late to raise the sword again. Extend the held key.
    if move=="cRailgunShortRange" and o.motion_bank_id==2 and (o.motion_id==363 or o.motion_id==364)
        and o.action_frame and o.action_frame>=18 and o.action_frame<=60 and o.distance<=17
        and o.rail_point and o.rail_point_source=="warning" and (o.rail_point_age or 2)<.9 then
        local p=o.player_position
        if p and (p.x-o.rail_point.x)^2+(p.z-o.rail_point.z)^2<=8.25^2 then
            return (71-o.action_frame)/60+.53,"rail"
        end
    end
    local q=o.storm
    if q and q.source=="point" and q.lead>=.02 and q.lead<=.42 then
        return max(.34,q.last-now+.22),"pulse"
    end
end
return P
