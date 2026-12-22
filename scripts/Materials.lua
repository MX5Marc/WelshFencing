-- Supply is owned, physical stock. Use the native fill units for mass, save,
-- full level replication, pallet contents and automatic empty pallet removal.
local W=WelshFencing
local palletXML=W.directory.."objects/pallets/postPallet.xml"
local machineXML=W.directory.."objects/implements/dp200.xml"
local handXML=W.directory.."objects/handTools/surveyReel.xml"
local malletXML=W.directory.."objects/handTools/fencingMallet.xml"

local function alive(obj)
    return obj and not obj.isDeleted and not obj.markedForDeletion and obj:getIsSynchronized()
end
function W.sameFile(file,expected)
    return file and file:gsub("\\","/"):lower()==expected:gsub("\\","/"):lower()
end

-- The controlling player is resolved anew at every job. The sender may only
-- operate their owned, held tool or the implement on the tractor they drive.
function W.operator(player,connection,permission)
    if not g_server or not player or not g_currentMission.isRunning then return end
    local farm=player:getFarmId()
    if not farm or farm<1 or not g_farmManager:getFarmById(farm) then return end
    local user=g_currentMission.userManager:getUserByUserId(player.userId)
    local owner=user and user:getConnection()
    if player~=g_localPlayer then
        if not owner or owner:getIsServer() or owner:getIsLocal() or g_currentMission:getPlayerByConnection(owner)~=player then return end
    end
    if connection and (owner~=connection or g_currentMission:getPlayerByConnection(connection)~=player) then return end
    if not g_currentMission:getHasPlayerPermission(permission or Farm.PERMISSION.BUY_PLACEABLE,owner,farm) then return end
    return farm
end
function W.surveyor(connection,mallet,permission)
    local player
    if connection then player=g_currentMission:getPlayerByConnection(connection) else player=g_localPlayer end
    local farm=W.operator(player,connection,permission)
    if not farm or player:getIsInVehicle() then return end
    local kit=player:getHeldHandTool()
    if not alive(kit) or (mallet and not kit.wfMallet) or (not mallet and not kit.wfSurvey)
        or not W.sameFile(kit.configFileName,mallet and malletXML or handXML)
        or kit:getOwnerFarmId()~=farm or kit:getCarryingPlayer()~=player or not kit:getIsHeld() then return end
    return farm,player,kit
end
function W.driver(tool,connection)
    if not tool or not tool.wfPostDriver or not alive(tool) or not W.sameFile(tool.configFileName,machineXML) then return end
    local tractor=tool:getRootVehicle()
    local id=tractor and tractor.spec_enterable and tractor.spec_enterable.controllerUserId
    if not id or id<=0 or tractor==tool or not tool:getAttacherVehicle()
        or not tractor:getIsControlled() or tractor:getIsAIActive() then return end
    local player=g_currentMission.playerSystem:getPlayerByUserId(id)
    if not player or player.userId~=id or not player:getIsInVehicle() or player:getCurrentVehicle()~=tractor then return end
    local farm=W.operator(player,connection)
    if farm and farm==tractor:getActiveFarm() and farm==tool:getOwnerFarmId() then
        return farm,player,tractor
    end
end

local function stopped(v)
    return math.abs(v:getLastSpeed())<.5 and math.abs(v:getLastSpeed(true))<.5
end
local function isTrailer(v)
    return v.spec_trailer and v.spec_dischargeable and v:getTipState()==Trailer.TIPSTATE_CLOSED
        and v:getDischargeState()==Dischargeable.DISCHARGE_STATE_OFF
end
-- Never replace a small remainder of another crop. The game's ordinary
-- fill-type change threshold would allow that. Require one whole return.
local function canReceive(v,index,kind,amount,farm)
    local level=v:getFillUnitFillLevel(index)
    if not level or (level>0 and v:getFillUnitFillType(index)~=kind)
        or not v:getFillUnitSupportsToolTypeAndFillType(index,ToolType.UNDEFINED,kind)
        or not v:getFillUnitAllowsFillType(index,kind)
        or (v.getIsFillAllowedFromFarm and not v:getIsFillAllowedFromFarm(farm))
        or (v:getFillUnitFreeCapacity(index,kind,farm) or 0)<amount then return false end
    local unit=v:getFillUnits()[index]
    if unit and not unit.ignoreFillLimit and g_currentMission.missionInfo.trailerFillLimit then
        local fill=g_fillTypeManager:getFillTypeByIndex(kind)
        if fill and fill.massPerLiter>0 and v:getAvailableComponentMass()<amount*fill.massPerLiter then return false end
    end
    return true
end
local function supplier(farm,origin,kind,minimum,hand,kit,cx,cz,returning)
    local stone=kind==FillType.STONE
    local radius=(stone or kit) and 10 or 6
    local ax,ay,az
    if kit then ax,ay,az=cx,W.height(cx,cz),cz
    elseif stone or hand then ax,ay,az=origin:getPosition()
    else ax,ay,az=getWorldTranslation(origin.rootNode) end
    local function eligible(v)
        if stone then return isTrailer(v) end
        if kit then return v.isRegistered~=false and v.isVehicleSaved~=false and v.spec_pallet and W.sameFile(v.configFileName,W.directory..kit.kit..".xml") end
        if v.spec_pallet then return W.sameFile(v.configFileName,palletXML) end
        return hand and v.wfPostDriver and not v.wfPostDriver.enabled
            and W.sameFile(v.configFileName,machineXML)
    end
    local best,slot,quantity
    local nearest=radius^2
    for _,v in ipairs(g_currentMission.vehicleSystem.vehicles) do
        if v.spec_fillUnit and alive(v) and v:getOwnerFarmId()==farm
            and eligible(v) and stopped(v) then
            for index,_ in ipairs(v:getFillUnits()) do
                if (returning and canReceive(v,index,kind,minimum,farm)) or (not returning and v:getFillUnitFillType(index)==kind) then
                    local litres=v:getFillUnitFillLevel(index)
                    local node=v:getFillUnitExactFillRootNode(index) or v:getFillUnitRootNode(index) or v.rootNode
                    if node and node~=0 and (returning or litres>=minimum) then
                        local x,y,z=getWorldTranslation(node)
                        local d=(x-ax)^2+(y-ay)^2+(z-az)^2
                        if d<=nearest then best,slot,quantity,nearest=v,index,litres,d end
                    end
                end
            end
        end
    end
    return best,slot,quantity
end

local function change(v,farm,index,typeId,amount)
    return v:addFillUnitFillLevel(farm,index,amount,typeId,ToolType.UNDEFINED) or 0
end
local function revert(v,farm,index,typeId,actual)
    if actual==0 then return end
    if v.isDeleted or math.abs(change(v,farm,index,typeId,-actual)+actual)>.001 then
        Logging.error("Welsh Fencing: a third-party fill unit refused the compensating transfer. Check the material balance.")
    end
end
function W.stockText(n)
    return (string.format("%.3f",n):gsub("0+$",""):gsub("[.,]$",""))
end
function W.rackLevel(tool)
    if not FillType.WF_FENCEPOST or tool:getFillUnitFillType(1)~=FillType.WF_FENCEPOST then return 0 end
    return tool:getFillUnitFillLevel(1)
end
function W.posts(tool)
    return math.min(25,math.floor(W.rackLevel(tool)+.0001))
end
function W.refill(tool,farm)
    if not stopped(tool) then return false,"stop" end
    local kind=FillType.WF_FENCEPOST
    if not kind then return false,"noPallet" end
    local room=tool:getFillUnitFreeCapacity(1,kind,farm)
    if room<.125 then return false,"full" end
    local pallet,slot,count=supplier(farm,tool,kind,.125)
    if not pallet then return false,"noPallet" end
    local n=math.min(room,count)
    -- The last post can delete its source. Accept the entire transfer first.
    local stored=change(tool,farm,1,kind,n)
    if stored~=n then
        revert(tool,farm,1,kind,stored)
        return false,"transfer"
    end
    local removed=change(pallet,farm,slot,kind,-stored)
    if removed~=-stored then
        revert(pallet,farm,slot,kind,removed)
        revert(tool,farm,1,kind,stored)
        return false,"transfer"
    end
    return true,"loaded",math.floor(.5+8*W.rackLevel(tool))
end
function W.material(farm,k,origin,n,hand,kit,cx,cz)
    local source,slot,kind
    if kit then
        kind=FillType[kit.fill]
        if not hand or not kind or n~=1 then return nil,kit.missing end
        source,slot=supplier(farm,origin,kind,1,true,kit,cx,cz)
        if not source then return nil,kit.missing end
    elseif k==W.timber and hand then
        kind=FillType.WF_FENCEPOST
        if not kind or n<=0 then return nil,"handStock",n end
        source,slot=supplier(farm,origin,kind,n,true)
        if not source then return nil,"handStock",n end
    elseif k==W.timber then
        if n<=0 or W.posts(origin)<n then return nil,"stock",math.max(1,n) end
        source,slot,kind=origin,1,FillType.WF_FENCEPOST
    else
        kind=FillType.STONE
        if not kind then return nil,"stone",n end
        source,slot=supplier(farm,origin,kind,n)
        if not source then return nil,"stone",n end
    end
    -- Only call this once all the new native meshes have finalized. A
    -- partial refusal is restored and the provisional fence is rolled back.
    return function()
        local amount=change(source,farm,slot,kind,-n)
        if math.abs(amount+n)>.0001 then
            revert(source,farm,slot,kind,amount)
            return false
        end
        return true
    end
end

-- Eighths of a post set are exactly representable in a full-level fill
-- unit. No player balance or special inventory is required across saves.
local eighths={SEGMENT=6,WEATHERED=4,FAILING=2,PATCHED=2,BROKEN=1}
function W.yieldFor(hit)
    if hit.k==W.timber then return (eighths[hit.id] or 0)/8 end
    local loss=W.specs[W.stone].repairs[hit.id] or 0
    return math.floor(.5+W.distance(hit.ax,hit.az,hit.bx,hit.bz)*640*(1-loss))
end
function W.recover(farm,player,hit)
    local timber=hit.k==W.timber
    local kind=FillType[timber and "WF_FENCEPOST" or "STONE"]
    local n=W.yieldFor(hit)
    local reason=timber and "postRoom" or "stoneRoom"
    if not kind or n<=0 then return nil,reason end
    local receiver,index=supplier(farm,player,kind,n,true,nil,nil,nil,true)
    if not receiver then return nil,reason,timber and n*8 or n end
    return function()
        if not alive(receiver) or not canReceive(receiver,index,kind,n,farm) then return false end
        local actual=change(receiver,farm,index,kind,n)
        if math.abs(actual-n)>.00001 then
            revert(receiver,farm,index,kind,actual)
            return false
        end
        return true
    end,timber and "tookWood" or "tookStone",timber and n*8 or n
end
