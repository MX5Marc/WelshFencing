-- Optional Freeform Pastures integration. Query physical bays each time so a
-- repair, impact or partial demolition takes effect without waiting for a rescan.
local W=WelshFencing
local risk={
    [W.timber]={PATCHED=.01,FAILING=.10,BROKEN=.60},
    [W.stone]={DIPPED=.03,BROKEN=.10,CRUMBLING=.25,BREACHED=.60}
}
local tolerance=.05 -- metres, allow save rounding without targeting a nearby run

local function bounds(points)
    if type(points)~="table" or #points<3 then return end
    local x0,z0,x1,z1=math.huge,math.huge,-math.huge,-math.huge
    for _,p in ipairs(points) do
        if type(p)~="table" or not W.finite(p.x) or not W.finite(p.z) then return end
        x0,z0=math.min(x0,p.x),math.min(z0,p.z)
        x1,z1=math.max(x1,p.x),math.max(z1,p.z)
    end
    return x0-tolerance,z0-tolerance,x1+tolerance,z1+tolerance
end

-- Project collinear polygon edges onto this bay, in metres from its first
-- post. A bay can span multiple old edges after a rebuild. A crossing or a
-- single shared post must never be enough to count it.
local function onPerimeter(points,ax,az,bx,bz)
    local length=W.distance(ax,az,bx,bz)
    if length<=tolerance then return false end
    local dx,dz=(bx-ax)/length,(bz-az)/length
    local pieces
    local a=points[#points]
    for _,b in ipairs(points) do
        local u,v=a.x-ax,a.z-az
        local s,t=b.x-ax,b.z-az
        if math.abs(u*dz-v*dx)<=tolerance and math.abs(s*dz-t*dx)<=tolerance then
            local lo,hi=u*dx+v*dz,s*dx+t*dz
            if lo>hi then lo,hi=hi,lo end
            if lo<=tolerance and hi>=length-tolerance then return true end
            if hi>0 and lo<length and hi>lo then
                pieces=pieces or {}
                pieces[#pieces+1]={lo=lo,hi=hi}
            end
        end
        a=b
    end
    if not pieces then return false end
    table.sort(pieces,function(a,b) return a.lo<b.lo end)
    local covered=0
    for _,piece in ipairs(pieces) do
        if piece.lo>covered+tolerance then return false end
        covered=math.max(covered,piece.hi)
    end
    return covered>=length-tolerance
end

local function scan(rows,polygon,k,seg,id,chance)
    for ordinal,panel in seg:iteratorPanels() do
        if not W.impacts.waiting(seg,ordinal) then
            local ax,_,az,bx,_,bz=seg:getSegmentPartStartEnd(panel)
            if ax and bx and onPerimeter(polygon,ax,az,bx,bz) then
                rows[#rows+1]={x=(ax+bx)*.5,z=(az+bz)*.5,risk=chance,
                    material=k==W.timber and "timber" or "stone",stage=id}
            end
        end
    end
end

local function damaged(polygon)
    if not g_server or not W.ready then return nil end
    local x0,z0,x1,z1=bounds(polygon)
    if not x0 then return nil end
    local rows={}
    for k=1,2 do
        local p,why=W.parent(k,false)
        if why=="wait" then return nil end
        if p then
            for _,seg in ipairs(p:getFence():getSegments()) do
                local id=seg:getId()
                local chance=risk[k][id]
                if chance and not seg.parentBackup and not seg.notYetFinalized and seg.needsSaving~=false
                    and not seg.pendingUpdateTimer and seg.root and entityExists(seg.root) then
                    local ax,_,az=seg:getStartPos()
                    local bx,_,bz=seg:getEndPos()
                    if ax and bx and math.max(ax,bx)>=x0 and math.min(ax,bx)<=x1
                        and math.max(az,bz)>=z0 and math.min(az,bz)<=z1 then
                        scan(rows,polygon,k,seg,id,chance)
                    end
                end
            end
        end
    end
    return rows
end
W.pastureBoundary={damaged=damaged}
