-- Optional Traffic Courtesy v1 listener. Only live static hits can reach this
-- path. Insurance and vehicle damage belong to the other incident listeners.
local W=WelshFencing
local I={}
W.impacts=I
local api,owner,nextLookup
local pending,recent,seen,ring,cursor
local level={MINOR=1,MODERATE=2,SERIOUS=3,SEVERE=4}

local function singlePlayer()
    local m=g_currentMission
    return g_server and m and not (m.missionDynamicInfo and m.missionDynamicInfo.isMultiplayer)
end
local function valid(node)
    return type(node)=="number" and node>0 and node%1==0 and entityExists(node)
end
local function damage(k,id,force)
    local stages=W.age.stages[k]
    local rank=W.age.rank(k,id)
    if rank and rank<#stages then
        return stages[math.min(#stages,math.max(rank+1,2+force))]
    end
end

-- The mapped object is the native Fence. Its parent, the segment and the
-- actual panel must all agree. A post uses the same bay as native deletion.
local function identify(node,farm,force)
    if not valid(node) then return end
    local f=g_currentMission:getNodeObject(node)
    if type(f)~="table" or not f.getSegmentFromNode or not f.parentObject then return end
    local p=f.parentObject
    local k
    if p==W.parent(W.timber,false) then k=W.timber
    elseif p==W.parent(W.stone,false) then k=W.stone end
    if not k or p:getFence()~=f then return end
    local seg=f:getSegmentFromNode(node)
    if not seg or seg.fence~=f or seg.notYetFinalized or seg.parentBackup or seg.needsSaving==false
        or f:getSegmentById(seg.id)~=seg or not damage(k,seg:getId(),force) then return end
    local panel=seg:getDeletablePanelFromNode(node)
    if not panel then return end
    for ordinal,part in seg:iteratorPanels() do
        if panel==part then
            local x,_,z,bx,_,bz=seg:getSegmentPartStartEnd(panel)
            if not x or not bx then return end
            return {p=p,k=k,seg=seg,id=seg:getId(),node=node,panel=panel,ordinal=ordinal,
                direct=seg:getSegmentPartFromNode(node)==panel,farm=farm,force=force,
                ax=x,az=z,bx=bx,bz=bz,at=g_time,checkAt=g_time+100}
        end
    end
end

local function adjacent(a,b)
    return W.distance(a.ax,a.az,b.ax,b.az)<.02 or W.distance(a.ax,a.az,b.bx,b.bz)<.02
        or W.distance(a.bx,a.bz,b.ax,b.az)<.02 or W.distance(a.bx,a.bz,b.bx,b.bz)<.02
end
-- Keep every reported span in a connected contact until the winner is
-- decided. An implement can reach the two outer panels before the middle
-- one, and provider callbacks are unordered within a scan.
local function sameBay(a,b)
    return a.seg==b.seg and a.ordinal==b.ordinal
end
local function connects(group,hit)
    for _,v in ipairs(group.hits) do
        if sameBay(v,hit) or (v.vehicle==hit.vehicle and v.k==hit.k and adjacent(v,hit)) then return true end
    end
    return false
end
local function prefer(a,b)
    if a.at~=b.at then return a.at<b.at end
    if a.direct~=b.direct then return a.direct end
    if a.force~=b.force then return a.force>b.force end
    if a.seg~=b.seg then return a.seg.id<b.seg.id end
    return a.ordinal<b.ordinal
end
local function add(group)
    local job=group.hits[1]
    for _,v in ipairs(group.hits) do if prefer(v,job) then job=v end end
    group.job=job
    local slots=pending[job.seg] or {}
    slots[job.ordinal]=group
    pending[job.seg]=slots
end
local function enqueue(hit)
    local group={hits={hit}}
    for seg,slots in pairs(pending) do
        for ordinal,other in pairs(slots) do
            if connects(other,hit) then
                slots[ordinal]=nil
                for _,v in ipairs(other.hits) do
                    if sameBay(v,hit) then
                        local force,at=math.max(hit.force,v.force),math.min(hit.at,v.at)
                        if prefer(v,hit) then hit=v end
                        hit.force,hit.at=force,at
                        group.hits[1]=hit
                    else
                        group.hits[#group.hits+1]=v
                    end
                end
            end
        end
        if not next(slots) then pending[seg]=nil end
    end
    add(group)
end

local function onIncident(listener,e)
    if listener~=owner or not api or not W.ready or not singlePlayer() or not g_currentMission.isRunning
        or type(e)~="table" or e.impactSpeedBasis~="SOURCE_SPEED_STATIC" then return end
    local id,force,farm=e.incidentId,level[e.severityClass],e.farmId
    if not force or type(id)~="string" or id=="" or seen[id]
        or type(farm)~="number" or farm<=0 or farm%1~=0 then return end
    -- Bounded replay guard, reset on map change. Never read provider history.
    if ring[cursor] then seen[ring[cursor]]=nil end
    ring[cursor],seen[id],cursor=id,true,cursor%128+1
    local hit=identify(e.targetCollisionNodeId,farm,force)
    if not hit then return end
    hit.vehicle=type(e.vehicleId)=="string" and e.vehicleId or nil
    hit.part=type(e.partId)=="string" and e.partId or nil
    for _,prior in ipairs(recent) do
        if g_time-prior.at<1500 and W.sameSpan(hit,prior) then return end
    end
    enqueue(hit)
end

-- A replacement gives the stroke fresh rigid body IDs. Keep the old shapes
-- while the driving combination overlaps them, so a held contact stays latched
-- in Traffic Courtesy. This query only releases work already reported by it.
local function onShape(test,node)
    if node~=0 and test.seg:getIsNodePartOfSegment(node) then test.touching=true end
    return not test.touching
end
local function overlaps(test,part)
    local size=part and part.size
    if not size or (size.width or 0)<=0 or (size.height or 0)<=0 or (size.length or 0)<=0
        or not valid(part.rootNode) then return false end
    local node=part.getParentComponent and part:getParentComponent(part.rootNode)
    if not valid(node) then
        local first=part.components and part.components[1]
        node=first and valid(first.node) and first.node or part.rootNode
    end
    local x,y,z=localToWorld(node,size.widthOffset or 0,size.height*.5+(size.heightOffset or 0),size.lengthOffset or 0)
    local rx,ry,rz=getWorldRotation(node)
    overlapBox(x,y,z,rx,ry,rz,size.width*.5,size.height*.5,size.length*.5,
        "onShape",test,CollisionFlag.STATIC_OBJECT,true,true,true,true)
    return test.touching
end
local function occupied(job)
    local vehicles=g_currentMission.vehicleSystem
    local root=job.vehicle and vehicles:getVehicleByUniqueId(job.vehicle)
    local source=job.part and vehicles:getVehicleByUniqueId(job.part)
    local test={seg=job.seg,onShape=onShape}
    -- The striking implement may since have been unhitched, or the player
    -- may have left the cab. Neither is evidence that contact has ended.
    if overlaps(test,source) then return true end
    if root and root~=source and overlaps(test,root) then return true end
    local parts=root and root.getChildVehicles and root:getChildVehicles()
    for _,part in ipairs(parts or {}) do
        if part~=root and part~=source and overlaps(test,part) then return true end
    end
    return false
end

local function current(job)
    local seg=job.seg
    if not seg.fence or seg.fence.parentObject~=job.p or seg.fence:getSegmentById(seg.id)~=seg
        or seg.notYetFinalized or seg.needsSaving==false or seg:getId()~=job.id
        or not entityExists(job.panel) then return false end
    if job.node and (not valid(job.node) or g_currentMission:getNodeObject(job.node)~=seg.fence
        or seg:getDeletablePanelFromNode(job.node)~=job.panel) then return false end
    for i,node in seg:iteratorPanels() do
        if i==job.ordinal then
            if node~=job.panel then return false end
            local ax,_,az,bx,_,bz=seg:getSegmentPartStartEnd(node)
            return ax and bx and W.sameSpan(job,{k=job.k,ax=ax,az=az,bx=bx,bz=bz})
        end
    end
    return false
end

-- Several separate collisions may be pending on a single Construction
-- stroke. Keep all its node IDs stable until clear, then split it once.
local function apply(seg,slots)
    local f=seg.fence
    if not f or f:getSegmentById(seg.id)~=seg then return end
    local p=f.parentObject
    if not p or p.markedForDeletion or p.isDeleted then return end
    if W.fenceBusy(p) or seg.parentBackup or seg.pendingUpdateTimer then return true end
    if not f:getAllowSegmentDeletion() or not seg:getCanBeDeleted() then return end
    local changes,k={}
    for ordinal,group in pairs(slots) do
        local job=group.job
        if job.p==p and W.parent(job.k,false)==p and p:getFence()==f and seg:getId()==job.id then
            if g_time<job.checkAt or occupied(job) then return true end
            if current(job) and seg:getCanBeModifiedByFarmId(job.farm)
                and W.land(job.farm,job.ax,job.az,job.bx,job.bz) then
                k=job.k
                changes[ordinal]=damage(k,job.id,job.force)
            end
        end
    end
    if next(changes) and W.changeBays(p,k,seg,changes) then
        for i in pairs(changes) do
            local job=slots[i].job
            recent[#recent+1]={k=k,ax=job.ax,az=job.az,bx=job.bx,bz=job.bz,at=g_time}
        end
    end
end

-- Never change live physics just because the game is saving. The existing
-- service row already matches material, template and both measured ends.
function I.save(xml,slot,seg,ordinal)
    local group=pending[seg] and pending[seg][ordinal]
    if not group or not current(group.job) then return end
    local job=group.job
    xml:setInt(slot.."#impact",job.force)
    xml:setInt(slot.."#impactFarm",job.farm)
    if job.vehicle then xml:setString(slot.."#impactVehicle",job.vehicle) end
    if job.part and job.part~=job.vehicle then xml:setString(slot.."#impactPart",job.part) end
end
function I.read(xml,slot)
    local force=xml:getInt(slot.."#impact",0)
    if force<1 or force>4 or force%1~=0 or not singlePlayer() then return end
    local farm=xml:getInt(slot.."#impactFarm",0)
    if farm<=0 or not g_farmManager:getFarmById(farm) then return end
    return {force=force,farm=farm,vehicle=xml:getString(slot.."#impactVehicle"),part=xml:getString(slot.."#impactPart")}
end
function I.resume(k,seg,ordinal,panel,r)
    local job=r.impact
    r.impact=nil
    if not damage(k,seg:getId(),job.force) or not seg.fence.parentObject then return end
    job.p,job.k,job.seg,job.id=seg.fence.parentObject,k,seg,seg:getId()
    job.panel,job.ordinal,job.checkAt=panel,ordinal,0
    job.ax,job.az,job.bx,job.bz=r.ax,r.az,r.bx,r.bz
    job.at,job.direct=-1,true
    add({hits={job}})
end
function I.waiting(seg,ordinal)
    local slots=pending[seg]
    return slots~=nil and (ordinal==nil or slots[ordinal]~=nil)
end

local function connect()
    nextLookup=g_time+5000
    local env=_G["FS25_DM_TrafficCourtesy"]
    local candidate=type(env)=="table" and rawget(env,"DerwenTrafficIncidents") or _G["DerwenTrafficIncidents"]
    if type(candidate)~="table" or type(candidate.getApiVersion)~="function"
        or type(candidate.registerIncidentListener)~="function"
        or type(candidate.unregisterIncidentListener)~="function" then return end
    if candidate:getApiVersion()~=1 then return end
    if candidate:registerIncidentListener(owner,onIncident)==true then
        api=candidate
        print("[Welsh Fencing] Traffic Courtesy incident listener connected (API v1).")
    end
end
function I.stop()
    if api and type(api.unregisterIncidentListener)=="function" then api:unregisterIncidentListener(owner) end
    api,owner,nextLookup=nil,nil,nil
    pending,recent,seen,ring,cursor={},{},{},{},1
    I.checkAt=0
end
function I.start()
    I.stop()
    owner={}
    if singlePlayer() then connect() end
end
function I.update()
    if not owner or not singlePlayer() then return end
    if not api and g_time>=(nextLookup or 0) then connect() end
    for i=#recent,1,-1 do
        if g_time-recent[i].at>=1500 then table.remove(recent,i) end
    end
    if next(pending) and g_time>=I.checkAt then
        I.checkAt=g_time+150
        for seg,slots in pairs(pending) do
            if not apply(seg,slots) then pending[seg]=nil end
        end
    end
end
