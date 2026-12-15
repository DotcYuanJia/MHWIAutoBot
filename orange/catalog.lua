local Catalog = {}
local pilot = {asset_id="600100", title="A Silent Flash", title_zh="无言的闪光", title_ja="無言の閃耀",
    category="event", stars=8, hr=50,
    stage_symbol="ST101", enemy_symbol="EM0156_00_0", enemy_name="Rey Dau",
    enemy_name_zh="煌雷龙", enemy_name_ja="レ・ダウ", role="NORMAL",
    legendary="KING", story_target_id=101, area=17, objective="hunt"}
local rows

function Catalog.list()
    if not rows then
        local ok, result = pcall(json.load_file,"OrangeAutoBot/quests.json")
        if ok and type(result)=="table" and result.schema==1 and type(result.quests)=="table" then
            rows=result.quests
        end
    end
    return rows or {pilot}
end

local function matches_title(row, selector)
    return (row.title and row.title:lower()==selector:lower()) or row.title_zh==selector or row.title_ja==selector
end

function Catalog.lookup(selector)
    if selector==nil then return pilot end
    if type(selector)=="number" and selector>=0 and selector<=999999 and selector%1==0 then
        selector=string.format("%06d",selector)
    end
    if type(selector)~="string" then return nil,"Quest selector must be an asset ID or exact title" end
    selector=selector:match("^%s*(.-)%s*$")
    local id=selector:match("^%d%d%d%d%d%d$") or selector:upper():match("^MISSION_(%d%d%d%d%d%d)$")
    if id==pilot.asset_id or matches_title(pilot,selector) then return pilot end
    local found
    for _, row in ipairs(Catalog.list()) do
        if row.asset_id==id or matches_title(row,selector) then
            if found then return nil,"Ambiguous title. Choose a six-digit quest ID." end
            found=row
        end
    end
    if not found then return nil,"Quest not found in the installed catalog: "..selector end
    return found
end

return Catalog
