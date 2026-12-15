local ReyTarget=require("orange.rey_target")
-- mounted describes the Seikret. While clinging to a monster it is false.
-- Match the hunter action, including the weapon attack and airborne exit
-- in other motion banks. Do not feed those frames to ground navigation.
local Flow=require("orange.policy.flow")
local M={}

function M.step(c,o,t,ctx)
    local h=ctx.hunter_move
    local ongoing=h and h:match("^cBattleRide")
    if not ongoing then
        if c.on_monster then c.on_monster,c.next_input=nil,0 end
        return Flow.next
    end
    if not c.on_monster then
        c.charge_until,c.charge_action,c.ordinary_charge,c.finisher=nil,nil,nil,nil
        c.closing_path,c.guard_until,c.tackle_setup,c.offset_cast=nil,nil,nil,nil
        c.on_monster=true
        return c:emit(t,.18,"release","neutral on monster mount")
    end
    if not (ReyTarget.assigned(o) and o.weapon_type==0 and o.target_profile=="rey_dau"
        and o.mounted==false and o.target_found and o.playing and (o.target_hp or 0)>0)
        or o.loading or o.ending or o.failed or o.hunter_motion_bank_id~=16
        or t<c.next_input then return nil,"monster ride transition" end
    if h=="cBattleRideDamageLow" then
        return c:emit(t,.47,"ride_brace","brace during mounted recoil",{duration=.38})
    end
    if h=="cBattleRideStart" then
        return c:emit(t,.45,"ride_knife","mounted knife without directional input",{duration=.095})
    end
    if h=="cBattleRideMove" then
        return c:emit(t,.36,"ride_weapon","mounted weapon input",{duration=.105})
    end
    return nil,"let mounted attack or landing finish"
end
return M
