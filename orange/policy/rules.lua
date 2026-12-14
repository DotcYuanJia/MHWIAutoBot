-- Scalar validation and eight camera-relative input sectors.

local M={}

local function number(v)
    return type(v) == "number" and v == v and math.abs(v) < math.huge
end

local draw_directions = {"forward", "forward_right", "right", "back_right", "back", "back_left", "left", "forward_left"}

M.number=number
M.draw_directions=draw_directions
return M
