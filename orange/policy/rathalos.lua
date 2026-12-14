-- Rathalos only. Never infer a Rey attack from a shared animation number.
local Rules=require("orange.policy.rules")
local number,draw_directions=Rules.number,Rules.draw_directions
local M={}

-- These are bank-2 leaf frames from EM0002's own ShellCreate tracks, not
-- timestamps on the preceding bank-50 blending trees. The straight shells
-- have native speed 38. The two beams use speeds 50 and 20 respectively.
local fire_release = {
    [37]={5}, [76]={22}, [81]={22}, [100]={128}, [131]={14}, [201]={45},
    [121]={28}, [372]={28}, [306]={143},
    [357]={33,115}, [358]={33,115}, [361]={40}, [362]={40},
    [405]={35,114}, [425]={35,114}, [407]={41}, [427]={41},
}
-- body ID -> first active frame, last active frame, observed near-range bound.
-- Paired entries also carry a second entirely separate active interval.
local rathalos_body = {
    [1]={0,35,8}, [141]={0,30,10}, [151]={0,47,12}, [191]={0,27,9},
    [26]={72,84,11}, [29]={72,84,11}, [27]={0,4,10}, [28]={0,10,10},
    [30]={0,4,10}, [31]={0,10,10}, [108]={13,41,11}, [115]={13,41,11},
    [139]={4,11,10}, [140]={4,11,10}, [166]={0,22,11}, [167]={0,14,11},
    [168]={0,30,11}, [169]={0,30,11}, [211]={30,42,11,64,85},
    [222]={0,22,12}, [224]={0,10,12},
    [277]={0,13,8}, [292]={0,13,8}, [279]={50,57,8}, [294]={50,57,8},
    [181]={109,148,15}, [182]={108,147,15},
    [378]={115,138,13,259,282}, [379]={115,138,13,259,282},
    [380]={115,138,13,259,282}, [381]={115,138,13,259,282},
}
-- Windows observed in the parent tree just before an active-at-entry body
-- clip. 50/124 -> 2/292 and 50/127 -> 2/277 hit before leaf frame 5.
local rathalos_windup = {
    [124]={"cMultiBiteR",25,59,76,9}, [126]={"cMultiBiteR",25,59,79,9},
    [127]={"cMultiBiteL",25,61,80,9},
    [41]={"cDashBite",44,99,110,13},
    [84]={"cVerticalKickFly",125,148,171,12}, [85]={"cVerticalKickFly",125,148,171,12},
    [111]={"cBackStepBreathTakeOff",45,66,83,18}, [113]={"cBackStepBreathTakeOff",45,66,83,18},
}

local rathalos_names = {}
local function rath_family(fragment, ...)
    for _, id in ipairs({...}) do rathalos_names[id] = fragment end
end
rath_family("BackStepBreathTakeOff",37); rath_family("BackStepBreathFly",100)
rath_family("cBreathAttack",76,81,131); rath_family("GlideBreath",201)
rath_family("FlameBreath",121,372); rath_family("FireBurnerLandingStart",306)
rath_family("BandBreath",357,358,361,362,405,425,407,427)
rath_family("Bite",1,151,191,277,292,279,294); rath_family("ScratchFly",141)
rath_family("JumpStomp",26,29,27,28,30,31); rath_family("Kick",108,115,139,140,166,167,168,169,211,222,224)
rath_family("TailAttackLFly",181); rath_family("TailAttackRFly",182)
rath_family("DoubleTurnTailAttack",378,379,380,381)

local function fire_window(obs, move)
    if not move or not move:match("^generic%.") or not number(obs.action_frame) then return end
    if obs.target_anatomy ~= "rathalos" and not (type(obs.action_name) == "string"
        and obs.action_name:match("^app%.Em0002_00Action[%.%+]")) then return end
    local id, frame = obs.motion_id, obs.action_frame
    if not number(id) then return end
    if obs.motion_bank_id == 50 then
        local lead = rathalos_windup[id]
        if lead and move:find("generic." .. lead[1],1,true)==1 and frame >= lead[2] and frame <= lead[4] then
            return {window={lead[3],lead[4]}, phase=1, body=not move:find("Breath"), reach=lead[5]}
        end
        -- Move across the target line without committing a roll or a long
        -- slash when the hunter can already see the fireball lead-in.
        if ((id >= 54 and id <= 57 and move == "generic.cBreathAttack")
            or (id == 50 and move == "generic.cFlameBreathFly")
            or ((id == 61 or id == 62) and move == "generic.cBreathAttackFly")) and frame >= 22 then
            return {window={math.huge,math.huge}, phase=0, reach=34}
        end
        if ((id == 79 or id == 82) and move:find("ForwardShortKick",1,true))
            or ((id == 64 or id == 65) and move == "generic.cScratchFly")
            or ((id == 90 or id == 91 or id == 93) and move == "generic.cBite") then
            return {window={math.huge,math.huge}, phase=0, body=true, reach=10}
        end
        return
    end
    if obs.motion_bank_id ~= 2 then return end
    local family = rathalos_names[id]
    if not family or not move:find(family,1,true) then return end
    local releases = fire_release[id]
    if releases then
        local second = releases[2] and frame > (releases[1]+releases[2])/2
        local release = releases[second and 2 or 1]
        local mouth = math.max(0, obs.distance - 4)
        if number(obs.head_axis_along) and number(obs.head_axis_offset) then
            mouth = math.sqrt(obs.head_axis_along^2 + obs.head_axis_offset^2)
        end
        local speed = 38
        if id == 121 or id == 372 then speed, mouth = 50, math.max(mouth, obs.distance-2) end
        if id == 306 then speed = 20 end
        local travel = math.max(2, math.min(32, 60*mouth/speed))
        local impact = release + travel
        -- A ten-frame lead on the moving stream covers the dispatch/readback
        -- delay: d9dcf3 sampled 2/121 f30 immediately before the hit at f40.
        local lead = (id == 121 or id == 372) and 10 or 8
        local start = math.max(release-3, impact-lead)
        local finish = impact + (id == 306 and 32 or 14)
        -- 8c726e f73: a one-tick gap between two shots prompted Shift,
        -- leaving the hunter in cWpDodgeOff at the next impact. Continue
        -- crossing with the blade out until the next projectile takes over.
        if releases[2] and not second and frame>finish and frame>=releases[2]-45
            and obs.targeting_player~=false and number(obs.head_axis_offset)
            and obs.head_axis_offset<=12 then
            return {window={math.huge,math.huge},phase=1,reach=40}
        end
        if frame >= release-43 and frame <= finish then
            return {window={start,finish}, phase=second and 2 or 1, reach=id==306 and 46 or 40}
        end
        return nil, true
    end
    local b = rathalos_body[id]
    if b then
        local second = b[4] and frame > (b[2]+b[4])/2
        local first, last = second and b[4] or b[1], second and b[5] or b[2]
        local lead_frames = (id==181 or id==182 or b[4]) and 85 or 33
        if frame >= first-lead_frames and frame <= last+6 then
            local roll = math.max(0, first-6)
            -- 26/29 go straight into a second ground collision. The four
            -- b054e0 knockbacks are at 27/28/31 f1–14, after takeoff f75–82.
            if id == 26 or id == 29 then roll = 76 end
            if id == 151 then
                -- d9dcf3: close contact f18. In 8c726e at f13 the live
                -- shape was still 5.63 m away. The dash arrived at f30.
                roll = 10
                if obs.distance>8.25 and number(obs.body_attack_distance)
                    and obs.body_attack_distance>4.5 then roll=19 end
            end
            return {window={roll,last+4}, phase=second and 2 or 1, body=true, reach=b[3]}
        end
        return nil, true
    end
end

-- A 2/425 projectile was still in flight when the monster switched to
-- 2/427. At 56 m the hunter stopped to mount and got hit (8c726e 191.8s).
-- Cross the line through the estimated arrival, including the clip change.
local function distant_volley(self,obs,now,move)
    if not obs.target_unique_index or obs.mounted or obs.distance<25 or obs.distance>90
        or not number(obs.bearing_deg) or obs.target_anatomy~="rathalos" then
        self.volley=nil
        return
    end
    local v=self.volley
    if v and (v.uid~=obs.target_unique_index or now>v.until_at) then v=nil end
    local id,f=obs.motion_id,obs.action_frame
    if move and move:find("BandBreath",1,true) and obs.motion_bank_id==2
        and rathalos_names[id]=="BandBreath" and number(f) and obs.targeting_player~=false then
        local distance=math.max(0,obs.distance-4)
        if number(obs.head_axis_along) and number(obs.head_axis_offset) then
            distance=math.sqrt(obs.head_axis_along^2+obs.head_axis_offset^2)
        end
        for _,frame in ipairs(fire_release[id]) do
            local left=(frame-f)/60
            local arrive=left+distance/38
            if left<=.65 and arrive>=-.1 then
                v=v or {side=self.side,uid=obs.target_unique_index,until_at=now}
                v.until_at=math.max(v.until_at,now+arrive+.14)
            end
        end
    end
    self.volley=v
    if not v then return end
    obs.volley_seconds_left=v.until_at-now
    if now<(v.next_at or 0) then return nil,"crossing volley" end
    v.next_at=now+.17
    self.charge_until=nil
    local angle=obs.bearing_deg+(v.side=="left" and -90 or 90)
    local direction=draw_directions[math.floor((angle+22.5)/45)%8+1]
    local movement={direction=direction,sprint=obs.drawn==false and (obs.stamina_ratio or 1)>.18,duration=.32}
    if movement.sprint and self.hunter_move=="cDash" and (obs.health_ratio or 1)<=.55 then
        self:add_side_item(movement,obs,self:heal_item(obs,now,true),now)
    end
    return self:emit(now,.17,"strafe","cross distant fire volley",movement)
end

M.fire_release=fire_release
M.rathalos_names=rathalos_names
M.fire_window=fire_window
M.distant_volley=distant_volley
return M
