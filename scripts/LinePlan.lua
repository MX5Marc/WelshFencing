-- Derwen Modding | Welsh Fencing
-- A plan only contains the *unbuilt* part of a run. Completing a bay moves
-- its first peg without re-spacing the rest. Each corner is an exact joint.
WelshFencing = {
    directory=g_currentModDirectory, modName=g_currentModName,
    timber=1, stone=2, maxPegs=96, maxBays=1024,
    specs={
        {length=1.8, low=1.20, high=2.40, repairs={WEATHERED=1,FAILING=1,PATCHED=1,BROKEN=1}},
        {length=3.0, low=2.40, high=3.60, repairs={WEATHERED=.10,DIPPED=.15,CRUMBLING=.25,BROKEN=.15,BREACHED=.35}}
    },
    commands={sync=0,peg=1,undo=2,clear=3,lay=4,mend=5,load=6,drive=7,repair=8},
    -- A nonzero crossing belongs to the destination peg. A single undo
    -- removes the whole opening. Indices also define the reel's cycle.
    crossings={
        {id="FIELD_GATE",length=5.6,slope=4,kit="objects/pallets/fieldGateKit",fill="WF_GATEKIT",label="fitGate",missing="noGateKit"},
        {id="FIELD_GATE",length=5.6,slope=4,kit="objects/pallets/fieldGateKit",fill="WF_GATEKIT",label="fitGate",missing="noGateKit",reverse=true},
        {id="STEP_STILE",length=2.2,slope=12,kit="objects/pallets/stepStileKit",fill="WF_STILEKIT",label="fitStile",missing="noStileKit"}
    },
    routes={}, revisions={}, pending={}, ready=false, selection=1
}
local W=WelshFencing

function W.finite(value)
    return type(value)=="number" and value==value and math.abs(value)<1000000
end
function W.distance(ax,az,bx,bz)
    return math.sqrt((bx-ax)^2+(bz-az)^2)
end
function W.point(ax,az,bx,bz,f)
    return ax+(bx-ax)*f,az+(bz-az)*f
end
function W.key(farm,k)
    return farm*2+k-1
end
function W.route(farm,k)
    return W.routes[W.key(farm,k)]
end
function W.revision(farm,k)
    return W.revisions[W.key(farm,k)] or 0
end
function W.changed(farm,k)
    local id=W.key(farm,k)
    W.revisions[id]=(W.revision(farm,k)+1)%2147483647
    if W.publish then W.publish(farm,k) end
end
function W.remaining(r)
    local n=0
    if r then for i=2,#r do n=n+r[i].bays end end
    return n
end
function W.nextCrossing(r)
    return r and r[2] and W.crossings[r[2].cross] or nil
end
function W.nextBay(r)
    if not r or #r<2 then return end
    local a,b=r[1],r[2]
    if b.bays==1 then return a.x,a.z,b.x,b.z end
    local x,z=W.point(a.x,a.z,b.x,b.z,1/b.bays)
    return a.x,a.z,x,z
end
function W.consume(farm,k)
    local r=W.route(farm,k)
    local _,_,x,z=W.nextBay(r)
    if not x then return false end
    if r[3] and r[3].coupled then r[3].coupled=nil end
    if r[2].bays==1 then
        table.remove(r,1)
        r[1].bays,r[1].cross=0,nil
    else
        r[2].bays=r[2].bays-1
        r[1].x,r[1].z=x,z
    end
    r[1].snapEnd,r[1].closeLoop=nil,nil -- this end has now been joined
    if #r==1 then W.routes[W.key(farm,k)]=nil end
    W.changed(farm,k)
    return true
end
function W.undo(farm,k,all)
    local r=W.route(farm,k)
    if not r then return false,"empty" end
    if all or #r==1 then W.routes[W.key(farm,k)]=nil
    else
        if r[#r].coupled then table.remove(r) end
        table.remove(r)
    end
    W.changed(farm,k)
    return true,all and "cleared" or "undone"
end

-- Stock panels have a limited stretch. In the narrow dead bands between
-- possible stone lengths the preview clamps to the closer usable endpoint.
function W.propose(r,k,x,z,preview)
    if not W.finite(x) or not W.finite(z) then return nil,"blocked" end
    if not r or #r==0 then return {x=x,z=z,bays=0} end
    if #r>=W.maxPegs then return nil,"limit" end
    local a,s=r[#r],W.specs[k]
    local length=W.distance(a.x,a.z,x,z)
    local tolerance=preview and not g_server and .012 or 0
    if length<s.low-.002-tolerance then return nil,"short" end
    local low=math.max(1,math.ceil((length-tolerance)/s.high-1e-6))
    local high=math.max(1,math.floor((length+tolerance)/s.low+1e-6))
    local n=math.max(low,math.min(high,math.floor(.5+length/s.length)))
    local snapped=false
    if high<low then
        n=(length-high*s.high<=low*s.low-length) and high or low
        local target=n==high and high*s.high or low*s.low
        x,z=W.point(a.x,a.z,x,z,target/length)
        snapped=true
    end
    if n+W.remaining(r)>W.maxBays then return nil,"limit" end
    if #r>=2 then
        local prev=r[#r-1]
        local len=W.distance(prev.x,prev.z,a.x,a.z)*W.distance(x,z,a.x,a.z)
        if (x-a.x)*(prev.x-a.x)+(z-a.z)*(prev.z-a.z)>.96*len then return nil,"backtrack" end
    end
    return {x=x,z=z,bays=n},nil,snapped
end
-- FenceGate projects a fixed 3-D length onto the terrain after sampling
-- the rise at its nominal horizontal length. Do this without creating any
-- fence objects, consuming segment IDs or registering an animated gate.
function W.projectCrossing(r,choice,dx,dz)
    local spec=W.crossings[choice]
    if not spec or not r or #r<1 then return nil,"firstPeg" end
    if #r>=W.maxPegs or W.remaining(r)>=W.maxBays then return nil,"limit" end
    if not W.finite(dx) or not W.finite(dz) then return nil,"blocked" end
    local len=math.sqrt(dx*dx+dz*dz)
    if len<.5 or len>1.5 then return nil,"blocked" end
    dx,dz=dx/len,dz/len
    local a,prev=r[#r],r[#r-1]
    if prev then
        local d=W.distance(a.x,a.z,prev.x,prev.z)
        local ux,uz=(a.x-prev.x)/d,(a.z-prev.z)/d
        local dot=dx*ux+dz*uz
        if dot<-.96 then return nil,"backtrack" end
        -- Snap close to straight, but leave turning at corners deliberate.
        if dot>.9962 then dx,dz=ux,uz end
    end
    local w=spec.length
    local rise=W.height(a.x+dx*w,a.z+dz*w)-W.height(a.x,a.z)
    local run=w/math.sqrt(1+(rise/w)^2)
    local b={x=a.x+dx*run,z=a.z+dz*run,bays=1,cross=choice}
    if math.abs(rise)>w*math.tan(math.rad(spec.slope)) then return nil,"crossSlope" end
    return b
end
function W.validRun(r,k,preview)
    local leniency=preview and not g_server and .012 or .005
    if not r or not W.specs[k] or #r<1 or #r>W.maxPegs then return false end
    for i,p in ipairs(r) do
        if not W.finite(p.x) or not W.finite(p.z) or not W.finite(p.bays) or p.bays%1~=0 then return false end
        if p.snapEnd and not W.specs[p.snapEnd] then return false end
        if p.closeLoop and (i==1 or p.snapEnd) then return false end
        if p.coupled and (i<3 or not (p.snapEnd or p.closeLoop) or not W.crossings[r[i-1].cross] or p.cross and p.cross~=0) then return false end
        if i>1 then
            if p.bays<=0 then return false end
            local last=r[i-1]
            local m=W.distance(last.x,last.z,p.x,p.z)/p.bays
            if p.cross and p.cross~=0 then
                local s=W.crossings[p.cross]
                if not s or p.bays~=1 or m>s.length+.004 or m<s.length*math.cos(math.rad(s.slope))-.004 then return false end
            elseif m<W.specs[k].low-leniency or m>W.specs[k].high+leniency then return false end
        elseif p.bays~=0 or (p.cross and p.cross~=0) then return false end
    end
    return W.remaining(r)<=W.maxBays
end
function W.stoneCost(metres,condition)
    local part=condition and W.specs[W.stone].repairs[condition] or nil
    if condition and not part then return nil end
    return math.max(1,math.floor(.5+metres*800*(part or 1)))
end
-- World distance to a finite segment; use the unbounded projection as well
-- for the implement crossing check and to distinguish ends from interiors.
function W.relative(x,z,ax,az,bx,bz)
    local dx,dz=bx-ax,bz-az
    local len=math.sqrt(dx*dx+dz*dz)
    if len<.00001 then return W.distance(x,z,ax,az),0,0,0 end
    local along=((x-ax)*dx+(z-az)*dz)/len
    local lateral=((x-ax)*dz-(z-az)*dx)/len
    local over=math.max(0,-along,along-len)
    return math.sqrt(over^2+lateral^2),along,lateral,len
end
-- Endpoint contact is intentional. Catch short overlaps and partly retraced
-- spans even when the corresponding damaged fence has no rail collider.
function W.overlap(ax,az,bx,bz,cx,cz,dx,dz,width)
    local mid=W.relative((ax+bx)*.5,(az+bz)*.5,cx,cz,dx,dz)
    if mid<width then return true end
    local _,u,h,len=W.relative(cx,cz,ax,az,bx,bz)
    local _,v,j=W.relative(dx,dz,ax,az,bx,bz)
    if math.abs(v-u)<.001 or (h-j)^2>.035*((h-j)^2+(v-u)^2) then return false end
    local lo,hi=math.max(0,math.min(u,v)),math.min(len,math.max(u,v))
    if hi-lo<.05 then return false end
    return math.abs(h+(j-h)*((lo+hi)*.5-u)/(v-u))<width
end
