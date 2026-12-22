-- Both ways of working finish as real FS25 fence segments. The owning
-- placeable controls sale, collision, rendering, save/load and join in progress.
local W=WelshFencing
-- Store registration follows script loading. Resolve on demand and keep the
-- two native fence parents separate by their full catalogue filenames.
local catalogue={[W.timber]="objects/fences/timber.xml",[W.stone]="objects/fences/cleanWall.xml"}
local function item(k)
    local file=catalogue[k]
    if file then return g_storeManager:getItemByXMLFilename(W.directory..file) end
end
function W.enabled(k)
    return item(k)~=nil
end
local function findParent(rec)
    local p=g_currentMission.placeableSystem:getExistingPlaceableByXMLFilename(rec.xmlFilename)
    if p and not p.markedForDeletion and not p.isDeleted then return p end
end
local function onParent(_,p,state,t)
    if t.mission~=g_currentMission or W.pending[t.k]~=t then return end
    W.pending[t.k]=nil
    if state~=PlaceableLoadingState.OK or not p or p.isDeleted or p.markedForDeletion then
        W.retry[t.k]=g_time+5000
        Logging.warning("Welsh Fencing: the boundary placeable could not load. No stock was used.")
        return
    end
    local other=findParent(t.item)
    if (other and other~=p) or (p.spec_newFence and p.spec_newFence.existingPlaceableInstance) then
        p:delete(true)
    else
        -- A survey can be cancelled before the first bay. Suppress only
        -- this empty parent in the save. A pre-existing object is never
        -- altered, and native construction here immediately makes it saveable.
        local needsSaving=p.getNeedsSaving
        p.getNeedsSaving=function(obj,...)
            local fence=obj:getFence()
            return fence and #fence:getSegments()>0 and needsSaving(obj,...) or false
        end
        p:finalizePlacement()
    end
    -- No work here. Validate the actor and stock again on the next input.
end
function W.parent(k,create)
    local rec=item(k)
    if not rec then return nil,k==W.stone and "walls" or "blocked" end
    local p=findParent(rec)
    if p then
        if p:getIsSynchronized() and p.getFence and p:getFence() then return p end
        return nil,"wait"
    end
    if not create or not g_server then return nil,"none" end
    if W.pending[k] or (W.retry[k] or 0)>g_time then return nil,"wait" end
    local load=PlaceableLoadingData.new()
    local ticket={k=k,mission=g_currentMission,item=rec}
    W.pending[k]=ticket
    load:setStoreItem(rec)
    load:setConfigurations({})
    load:setOwnerFarmId(AccessHandler.EVERYONE)
    load:setPosition(0,PlacementUtil.NETHER_HEIGHT-1,0)
    load:setRotation(0,0,0)
    load:load(onParent,nil,ticket)
    return nil,"wait"
end
local function busy(p)
    if p.getIsBuildLocked and p:getIsBuildLocked() then return true end
    -- Don't let a command fall between the initial stream and eligibility
    -- for the segment event. The caller can retry without spending stock.
    if p.id and Connection and Connection.SYNC_SYNCING then
        for _,conn in pairs(g_server.clientConnections or {}) do
            if not conn:getIsLocal() and conn:getObjectSyncState(p.id)==Connection.SYNC_SYNCING then return true end
        end
    end
    return false
end

function W.height(x,z)
    return getTerrainHeightAtWorldPos(g_terrainNode,x,0,z)
end
function W.land(farm,ax,az,bx,bz)
    if not g_farmlandManager:getIsOwnedByFarmAlongLine(farm,ax,az,bx,bz) then return false,"land" end
    local length=W.distance(ax,az,bx,bz)
    local steps=math.max(1,math.ceil(length*4))
    local ay,by
    for i=0,steps do
        local x,z=W.point(ax,az,bx,bz,i/steps)
        if not g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farm,x,z) then return false,"land" end
        local y=W.height(x,z)
        if PlacementUtil.isInsideRestrictedZone(g_currentMission.restrictedZones,x,y,z,true) then return false,"blocked" end
        if i==0 then ay=y elseif i==steps then by=y end
    end
    if not ConstructionBrush.getIsLineClearOfRiceFields(ConstructionBrush,ax,az,bx,bz) then return false,"blocked" end
    if math.abs(by-ay)>length+.001 then return false,"slope" end
    return true,nil,ay,by
end

function W.surveyPoint(player)
    local x,_,z=player:getPosition()
    local dx,dz=player:getCurrentFacingDirection()
    return x+dx*1.65,z+dz*1.65
end
-- Check the actual sweep as well as the fence centreline. A field gate
-- rotates towards local -X. The hinge is inset 55 cm, the lowest tube is
-- 13.3 cm above the baseline. A stile has steps projecting on both sides.
local leafReach=4.59 -- includes the latch beyond the 4.52 m collider
function W.crossingRoom(farm,spec,ax,az,bx,bz)
    local ay,by=W.height(ax,az),W.height(bx,bz)
    if spec.reverse then ax,az,bx,bz,ay,by=bx,bz,ax,az,by,ay end
    local len=W.distance(ax,az,bx,bz)
    if len<.01 or math.abs(by-ay)>len*math.tan(math.rad(spec.slope))+.002 then return false,"crossSlope" end
    local dx,dz=(bx-ax)/len,(bz-az)/len
    local function clear(u,v,h)
        local along=u*len/spec.length
        local x,z=ax+dx*along-dz*v,az+dz*along+dx*v
        if not g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farm,x,z) then return false,"land" end
        local y=W.height(x,z)
        if PlacementUtil.isInsideRestrictedZone(g_currentMission.restrictedZones,x,y,z,true) then return false,"blocked" end
        if y>ay+(by-ay)*u/spec.length+h then return false,"swingGround" end
        return true
    end
    if spec.id=="STEP_STILE" then
        for j=-4,4 do
            for _,u in ipairs({.925,1.307}) do
                local ok,why=clear(u,j*.209,u==.925 and .19 or .46)
                if not ok then return false,why end
            end
        end
    else
        for j=0,16 do
            local t=j*math.pi/32
            for i=0,14 do
                local r=i*leafReach/14
                local ok,why=clear(.55+r*math.cos(t),r*math.sin(t),.125)
                if not ok then return false,why end
            end
        end
    end
    return true
end
-- Native placement checks the current leaf, not the future sweep of a
-- previously fitted gate. Clip an entire span against the swept quadrant
-- in hinge coordinates, then test its closest point against the leaf arc.
-- Test whole spans to catch oblique cuts even on long construction runs.
local function inSwing(ax,az,bx,bz,reverse,x,z,ex,ez,k,other)
    if reverse then ax,az,bx,bz=bx,bz,ax,az end
    local dist=W.relative(ax,az,x,z,ex,ez)
    if dist>6.5 then return false end
    local len=W.distance(ax,az,bx,bz)
    if len<.1 then return false end
    local dx,dz=(bx-ax)/len,(bz-az)/len
    local scale=len/5.6
    local function hits(x1,z1,x2,z2,pad)
        local u=((x1-ax)*dx+(z1-az)*dz)/scale-.55
        local v=-(x1-ax)*dz+(z1-az)*dx
        local du=((x2-x1)*dx+(z2-z1)*dz)/scale
        local dv=-(x2-x1)*dz+(z2-z1)*dx
        local lo,hi=0,1
        local function trim(a,b)
            if math.abs(b)<1e-8 then return a>=-pad end
            local t=(-pad-a)/b
            if b<0 then hi=math.min(hi,t) else lo=math.max(lo,t) end
            return lo<=hi
        end
        if not trim(u,du) or not trim(v,dv) then return false end
        local t=math.min(hi,math.max(lo,-(du*u+dv*v)/math.max(du*du+dv*dv,1e-10)))
        return (u+t*du)^2+(v+t*dv)^2<=(leafReach+pad)^2
    end
    if hits(x,z,ex,ez,other and .18 or (k==W.stone and .43 or .14)) then return true end
    if other=="STEP_STILE" then
        local wx,wz=(ex-x)/2.2,(ez-z)/2.2
        for _,a in ipairs({.925,1.307}) do
            local cx,cz=x+a*wx,z+a*wz
            if hits(cx-wz*.84,cz+wx*.84,cx+wz*.84,cz-wx*.84,.17) then return true end
        end
    end
    return false
end
local function conflicts(k,ax,az,bx,bz,spec,run,first)
    local gate=spec and spec.id=="FIELD_GATE"
    local function blocked(material,x,z,ex,ez,id,rev)
        if id=="FIELD_GATE" and inSwing(x,z,ex,ez,rev,ax,az,bx,bz,k,spec and spec.id) then return true end
        return gate and inSwing(ax,az,bx,bz,spec.reverse,x,z,ex,ez,material,id)
    end
    if run then
        for i=first,#run do
            local a,b=run[i-1],run[i]
            local s=W.crossings[b.cross]
            if blocked(k,a.x,a.z,b.x,b.z,s and s.id,s and s.reverse) then return true end
        end
    end
    for material=1,2 do
        local p=W.parent(material,false)
        if p then
            for _,seg in ipairs(p:getFence():getSegments()) do
                local id=seg:getId()
                if gate or id=="FIELD_GATE" then
                    local x,_,z=seg:getStartPos()
                    local ex,_,ez=seg:getActualEndPos()
                    if x and ex and blocked(material,x,z,ex,ez,
                        (id=="FIELD_GATE" or id=="STEP_STILE") and id,
                        id=="FIELD_GATE" and seg:getIsReversed()) then return true end
                end
            end
        end
    end
    return false
end
function W.peg(farm,k,player,x,z,choice,expected)
    if not W.enabled(k) then return false,"walls" end
    local px,py,pz=player:getPosition()
    local r=W.route(farm,k) or {}
    if choice and choice~=0 then
        if not W.crossings[choice] or #r==0 then return false,"firstPeg" end
        local last=r[#r]
        if W.distance(px,pz,last.x,last.z)>3.35 or math.abs(W.height(last.x,last.z)-py)>4 then return false,"nearPeg" end
    elseif not W.finite(x) or not W.finite(z) or W.distance(px,pz,x,z)>2.65 then
        return false,"reach"
    end
    local b,err,adjusted,snap=W.surveyProposal(farm,k,x,z,choice)
    if not b then return false,err end
    if not W.sameSnap(expected,snap) then return false,"snapLost" end
    if b.cross then
        local last=r[#r]
        local ok,why=W.crossingRoom(farm,W.crossings[choice],last.x,last.z,b.x,b.z)
        if not ok then return false,why end
    else
        if W.distance(px,pz,b.x,b.z)>3.35 or math.abs(W.height(b.x,b.z)-py)>4 then return false,"reach" end
    end
    local a=r[#r] or b
    local ok,reason=W.land(farm,a.x,a.z,b.x,b.z)
    if not ok then return false,reason end
    if #r>0 and conflicts(k,a.x,a.z,b.x,b.z,W.crossings[b.cross],r,2) then return false,"swingLine" end
    if b.bays>1 then
        local y=W.height(a.x,a.z)
        local span=W.distance(a.x,a.z,b.x,b.z)/b.bays
        for i=1,b.bays do
            local nx,nz=W.point(a.x,a.z,b.x,b.z,i/b.bays)
            local h=W.height(nx,nz)
            if math.abs(h-y)>span then return false,"slope" end
            y=h
        end
    end
    if snap and snap.plan then
        local room,why=W.checkOpening(farm,snap.plan)
        if not room then return false,why end
        local tail=snap.tail
        if tail and conflicts(k,b.x,b.z,tail.x,tail.z,nil,r,2) then return false,"swingLine" end
        a.snapEnd=snap.source.k
    elseif (b.snapEnd or b.closeLoop) and #r>0 then
        local room,why=W.checkOpening(farm,{route={a,b},k=k,bx=b.x,bz=b.z})
        if not room then return false,why end
    end
    r[#r+1]=b
    if snap and snap.tail then r[#r+1]=snap.tail end
    W.routes[W.key(farm,k)]=r
    W.changed(farm,k)
    if #r>1 then W.parent(k,true) end
    if b.cross then return true,b.cross==3 and "stilePeg" or "gatePeg" end
    return true,#r==1 and "start" or (adjusted and "adjusted" or "pegged"),W.remaining(r)
end

local function duplicate(fence,k,ax,az,bx,bz)
    for _,other in ipairs(fence:getSegments()) do
        local a,_,b=other:getStartPos()
        local c,_,d=other:getEndPos()
        if a and c and W.overlap(ax,az,bx,bz,a,b,c,d,k==W.timber and .13 or .68) then return true end
    end
    return false
end
local function prepare(fence,id,ax,ay,az,bx,by,bz,splitFrom,provisional)
    if (fence.nextUniqueSegmentId or 0)>65535 or not fence:getSegmentTemplateById(id) then return end
    local part=fence:createNewSegment(id)
    if not part then return end
    if provisional then provisional[#provisional+1]=part end
    part:setStartPos(ax,ay,az)
    part:setEndPos(bx,by,bz)
    if splitFrom then
        -- The stream and save only retain endpoints. Use the new start as
        -- seed on every peer so untouched runs retain the same condition.
        part.isRebuiltFromSplit=true
    end
    if part:updateMeshes(true,not splitFrom) then
        local x,_,z=part:getActualEndPos()
        if x and W.distance(bx,bz,x,z)<.006 then return part end
    end
    if not provisional then part:delete() end
end
local function obstructed(seg,farm,ignore)
    if seg.getCanBeBuilt and not seg:getCanBeBuilt(farm) then return true end
    local hits={}
    seg:checkOverlap(hits,ignore)
    return next(hits)~=nil or seg:getHasBlockingOverlap(farm)
end
-- Clients subscribe on segment readStream. Direct server construction
-- bypasses that path. Only multiplayer missions have this terrain syncer.
function W.watchTerrain(seg)
    if g_currentMission.terrainDeformationSyncer and seg.registerTerrainHeightChangeCallbacks then
        seg:registerTerrainHeightChangeCallbacks()
    end
end
local function publish(p,seg)
    W.watchTerrain(seg)
    g_server:broadcastEvent(FenceSegmentEvent.new(p,seg),false,nil,p)
end
local function install(farm,k,player,p,f,spec,ax,ay,az,bx,by,bz,plan)
    local template=f:getSegmentTemplateById(spec.id)
    if not template or not template.gate or not template.gate.alignY
        or math.abs(template.gate.length-spec.length)>.001 then return false,"crossUnavailable" end
    if (f.nextUniqueSegmentId or 0)>65535 then return false,"limit" end
    local ok,why=W.crossingRoom(farm,spec,ax,az,bx,bz)
    if not ok then return false,why end
    local debit,reason=W.material(farm,k,player,1,true,spec,(ax+bx)/2,(az+bz)/2)
    if not debit then return false,reason end
    -- A true/validated mesh predicts exactly the same horizontal endpoint
    -- as the reel. Refuse a reshaped slope instead of opening a visible gap.
    local seg=f:createNewSegment(spec.id)
    if not seg then return false,"blocked" end
    seg:setStartPos(ax,ay,az)
    seg:setEndPos(bx,by,bz)
    if spec.reverse then seg:setIsReversed(true) end
    if not seg:updateMeshes(true,true) then seg:delete() return false,"crossSlope" end
    local x,_,z=seg:getActualEndPos()
    if not x or W.distance(x,z,bx,bz)>.005 then seg:delete() return false,"resurvey" end
    -- The measured endpoint becomes the new first peg. If a small change
    -- in grade makes any remaining span invalid, keep the whole plan, as
    -- clients and savegames must be able to accept the same continuation.
    local r=plan and plan.route or W.route(farm,k)
    if not plan and (r[2].snapEnd or r[2].closeLoop) and W.distance(x,z,bx,bz)>.004 then seg:delete() return false,"badFit" end
    if plan and #r==2 and W.distance(x,z,plan.bx,plan.bz)>.004 then seg:delete() return false,"badFit" end
    if #r>2 then
        local tail={{x=x,z=z,bays=0}}
        for i=3,#r do tail[i-1]=r[i] end
        -- When the gate is consumed, its paired return becomes a normal bay.
        -- Validate that future state without mutating the live survey.
        if tail[2].coupled then
            local p=tail[2]
            tail[2]={x=p.x,z=p.z,bays=p.bays,snapEnd=p.snapEnd,closeLoop=p.closeLoop}
        end
        if not W.validRun(tail,k) then seg:delete() return false,"resurvey" end
    end
    if obstructed(seg,farm) then seg:delete() return false,"swingBlocked" end
    if not seg:finalize() then seg:delete() return false,"blocked" end
    if not debit() then seg:delete() return false,"transfer" end
    publish(p,seg)
    r[2].x,r[2].z=x,z
    if plan then W.finishGap(farm,plan,x,z)
    else W.consume(farm,k) W.coverGaps(farm,ax,az,x,z) end
    return true,spec.id=="STEP_STILE" and "stileInstalled" or "gateInstalled",1
end
function W.build(farm,k,origin,hand,plan)
    local r=plan and plan.route or W.route(farm,k)
    local spec=W.nextCrossing(r)
    if spec and not hand then return false,"needMallet" end
    local ax,az,bx,bz=W.nextBay(r)
    if not ax then return false,"empty" end
    if not plan then
        local clear,reason=W.checkSurveyEnds(farm,k,r)
        if not clear then return false,reason end
    end
    local ok,reason,ay,by=W.land(farm,ax,az,bx,bz)
    if not ok then return false,reason end
    local p,err=W.parent(k,true)
    if not p then return false,err end
    if busy(p) then return false,"wait" end
    local f=p:getFence()
    if duplicate(f,k,ax,az,bx,bz) then return false,"occupied" end
    if conflicts(k,ax,az,bx,bz,spec,r,3) then return false,"swingLine" end
    if spec then return install(farm,k,origin,p,f,spec,ax,ay,az,bx,by,bz,plan) end
    local seg=prepare(f,"SEGMENT",ax,ay,az,bx,by,bz)
    if not seg then return false,"blocked" end
    if obstructed(seg,farm,k==W.timber and not hand and origin.rootNode or nil) then
        seg:delete()
        return false,"blocked"
    end
    local n
    if k==W.timber then
        n=0
        for _ in seg:iteratorPoles() do n=n+1 end
        n=math.max(1,n) -- one set of rails even when closing two existing ends
    else
        n=W.stoneCost(W.distance(ax,az,bx,bz))
    end
    local debit,why,need=W.material(farm,k,origin,n,hand)
    if not debit then seg:delete() return false,why,need end
    if not seg:finalize() then seg:delete() return false,"blocked" end
    if not debit() then seg:delete() return false,"transfer" end
    publish(p,seg)
    W.age.get(k,seg)
    if plan then W.finishGap(farm,plan,bx,bz) return true,"gapBuilt",n end
    W.consume(farm,k)
    W.coverGaps(farm,ax,az,bx,bz)
    return true,W.route(farm,k) and "built" or "complete",n
end

-- A native construction stroke can contain hundreds of panels. Choose by
-- actual panel centre, never by the start of the entire stroke. For the
-- tractor a repair is a parallel pass on either side of the existing run.
local function nearest(f,k,x,z,dx,dz,hand)
    local best,score
    local isWood=k==W.timber and not hand
    local range=isWood and 2.85 or 3.5
    for _,seg in ipairs(f:getSegments()) do
        -- A sound bay still occupies its place in the line. Rank it first
        -- if it is the target so repeated / simultaneous repairs cannot
        -- drift along the wall spending stone on adjacent sections.
        local damaged=W.specs[k].repairs[seg:getId()]
        if hand and (seg:getId()=="FIELD_GATE" or seg:getId()=="STEP_STILE") then
            -- Crossings have no panels. Treat the entire span as sound,
            -- including each end, using the same aim bias as the panel
            -- metric below (squared distance from a point 90 cm ahead).
            local sx,_,sz=seg:getStartPos()
            local ex,_,ez=seg:getActualEndPos()
            if sx and ex then
                local d=W.relative(x+.9*dx,z+.9*dz,sx,sz,ex,ez)
                local metric=d*d-.81*(dx*dx+dz*dz)
                if W.relative(x,z,sx,sz,ex,ez)<=range and (not score or metric<=score+.0001) then
                    score,best=metric,nil
                end
            end
        elseif (damaged or seg:getId()=="SEGMENT") and not seg.parentBackup and not seg.pendingUpdateTimer then
            local sx,_,sz=seg:getStartPos()
            local ex,_,ez=seg:getEndPos()
            if sx and ex and W.relative(x,z,sx,sz,ex,ez)<=range+.15 then
                for ordinal,panel in seg:iteratorPanels() do
                    local ax,ay,az,bx,by,bz,first,last=seg:getSegmentPartStartEnd(panel)
                    if ax and bx then
                        local vx,vz=(ax+bx)*.5-x,(az+bz)*.5-z
                        local dist=vx*vx+vz*vz
                        local along=vx*dx+vz*dz
                        local lane=not isWood or (math.abs(along)<.46 and
                            math.abs((bx-ax)*dx+(bz-az)*dz)>.67*W.distance(ax,az,bx,bz))
                        local metric=dist-(isWood and 0 or 1.8*along)
                        if lane and dist<=range^2 and (not score or metric<score-.0001 or (not damaged and metric<=score+.0001)) then
                            score=metric
                            best={seg=seg,ordinal=ordinal,ax=ax,ay=ay,az=az,bx=bx,by=by,bz=bz,first=first,last=last}
                        end
                    end
                end
            end
        end
    end
    if best and W.specs[k].repairs[best.seg:getId()] then return best end
end
local function boundaries(seg)
    local sections={}
    for i,node in seg:iteratorPanels() do
        local x,y,z,ex,ey,ez=seg:getSegmentPartStartEnd(node)
        if not x or not ex then return end
        sections[i]={ax=x,ay=y,az=z,bx=ex,by=ey,bz=ez}
    end
    return sections
end
local function samePieces(seg,original,first,last)
    local kept=boundaries(seg)
    if not kept or #kept~=last-first+1 then return false end
    for i,item in ipairs(kept) do
        if not W.sameSpan(item,original[first+i-1]) then return false end
    end
    return true
end

-- A long construction stroke owns several physical bays. Stage like-for-like
-- runs and verify *every* joint before charging the player or replacing it.
-- A calendar change has no input actor, purchase, sale or material transfer.
W.fenceBusy=busy
function W.changeBays(p,k,old,changes,order,debit,farm)
    local f=p:getFence()
    if busy(p) or f:getSegmentById(old.id)~=old or old.notYetFinalized
        or old.parentBackup or old.pendingUpdateTimer then return false,"wait" end
    local pieces=boundaries(old)
    if not pieces or #pieces==0 or (order and not pieces[order]) then return false,"changed" end
    local runs={}
    for i,span in ipairs(pieces) do
        local id=changes[i] or old:getId()
        if not W.age.rank(k,id) or not f:getSegmentTemplateById(id) then return false,"blocked" end
        local previous=runs[#runs]
        if previous and previous.id==id then previous.last=i
        else runs[#runs+1]={id=id,first=i,last=i} end
    end
    if f.nextUniqueSegmentId+#runs-1>65535 then return false,"limit" end
    -- Preserve the original repair order. The repaired bay takes its posts
    -- first, then the surviving ends reuse them.
    if order and order>1 then table.insert(runs,1,table.remove(runs,2)) end
    local parts={}
    local records=W.age.get(k,old)
    if not records or #records~=#pieces then return false,"changed" end
    old:removeFromPhysics()
    f:removeSegment(old)
    local function rollback(code)
        f:addSegment(old)
        for i=#parts,1,-1 do parts[i]:delete() end
        old:addToPhysics()
        return false,code
    end
    for _,run in ipairs(runs) do
        local a,b=pieces[run.first],pieces[run.last]
        local manual=debit and run.first==order
        local part=prepare(f,run.id,a.ax,a.ay,a.az,b.bx,b.by,b.bz,not manual,parts)
        if not part or (manual and obstructed(part,farm)) or not part:finalize()
            or not samePieces(part,pieces,run.first,run.last) then return rollback("blocked") end
    end
    if debit and not debit() then return rollback("transfer") end
    W.age.commit(k,old,parts,runs,records,changes,not order)
    local removed=old.id
    old:delete()
    g_server:broadcastEvent(FenceDeleteSegmentEvent.new(p,removed),false,nil,p)
    g_messageCenter:publish(FenceDeleteSegmentEvent,p,old)
    for _,seg in ipairs(parts) do publish(p,seg) end
    return true
end

function W.repairBay(farm,k,origin,p,hit,hand,patch)
    local f,old=p:getFence(),hit.seg
    if not f:getAllowSegmentDeletion() or not old:getCanBeDeleted() or not old:getCanBeModifiedByFarmId(farm) then return false,"land" end
    local ax,az,bx,bz=hit.ax,hit.az,hit.bx,hit.bz
    local ok,why=W.land(farm,ax,az,bx,bz)
    if not ok then return false,why end
    if conflicts(k,ax,az,bx,bz) then return false,"swingLine" end
    local id=old:getId()
    if not W.specs[k].repairs[id] then return false,"none" end
    local n=k==W.timber and 1 or W.stoneCost(W.distance(ax,az,bx,bz),id)
    if patch then
        if not hand or not W.age.canBrace(k,old,hit.ordinal) then return false,"noBrace" end
        n=.5
    end
    local debit,reason,need=W.material(farm,k,origin,n,hand)
    if not debit then
        if patch then return false,"braceStock" end
        return false,reason,need
    end
    local change={[hit.ordinal]=patch and "PATCHED" or "SEGMENT"}
    local done,code=W.changeBays(p,k,old,change,hit.ordinal,debit,farm)
    if not done then return false,code end
    return true,patch and "braced" or "mended",n
end
function W.mend(farm,k,origin,x,z,dx,dz,hand)
    local p,err=W.parent(k,false)
    if not p then return false,err end
    if busy(p) then return false,"wait" end
    local hit=nearest(p:getFence(),k,x,z,dx,dz,hand)
    if not hit then return false,"none" end
    return W.repairBay(farm,k,origin,p,hit,hand,false)
end

-- Check the entire opening including future bays. A T or diagonal through
-- its interior is an obstruction even when neither run has a collider.
-- End-only contact is intentional, especially a short rail against stone.
local function blocksOpening(fence,material,plan,ax,az)
    local width=material==W.stone and .68 or .13
    for _,other in ipairs(fence:getSegments()) do
        local x,_,z=other:getStartPos()
        local ex,_,ez=other:getEndPos()
        if x and ex then
            local _,u,h,l=W.relative(x,z,ax,az,plan.bx,plan.bz)
            local _,v,j=W.relative(ex,ez,ax,az,plan.bx,plan.bz)
            if math.max(u,v)>.005 and math.min(u,v)<l-.005 and math.min(h,j)<width and math.max(h,j)>-width then
                if h*j<=0 and math.abs(h-j)>.00001 then
                    local cut=u+(v-u)*h/(h-j)
                    if cut>.005 and cut<l-.005 then return true end
                end
                if W.overlap(ax,az,plan.bx,plan.bz,x,z,ex,ez,width) then return true end
                for i=2,#plan.route do
                    local a,b=plan.route[i-1],plan.route[i]
                    local px,pz=a.x,a.z
                    for bay=1,b.bays do
                        local nx,nz=W.point(a.x,a.z,b.x,b.z,bay/b.bays)
                        if W.overlap(px,pz,nx,nz,x,z,ex,ez,width) then return true end
                        px,pz=nx,nz
                    end
                end
            end
        end
    end
    return false
end

-- All permissions, extents and costs for a gap are derived again here.
-- Test the entire plan for existing runs, ownership, swing and terrain
-- before accepting the first kit. Each subsequent stroke pays for one bay.
function W.fillGap(farm,player,plan)
    local route,k=plan.route,plan.k
    local x,_,z=player:getPosition()
    local ax,az,bx,bz=W.nextBay(route)
    if W.relative(x,z,ax,az,bx,bz)>3.25 or W.distance(x,z,(ax+bx)*.5,(az+bz)*.5)>4 then return false,"walk" end
    local clear,reason=W.checkOpening(farm,plan)
    if not clear then return false,reason end
    local ok,why,n=W.build(farm,k,player,true,plan)
    if not ok then return false,why,n end
    if #route==3 then return true,k==W.timber and "returnWood" or "returnStone",route[3].bays end
    if route[2].cross then return true,why,n end
    if k==W.stone then return true,route[2].bays==1 and "stoneDone" or "stoneBuilt",n end
    return true,route[2].bays==1 and "woodDone" or "woodBuilt",n
end
function W.checkOpening(farm,plan)
    local route,k=plan.route,plan.k
    local ax,az=route[1].x,route[1].z
    for material=1,2 do
        local p,why=W.parent(material,false)
        if why=="wait" or (p and busy(p)) then return false,"wait" end
        if p and blocksOpening(p:getFence(),material,plan,ax,az) then return false,"occupied" end
    end
    for i=2,#route do
        local a,b=route[i-1],route[i]
        local spec=W.crossings[b.cross]
        if conflicts(k,a.x,a.z,b.x,b.z,spec,route,i+1) then return false,"swingLine" end
        local px,pz=a.x,a.z
        for j=1,b.bays do
            local nx,nz=W.point(a.x,a.z,b.x,b.z,j/b.bays)
            local ok,why=W.land(farm,px,pz,nx,nz)
            if not ok then return false,why end
            px,pz=nx,nz
        end
    end
    return true
end

function W.canRemove(farm,hit)
    local p,old=hit.parent,hit.seg
    if W.parent(hit.k,false)~=p or busy(p) or p:getFence():getSegmentById(old.id)~=old
        or old.parentBackup or old.pendingUpdateTimer or old.notYetFinalized then return false,"changed" end
    if not p:getFence():getAllowSegmentDeletion() or not old:getCanBeDeleted()
        or not old:getCanBeModifiedByFarmId(farm) then return false,"land" end
    if hit.cross==1 then
        if not old.animatedObjects or not old.animatedObjects[1] then return false,"closeGate" end
        for _,obj in ipairs(old.animatedObjects) do
            local a=obj.animation
            if not a or a.time~=0 or a.direction~=0 then return false,"closeGate" end
        end
    end
    return W.land(farm,hit.ax,hit.az,hit.bx,hit.bz)
end
-- Complete a single, already verified transaction. In a multi-panel stroke
-- both surviving meshes must retain every original joint and condition.
-- Never unregister a gate (with its live animation) before its kit exists.
function W.removeOne(farm,hit,openings,accept)
    local old,p=hit.seg,hit.parent
    local f=p:getFence()
    local sx,sy,sz=old:getStartPos()
    local ex,ey,ez=old:getEndPos()
    local parts={}
    local pieces=not hit.cross and boundaries(old)
    if not hit.cross and (not pieces or not W.sameSpan(pieces[hit.ordinal],
        {ax=hit.ax,az=hit.az,bx=hit.bx,bz=hit.bz})) then return false,"changed" end
    if pieces then W.age.get(hit.k,old) end
    local split=pieces and #pieces>1
    if split then
        local count=(hit.ordinal>1 and 1 or 0)+(hit.ordinal<#pieces and 1 or 0)
        if f.nextUniqueSegmentId+count-1>65535 then return false,"limit" end
        old:removeFromPhysics()
        f:removeSegment(old)
    end
    local function rollback(code)
        if split then
            f:addSegment(old)
            for i=#parts,1,-1 do parts[i]:delete() end
            old:addToPhysics()
        end
        return false,code
    end
    local function keep(i,j,x,y,z,tx,ty,tz)
        if i>j then return true end
        local seg=prepare(f,hit.id,x,y,z,tx,ty,tz,old,parts)
        return seg and seg:finalize() and samePieces(seg,pieces,i,j)
    end
    if split and (not keep(1,hit.ordinal-1,sx,sy,sz,hit.ax,hit.ay,hit.az)
        or not keep(hit.ordinal+1,#pieces,hit.bx,hit.by,hit.bz,ex,ey,ez)) then return rollback("blocked") end

    -- Native delete rebuilds an exposed neighbour. Clients reuse the old
    -- streamed post flags, so send any changed flags after the native events.
    local neighbours={}
    if hit.k==W.timber then
        for _,v in ipairs(f:getSegments()) do
            if v~=old and not v.parentBackup and v.metadata.poles then
                local a,_,b=v:getStartPos()
                local c,_,d=v:getEndPos()
                if a and c and (W.distance(a,b,sx,sz)<.1 or W.distance(c,d,sx,sz)<.1
                    or W.distance(a,b,ex,ez)<.1 or W.distance(c,d,ex,ez)<.1) then
                    neighbours[v]={v.hasStartPole,v.hasEndPole}
                end
            end
        end
    end
    if not accept() then return rollback("transfer") end
    if pieces then W.age.survivors(hit.k,old,parts) end
    local removed=old.id
    old:delete()
    if f:getNumSegments()==0 then
        p:delete()
    else
        g_server:broadcastEvent(FenceDeleteSegmentEvent.new(p,removed),false,nil,p)
        for _,seg in ipairs(parts) do publish(p,seg) end
        for v,flags in pairs(neighbours) do
            if v.hasStartPole~=flags[1] or v.hasEndPole~=flags[2] then W.postUpdate(p,v) end
        end
    end
    g_messageCenter:publish(FenceDeleteSegmentEvent,p,old)
    W.gapsChanged(farm,openings)
    return true
end
