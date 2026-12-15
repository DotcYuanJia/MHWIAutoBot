-- Observed motion boundaries, in enemy animation frames. These describe
-- opportunities to start a reversible action, not immunity or a stun.
local prior=require("orange.instinct_priors")
local Evidence=require("orange.policy.evidence")
local Target=require("orange.rey_target")
local W={}
local min,max=math.min,math.max
local function either(i,a,b) return i==a or i==b end
local second={cToSlashLeftDoubleSecond=87,cToSlashRightDoubleSecond=86}
local first={cSlashLeftDouble=86,cSlashRightDouble=87}
local hooks={cHook=true,cHookLeftWing=true,cHookRightWing=true}
local landing={cToBladeGlideFromGroundToGroundAttack=true,cBladeGlideToGround=true,cBladeGlideFromGlideToGround=true}
local function finish(o,low,high,fallback)
    local v=o.motion_leaf
    return v and v.bank==2 and v.tree_end and v.tree_end>=low and v.tree_end<=high and v.tree_end or fallback
end
-- Contact family, frames until its first physical contact. No projectile
-- may select a shoulder/offset by being in the same time range.
local startup={
    cStungun={102,1}, cTailSlam={106,8}, cTailSwing={101,3},
    cHook={72,6}, cHookLeftWing={73,6}, cHookRightWing={73,6}, cTurningBite={73,12},
    cSlashLeftDouble={122,2}, cSlashRightDouble={122,2},
    cToSlashLeftDoubleSecond={115,2},cToSlashRightDoubleSecond={115,2},
    cBladeSlam={119,9}, cBladeSwingFly={126,5},cBladeSwing={91,5},
    cBladeGlideFromGroundToGround={106,7},cBladeGlideFromGround={106,7},
    cRailgunShortRange={112,"beam"},cRailgunMiddle={101,"beam"},cRailgun={182,"beam"},
    cRailgunPetitDouble={98,"beam"},cRoar={117,4}
}
local function zone(o)
    local p,r,h=o.player_position,o.target_position,o.head_position
    if not p or not h or not r or (o.head_age or 1)>.2 then return end
    local dx,dz=h.x-r.x,h.z-r.z
    local n=math.sqrt(dx*dx+dz*dz)
    if n<1.5 then return end
    local x=((p.x-r.x)*dx+(p.z-r.z)*dz)/n
    return x< -1.1 and "rear" or x>1 and "front" or "side"
end
W.zone=zone
function W.enabled(c,o)
    return c.config and c.config.input_backend=="gamepad" and c.config.instinct~=false
        and o.quest_asset_id=="650002" and o.target_id==23 and o.target_legendary==2
        and o.target_profile=="rey_dau" and Target.assigned(o) and o.target_found and o.rey_tempo
        and o.weapon_type==0 and o.playing and o.mounted==false and o.in_combat
        and o.target_unique_index and o.target_object_address and (o.target_hp or 0)>0
end

-- One vote per observed change, in the hunter's actual position when
-- it happened. Do not learn across rides, lost samples or replacement.
function W.observe(c,o,t,m)
    o.instinct=nil
    if not m or not W.enabled(c,o) or (o.distance or 99)>18 then
        c.intent_last,c.instinct_run,c.instinct_route=nil,nil,nil
        return
    end
    local a=c.intent_last
    if a and a.m~=m and a.key and t>a.t and t-a.t<=.30 and a.uid==o.target_unique_index
        and a.owner==o.target_object_address and not m:find("Damage") and not m:find("Dying") then
        local learned=c.intent_votes or {}
        local row=learned[a.key] or {}
        row[m]=(row[m] or 0)+1
        learned[a.key],c.intent_votes=row,learned
    end
    local z=zone(o)
    c.intent_last={m=m,t=t,uid=o.target_unique_index,owner=o.target_object_address,
        key=z and o.distance<=14 and m.."/"..z or nil,zone=z}
end

-- A live engine request outranks position-conditioned observations.
-- Return the next contact's expected startup, never add it to a
-- confirmed hitbox deadline and never use it to mask a real event.
local function predict(c,o,t,m,rate)
    local request=Evidence.request(o.enemy_intent,t)
    if request and request~=m and startup[request] then
        return request,1,startup[request][1]/rate,"request"
    end
    local last=c.intent_last
    local key=last and last.key
    local base=key and prior[key]
    local fresh=key and c.intent_votes and c.intent_votes[key]
    local best,votes,total,sum=nil,0,0,0
    local function add(k,n)
        total,sum=total+n,sum+n*(startup[k] and startup[k][1] or 76)
        if n>votes or n==votes and k<(best or k) then best,votes=k,n end
    end
    if base then for k,n in pairs(base) do add(k,n+(fresh and fresh[k] or 0)) end end
    if fresh then for k,n in pairs(fresh) do if not base or not base[k] then add(k,n) end end end
    local next_time=(sum+2*78)/(total+2)/rate
    return best,votes/(total+2),min(1.62,max(.83,next_time)),total
end

-- Windups and intervals between attacks. An imminent melee counter
-- belongs to the existing offset solver; the plan can instead turn,
-- precharge from a prior cut, or take an early running draw.
function W.lead(o,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not i or not f or not o.rey_tempo then return end
    local frames,set
    if b==50 then
        if m=="cBladeSlam" and either(i,315,316) then frames,set=finish(o,110,143,119),9
        elseif m=="cTailSlam" and either(i,280,281) then frames,set=finish(o,37,52,44)+63,8
        elseif m=="cStungun" and either(i,175,176) then frames,set=finish(o,62,78,68)+32,1
        elseif hooks[m] and i>=261 and i<=266 then frames,set=finish(o,35,66,44)+27,6
        elseif m=="cTurningBite" and either(i,201,202) then frames,set=finish(o,43,78,50)+20,12
        elseif (first[m] or second[m]) and either(i,179,180) then frames,set=finish(o,30,53,37)+80,2
        elseif m=="cBladeSwingFly" and either(i,183,184) then frames,set=finish(o,41,65,48)+76,5
        elseif m=="cRailgun" and either(i,151,152) then frames,set=finish(o,66,102,76)+108,"beam"
        elseif m=="cToRailgunAttack" and i>=163 and i<=166 then frames,set=111,"beam"
        elseif m=="cRailgunMiddle" and either(i,246,247) then frames,set=101,"beam"
        elseif m=="cRailgunShortRange" and either(i,355,356) then frames,set=108,"beam"
        elseif (m=="cBladeGlideFromGroundToGround" or m=="cBladeGlideFromGround")
            and either(i,212,213) then frames,set=finish(o,38,72,45)+64,7 end
    elseif b==2 then
        if m=="cTailSwing" and either(i,187,188) and f<225 then frames,set=f<125 and 101 or 174,f<125 and 3 or 15
        elseif m=="cTailSlam" and either(i,256,257) then frames,set=63,8
        elseif m=="cStungun" and either(i,78,79) then frames,set=32,1
        elseif hooks[m] and either(i,225,226) then frames,set=27,6
        elseif m=="cTurningBite" and either(i,128,129) then frames,set=21,12
        elseif i==second[m] or i==first[m] then frames,set=80,2
        elseif m=="cRailgunShortRange" and either(i,363,364) then frames,set=61,"beam" end
    elseif b==4 and m=="cRoar" and i==1 then frames,set=117,4 end
    if frames and f<frames then return (frames-f)/o.rey_tempo.rate,set end
end

local function recovery(o,m)
    local b,i,f=o.motion_bank_id,o.motion_id,o.action_frame
    if not f or not i then return end
    if b==2 then
        if second[m]==i and f>=108 then return 334,"double" end
        if first[m]==i and f>=112 then return 136,"link" end
        if m=="cBladeSwingFly" and either(i,96,99) and f>=32 then return 362,"fly" end
        if (m=="cBladeSwing" or m=="cBladeSwingFromGlide") and either(i,96,99) and f>=35 then return 164,"wing" end
        if m=="cTailSlam" and either(i,256,257) and f>=76 then return 267,"tail" end
        if m=="cTailSwing" and either(i,187,188) and f>=225 then return 350,"tail" end
        if hooks[m] and either(i,225,226) and f>=42 then return 80,"hook" end
        if m=="cTurningBite" and either(i,128,129) and f>=32 then return 98,"bite" end
        if m=="cBladeSlam" and either(i,301,302) and f>=16 then return 58,"slam" end
        if landing[m] then
            if either(i,151,152) and f>=48 then return 143,"land" end
            if either(i,153,154) then return 81,"land" end
        end
        if m=="cToRailgunAttack" and either(i,46,47) then return 240,"shot" end
        if m=="cToRailgunBackStepAttack" and either(i,248,249) and f>34 then return 325,"shot" end
        if m=="cToRailgunFly" and either(i,64,65) and f>44 then return 320,"shot" end
    elseif b==50 then
        -- The dash can branch before the blended leaf reaches its end.
        -- Read the final stride, then spend the successor's windup.
        if m=="cDash" and i>=19 and i<=21 and f>=24 then
            local edge=(o.motion_leaf or {}).tree_end
            if edge and edge>f and edge<=130 then return min(edge,f+14),"dash" end
            return f+4,"dash"
        end
        if m=="cToRailgunAttack" and i>=163 and i<=166 and f>=150 then return 660,"shot" end
        if m=="cRailgunMiddle" and either(i,246,247) and f>134 then return 175,"middle" end
    elseif b==4 then
        if m=="cRoar" and i==1 and f>=130 then return 284,"roar" end
        if m=="cRoarShort" and either(i,63,64) and f>42 then return 182,"short_roar" end
    elseif b==3 then
        if m=="cDamageMax" and i>=6 and i<=11 then return 202,"stagger" end
        if m=="cDamageQuicksand" and i==116 then return 265,"quicksand" end
    end
end

function W.read(c,o,t,m)
    local rate=o.rey_tempo and o.rey_tempo.rate
    if not rate or rate<30 or rate>100 then return end
    local finish,kind=recovery(o,m)
    if finish and finish>o.action_frame then
        local left=(finish-o.action_frame)/rate
        local next_,conf,lead,n=predict(c,o,t,m,rate)
        if kind=="link" then
            next_=m=="cSlashRightDouble" and "cToSlashRightDoubleSecond" or "cToSlashLeftDoubleSecond"
            conf,lead,n=1,112/rate,"chain"
        end
        return {phase="after",kind=kind,left=left,contact=left+lead,next=next_,prob=conf,n=n,
            set=next_ and startup[next_] and startup[next_][2],zone=c.intent_last and c.intent_last.zone}
    end
    local left,set=W.lead(o,m)
    if left then return {phase="before",kind=m,left=left,contact=left,set=set,zone=c.intent_last and c.intent_last.zone} end
end
return W
