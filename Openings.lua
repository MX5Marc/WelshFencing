-- A gap records a real pair of exposed ends. It has no placeable, bill,
-- timer or fence id. An unrelated survey can remain in progress.
local W=WelshFencing
local EPS=.004
W.maxGaps=96
function W.gapRevision(farm) return W.gapVersions[farm] or 0 end
function W.gapsChanged(farm,list)
    W.gaps[farm]=list
    W.gapVersions[farm]=W.gapRevision(farm)%2147483646+1
    W.publishGaps(farm)
end
function W.validGap(g)
    if not g or not W.specs[g.k] or not W.finite(g.ax) or not W.finite(g.az)
        or not W.finite(g.bx) or not W.finite(g.bz) then return false end
    local d=W.distance(g.ax,g.az,g.bx,g.bz)
    return d>=.5 and d<=W.maxBays*W.specs[W.stone].high+.005
end
local function gap(k,ax,az,bx,bz)
    return {k=k,ax=ax,az=az,bx=bx,bz=bz}
end
local function reverse(g)
    return gap(g.k,g.bx,g.bz,g.ax,g.az)
end
local function meets(ax,az,bx,bz)
    return W.distance(ax,az,bx,bz)<=EPS
end
function W.sameSpan(a,b)
    return a and b and a.k==b.k and meets(a.ax,a.az,b.ax,b.az) and meets(a.bx,a.bz,b.bx,b.bz)
end
local function join(a,b)
    if meets(a.ax,a.az,b.ax,b.az) or meets(a.ax,a.az,b.bx,b.bz) then a=reverse(a) end
    if meets(a.bx,a.bz,b.bx,b.bz) then b=reverse(b) end
    if not meets(a.bx,a.bz,b.ax,b.az) then return end
    -- Never bridge a corner, shortcut a bend or combine overlapping spans.
    local d,u,_,l=W.relative(a.bx,a.bz,a.ax,a.az,b.bx,b.bz)
    if d<=EPS and u>.45 and u<l-.45 then
        local result=gap(a.k,a.ax,a.az,b.bx,b.bz)
        if W.validGap(result) then return result end
    end
end
-- Work on a candidate list. Failed transactions leave the old one intact.
function W.withOpening(farm,hit)
    local added=gap(hit.k,hit.ax,hit.az,hit.bx,hit.bz)
    if not W.validGap(added) then return nil,"badFit" end
    local list={}
    for _,g in ipairs(W.gaps[farm] or {}) do
        local both=join(added,g)
        if both then added=both
        else
            local _,u,v,l=W.relative(g.ax,g.az,added.ax,added.az,added.bx,added.bz)
            local _,w,t=W.relative(g.bx,g.bz,added.ax,added.az,added.bx,added.bz)
            -- A construction-menu rebuild can have superseded a guide.
            -- Keep only unambiguous openings, never duplicate the same run.
            if math.abs(v)>EPS or math.abs(t)>EPS or math.min(l,math.max(u,w))-math.max(0,math.min(u,w))<=EPS then
                list[#list+1]=g
            end
        end
    end
    if #list>=W.maxGaps then return nil,"gapLimit" end
    list[#list+1]=added
    return list
end
-- Record only the unfilled tail. The other end remains exactly fixed.
function W.finishGap(farm,plan,x,z)
    local list={}
    for i,g in ipairs(W.gaps[farm]) do
        if i~=plan.index then list[#list+1]=g
        elseif not meets(x,z,plan.bx,plan.bz) then
            list[#list+1]=gap(plan.k,x,z,plan.bx,plan.bz)
        end
    end
    W.gapsChanged(farm,list)
end
-- Ordinary surveyed construction can also close or shorten an opening.
-- Keep both halves of an interior fill if the original guide is still useful.
function W.coverGaps(farm,ax,az,bx,bz)
    if not W.gaps[farm] or #W.gaps[farm]==0 then return end
    local list,changed={},false
    for i,g in ipairs(W.gaps[farm]) do
        local _,u,v,l=W.relative(ax,az,g.ax,g.az,g.bx,g.bz)
        local _,w,t=W.relative(bx,bz,g.ax,g.az,g.bx,g.bz)
        local lo,hi=math.max(0,math.min(u,w)),math.min(l,math.max(u,w))
        if math.abs(v)<=EPS and math.abs(t)<=EPS and hi-lo>EPS then
            changed=true
            if lo>=.5 then
                local x,z=W.point(g.ax,g.az,g.bx,g.bz,lo/l)
                list[#list+1]=gap(g.k,g.ax,g.az,x,z)
            end
            if l-hi>=.5 and #list+#W.gaps[farm]-i<W.maxGaps then
                local x,z=W.point(g.ax,g.az,g.bx,g.bz,hi/l)
                list[#list+1]=gap(g.k,x,z,g.bx,g.bz)
            end
        else list[#list+1]=g end
    end
    if changed then W.gapsChanged(farm,list) end
end
local function countFor(k,length,margin)
    margin=margin or EPS
    local rule=W.specs[k]
    local low=math.max(1,math.ceil((length-margin)/rule.high))
    local high=math.min(W.maxBays,math.floor((length+margin)/rule.low))
    if low<=high then return math.max(low,math.min(high,math.floor(length/rule.length+.5))) end
end
-- Options 1 and 2 are ordinary materials. 3–5 use the reel's fixed
-- crossings. No clamping, nearest-peg snapping or editing the next panel.
function W.planGap(g,index,choice,flip,fixedMaterial)
    if not W.validGap(g) then return nil,"gapGone" end
    local a=flip and reverse(g) or g
    local route={{x=a.ax,z=a.az,bays=0}}
    local len=W.distance(a.ax,a.az,a.bx,a.bz)
    local k=choice
    -- Native XZ ends arrive floored to a 5 mm grid per axis. Up to 7.1 mm
    -- plus the existing fit tolerance is for the client ghost only.
    local preview=fixedMaterial and not g_server
    local margin=preview and .012 or EPS
    if choice>=3 then
        local pt,why=W.projectCrossing(route,choice-2,(a.bx-a.ax)/len,(a.bz-a.az)/len)
        if not pt then return nil,why end
        route[2]=pt
        k=fixedMaterial or (W.enabled(g.k) and g.k or W.timber)
        len=len-W.distance(a.ax,a.az,pt.x,pt.z)
        if len < -margin then return nil,"tooNarrow" end
        if not fixedMaterial and len>EPS and not countFor(k,len) and W.enabled(3-k) and countFor(3-k,len) then k=3-k end
    end
    if not W.specs[k] or not W.enabled(k) then return nil,"walls" end
    if len>margin then
        local n=countFor(k,len,margin)
        if not n then return nil,"badFit" end
        route[#route+1]={x=a.bx,z=a.bz,bays=n}
    end
    if not W.validRun(route,k,preview) then return nil,"badFit" end
    return {route=route,index=index,k=k,bx=a.bx,bz=a.bz}
end
function W.findOpening(farm,player)
    local x,_,z=player:getPosition()
    local dx,dz=player:getCurrentFacingDirection()
    local best,score
    for i,g in ipairs(W.gaps[farm] or {}) do
        local d=W.relative(x,z,g.ax,g.az,g.bx,g.bz)
        local focus=W.relative(x+1.6*dx,z+1.6*dz,g.ax,g.az,g.bx,g.bz)
        local s=focus+.12*d
        if d<=3.5 and focus<=2.35 and (not score or s<score) then
            local flip=W.distance(x,z,g.bx,g.bz)<W.distance(x,z,g.ax,g.az)-.02
            best,score={index=i,gap=g,flip=flip},s
        end
    end
    return best
end
