-- Use the same one-unit pallets sold by the shop. Keep the crossing in
-- service until the server can commit a complete, owned, physical kit.
local W=WelshFencing
local function footprint(site,farm)
    local low,high=math.huge,-math.huge
    local areas=g_currentMission.environmentAreaSystem
    local steps=math.ceil(site.hl*5)
    for i=-2,2 do
        for j=-steps,steps do
            local side,along=site.hw*i/2,site.hl*j/steps
            local x=site.x+site.dx*along-site.dz*side
            local z=site.z+site.dz*along+site.dx*side
            local y=W.height(x,z)
            if not g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farm,x,z)
                or PlacementUtil.isInsideRestrictedZone(g_currentMission.restrictedZones,x,y,z,false)
                or (areas:getWaterYAtWorldPosition(x,y,z) or -2000)>=y then return end
            low,high=math.min(low,y),math.max(high,y)
            if high-low>.24 then return end
        end
    end
    local test={free=true}
    function test:probe(node)
        if node~=0 and node~=g_terrainNode and not getHasTrigger(node) then self.free=false return false end
        return true
    end
    local mask=CollisionFlag.VEHICLE+CollisionFlag.PLAYER+CollisionFlag.DYNAMIC_OBJECT
        +CollisionFlag.TREE+CollisionFlag.STATIC_OBJECT+CollisionFlag.BUILDING
    local top=high+1.05
    overlapBox(site.x,(top+low)/2,site.z,0,site.yaw,0,site.hw,(top-low)/2+.03,site.hl,
        "probe",test,mask,true,true,true,true)
    if test.free then return high+.2 end
end
local function findSite(farm,player,hit)
    local x,z=(hit.ax+hit.bx)*.5,(hit.az+hit.bz)*.5
    local l=W.distance(hit.ax,hit.az,hit.bx,hit.bz)
    local dx,dz=(hit.bx-hit.ax)/l,(hit.bz-hit.az)/l
    local px,_,pz=player:getPosition()
    local side=(pz-z)*dx-(px-x)*dz>=0 and 1 or -1
    local gate=hit.cross==1
    -- Prefer the side outside the swing. At 5.85 m the
    -- full pallet also clears either rotation if the gate is reversed.
    if gate then side=hit.seg:getIsReversed() and 1 or -1 end
    local offsets=gate and {2.15,3.75,5.85,-5.85,-3.75,-2.15} or {2.15,-2.15,3.75,-3.75,5.35,-5.35}
    for _,offset in ipairs(offsets) do
        local site={x=x-dz*side*offset,z=z+dx*side*offset,dx=dx,dz=dz,
            yaw=math.atan2(dx,dz),hw=gate and .88 or .735,hl=gate and 2.55 or 1.21}
        site.y=footprint(site,farm)
        if site.y then return site end
    end
end
local function capacity(n)
    return g_currentMission.slotSystem:getCanAddLimitedObjects(SlotSystem.LIMITED_OBJECT_PALLET,n)
end
local function commit(job,list,state)
    local v=list and list[1]
    local spec,site=job.spec,job.site
    if state~=VehicleLoadingState.OK or not v or #list~=1 or v.isDeleted or v.markedForDeletion
        or not v.spec_pallet or not v.spec_fillUnit or not v:getIsSynchronized()
        or v.isRegistered or v.isAddedToPhysics or v.isVehicleSaved
        or not W.sameFile(v.configFileName,W.directory..spec.kit..".xml")
        or v:getOwnerFarmId()~=job.farm or v:getFillUnitFillType(1)~=FillType[spec.fill]
        or v:getFillUnitFillLevel(1)~=1 then return false,"kitFailed" end
    local farm,player,tool=W.surveyor(job.connection,true,Farm.PERMISSION.SELL_PLACEABLE)
    if farm~=job.farm or player~=job.player or tool~=job.tool then return false,"changed" end
    local hit,reason=W.revalidateTarget(job,farm,player)
    if not hit then return false,reason end
    local openings,why=W.withOpening(farm,hit)
    if not openings then return false,why end
    local height=footprint(site,farm)
    if not height or math.abs(height-site.y)>.025 then return false,"kitRoom" end
    local x,y,z=getWorldTranslation(v.rootNode)
    if W.distance(x,z,site.x,site.z)>.08 or math.abs(y-site.y)>.10 then return false,"kitRoom" end
    if not capacity(0) then return false,"kitLimit" end
    local ok,code=W.removeOne(farm,hit,openings,function()
        if not v:addToPhysics() then return false end
        v.isVehicleSaved=true
        v:register()
        return v.isRegistered==true
    end)
    if not ok then return false,code end
    return true,hit.cross==1 and "liftGate" or "liftStile"
end
local function loaded(_,vehicles,state,job)
    if job.finished then return end
    job.finished=true
    local active=W.lifting==job and job.mission==g_currentMission and g_server and W.ready
    local ok,code
    if active then ok,code=commit(job,vehicles,state) end
    if not ok then
        for _,v in ipairs(vehicles or {}) do
            if not v.isDeleted and not v.markedForDeletion then
                v.isVehicleSaved=false
                v:delete()
            end
        end
    end
    if W.lifting==job then W.lifting=nil end
    if active then W.tell(job.player,code) end
end
function W.liftKit(job)
    if W.lifting then return false,"wait" end
    local spec=W.crossings[job.hit.cross]
    local item=g_storeManager:getItemByXMLFilename(W.directory..spec.kit..".xml")
    if not item or not FillType[spec.fill] or item.bundleInfo then return false,"crossUnavailable" end
    if not capacity(1) or not g_currentMission.slotSystem:hasEnoughSlots(item) then return false,"kitLimit" end
    local site=findSite(job.farm,job.player,job.hit)
    if not site then return false,"kitRoom" end
    local data=VehicleLoadingData.new()
    data:setStoreItem(item)
    data:setIgnoreShopOffset(true)
    data:setPosition(site.x,site.y,site.z)
    data:setRotation(0,site.yaw,0)
    data:setPropertyState(VehiclePropertyState.OWNED)
    data:setOwnerFarmId(job.farm)
    data:setIsSaved(false)
    data:setIsRegistered(false)
    data:setAddToPhysics(false)
    job.spec,job.site,job.mission=spec,site,g_currentMission
    W.lifting=job
    data:load(loaded,W,job)
    return true -- only the callback may announce success
end
