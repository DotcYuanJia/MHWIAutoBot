-- Inventory, retry limits and item receipts. No movement or attack selection.
local Rules=require("orange.policy.rules")
local number=Rules.number
local M={}
local Stow=require("orange.stow")

local mobile_actions = {cIdle = true, cRun = true, cRunStop = true, cWalk = true, cDash = true}

-- A delayed pouch acknowledgement blocks another item, not a legal
-- melee response. Keep real item animations and unknown states protected.
local quick_healing={max_potion=true,ancient_potion=true,dust_of_life=true,lifepowder=true}
local drinks={potion=true,mega_potion=true}
function M.busy(o)
    if not o.item_pending then return false end
    local name=o.pending_item_name
    local h=(o.hunter_action_name or ""):match("([%w_]+)$")
    if not (drinks[name] or quick_healing[name]) or not h or h:match("^cUseItem") or o.mounted then return true end
    if o.drawn==true and o.weapon_type==0 then return false end
    return not (o.move_action_enabled and (mobile_actions[h] or h=="cDashStop" or h=="cMove" or h=="cMoveStop"))
end

function M:can_use(obs, item, now)
    if obs.item_pending or self.radial_queue or now < (self.next_item or 0) or (Stow.lock(obs) or 0)>0 then return false end
    local inventory = obs.inventory or {}
    if not (number(inventory[item]) and inventory[item] > 0) then return false end
    if self.config.items and self.config.items[item] == false then return false end
    local miss=self.unverified and self.unverified[item]
    if miss and miss.count==inventory[item] and miss.failures>=2 then return false end
    local quick=self.missed_on_foot and self.missed_on_foot[item]
    if quick and not obs.mounted and quick.count==inventory[item] and now<quick.after then return false end
    local retry = self.retries[item]
    return not retry or retry.count ~= inventory[item] or now >= retry.after
end

-- In 4ab79d the GUI accepted both powders, but their pouch counts never
-- fell. Avoid alternating two four-second timeouts at critical HP. This
-- applies only to the same unchanged stack and resets on a new hunt.
function M:powder_receipt(job,left,consumed)
    -- Acknowledging a GUI request is not the same as using the stack.
    -- Stop alternating two unanswered four-second requests during a
    -- retreat. Mounted use still works independently of the foot path.
    if (job.name=="max_potion" or job.name=="ancient_potion")
        and self.config and self.config.input_backend=="gamepad" and job.at then
        self.missed_on_foot=self.missed_on_foot or {}
        if consumed or left~=job.count then
            self.missed_on_foot[job.name]=nil
        elseif job.mounted==false and number(left) then
            self.missed_on_foot[job.name]={count=left,after=job.at+60}
        end
        return
    end
    if job.name~="dust_of_life" and job.name~="lifepowder" then return end
    if not number(left) or not number(job.count) then return end
    self.unverified=self.unverified or {}
    local previous=self.unverified[job.name]
    if consumed or left~=job.count then self.unverified[job.name]=nil;return end
    local misses=previous and previous.count==left and previous.failures or 0
    self.unverified[job.name]={count=left,failures=misses+1}
end

local function item_mode(item) return drinks[item] and "drink" or "quick" end

function M:reserve_item(obs, item, now)
    local count = obs.inventory[item]
    local last = self.retries[item]
    -- Give the animation time to finish. A dispatch cannot establish consumption.
    local tries = last and last.count == count and last.tries + 1 or 1
    self.retries[item] = {count = count, tries = tries, after = now + (tries >= 2 and 30 or 6)}
    self.next_item = now + 0.45
end

function M:use(obs, item, now)
    self:reserve_item(obs, item, now)
    return {action = "use_item", item = item, item_mode = item_mode(item)}, item
end

function M:item_dispatched(item, now)
    -- ecaab1: mega potion HP continued to rise more than two seconds after
    -- use. This clock suppresses *another item*; the hunter can still act.
    self.next_item = now + (drinks[item] and 2.8 or 0.85)
    self.drink_walk_until = drinks[item] and self.next_item or nil
end

-- A rejected game request (for example while standing up) did not consume the item.
function M:item_rejected(item, now)
    local retry = self.retries[item]
    if retry then retry.after = now + 0.45 end
    self.next_item = now + 0.35
end

function M:heal_item(obs, now, quick_only)
    if not number(obs.health_ratio) or obs.health_ratio <= 0 or obs.health_ratio > 0.68 then return nil end
    if obs.target_profile=="rey_dau" then
        if not quick_only and self.config.input_backend=="gamepad" and self.missed_on_foot
            and next(self.missed_on_foot) and self:can_use(obs,"mega_potion",now) then return "mega_potion" end
        local low = obs.health_ratio < .43
        local choices = low and {"max_potion","ancient_potion","dust_of_life","lifepowder"}
            or {"dust_of_life","lifepowder","max_potion","ancient_potion"}
        for _,k in ipairs(choices) do
            if self:can_use(obs,k,now) then return k end
        end
    end
    if quick_only then return self:can_use(obs, "max_potion", now) and "max_potion" or nil end
    local healing = obs.health_ratio < 0.43 and {"max_potion", "mega_potion", "potion"}
        or {"mega_potion", "potion", "max_potion"}
    for _, item in ipairs(healing) do
        if self:can_use(obs, item, now) then return item end
    end
end

function M:add_side_item(movement, obs, item, now)
    if item and not (drinks[item] and movement.sprint) then
        self:reserve_item(obs, item, now)
        movement.side_item, movement.item_mode = item, item_mode(item)
    end
    return movement
end

M.drinks=drinks
M.quick_healing=quick_healing
M.mobile_actions=mobile_actions
return M
