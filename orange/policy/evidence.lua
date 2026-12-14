-- Statistical hints can prepare positioning. Reserving the next action
-- requires support across hunts. Runtime contact and command checks live
-- in their own stages and do not depend on these sample counts.
local E={}
function E.supported(wins,n,sources)
    return type(n)=="number" and n>=12 and type(sources)=="number" and sources>=3
        and type(wins)=="number" and wins<=n and wins*10>=7*n
end

local responses={
    hook={hook="opposite_hook"},
    bite={burst="short_rail"},
    middle={middle="second_rail",burst="short_rail"},
    slam={pass="glide",burst="short_rail"},
    pair_air={wing_end="wing"}
}
function E.reserve(p)
    if not p or p.source~="prior" then return end
    local family=responses[p.family]
    local choice=family and family[p.first]
    local votes=p.votes
    if p.family=="sweep_end" and (p.first=="slam" or p.first=="burst") then
        choice="slam_or_rail"
        if p.second~=p.first and (p.second=="burst" or p.second=="slam") then
            votes=(votes or 0)+(p.votes2 or 0)
        end
    end
    if not choice then return end
    if E.supported(votes,p.count,p.sources) then return choice end
    return nil,choice
end

-- A committed next-action request overrides all statistical priors.
function E.request(q,t)
    if q and q.change_requested and q.sample_at and t>=q.sample_at and t-q.sample_at<=.11
        and type(q.next_name)=="string" then
        return q.next_name:match("^app%.Em0156_00Action[%.%+](c[%w_]+)$")
    end
end
function E.changing(q)
    return q and (q.change_requested or q.end_requested or q.next_name)
end
-- Share the same committed follow-up list between short cuts and
-- concentration inputs. Advisory hints never consume this window.
function E.hold(x)
    local r=x and x.reserve
    return r=="opposite_hook" or r=="short_rail" or r=="glide" or r=="second_tail"
end
return E
