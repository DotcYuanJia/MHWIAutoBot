local Reach=require("orange.reachability")
local Landing=require("orange.landing")
local M={}
local weak={open_wound=true,active_head=true,active_weak_point=true}
local function equal(a,b)return a and b and a.kind==b.kind and a.index==b.index end

-- Pure comparison. Neither sensor selection, charge state, nor input timers
-- are changed. Only compare points from one sample for the assigned enemy.
function M.compare(o,hunter,recovery,hit)
    local old=Reach.check(o,Reach.original(o),hunter,recovery,hit)
    local set=o.aim_candidates
    if not set or type(set)~="table" or o.aim_candidate_uid~=o.target_unique_index
        or not o.target_found or not o.target_unique_index or o.target_unique_index<0
        or o.weapon_type~=0 or o.mounted or (o.aim_age or 0)>.2 then return old end
    local best,score,steady,stable
    local path=Landing.read(o,Landing.horizon(o,hunter))
    local count,ready=0,0
    local reasons={}
    for _,part in ipairs(set) do
        local r=Reach.check(o,part,hunter,recovery,hit)
        if r then
            count=count+1
            if r.reachable then
                ready=ready+1
                -- Give the committed, still-valid point preference within
                -- its class. A farther weak point never excludes a legal cut.
                local value=(weak[r.kind] and 50 or 0)+(equal(r,old) and 14 or 0)
                    +(r.kind=="head" and 4 or 0)-math.abs(r.lateral)-r.distance*.25
                r.prediction=Landing.point(path,r)
                local p=r.prediction
                if p and p.aligned and (not steady or value>stable) then steady,stable=r,value end
                if not best or value>score then best,score=r,value end
            else
                reasons[r.reason]=(reasons[r.reason] or 0)+1
            end
        else reasons.stale=(reasons.stale or 0)+1 end
    end
    -- Keep navigation on the original point unless another is already
    -- in reach. Preserve the existing destination if all points fail.
    best=best or old
    if not best then return old end
    local static=best
    -- Require two measured paths and two legal attacks. Never chase a
    -- predicted weak spot at the expense of a currently reachable point.
    if steady and best.prediction and best.prediction.leaving then best=steady end
    local report={original=o.aim_kind,original_index=o.aim_index,original_ready=old and old.reachable or false,
        original_block=old and old.reason,selected=best.kind,index=best.index,ready=best.reachable,
        changed=not equal(best,old),available=ready,total=count,blocked=reasons,
        route=best.route,distance=best.distance,relative=best.relative,bearing=best.bearing_deg,
        prediction=best.prediction,static=static.kind,reranked=static~=best}
    return old,best,report
end
return M
