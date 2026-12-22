-- One unbuilt timber run and one unbuilt stone run per farm. Never persist
-- scene IDs, a player's equipment state or an active hammer.
local W=WelshFencing
local file="/welshFencingSurvey.xml"
local function save(info)
    if not g_server or not W.ready or not g_currentMission or g_currentMission.missionInfo~=info
        or not info.isValid or not info.savegameDirectory then return end
    local xml=XMLFile.create("wfSurveySave",info.savegameDirectory..file,"survey")
    if not xml then return end
    xml:setInt("survey#format",2)
    local index=0
    for key,r in pairs(W.routes) do
        local farm,k=math.floor(key/2),key%2+1
        if g_farmManager:getFarmById(farm) and W.validRun(r,k) then
            local path=string.format("survey.line(%d)",index)
            xml:setInt(path.."#farm",farm)
            xml:setInt(path.."#material",k)
            for i,p in ipairs(r) do
                local slot=string.format("%s.peg(%d)",path,i-1)
                xml:setFloat(slot.."#x",p.x)
                xml:setFloat(slot.."#z",p.z)
                xml:setInt(slot.."#bays",p.bays)
                if p.cross then xml:setInt(slot.."#crossing",p.cross) end
                if p.snapEnd then xml:setInt(slot.."#snapEnd",p.snapEnd) end
                if p.closeLoop then xml:setInt(slot.."#closeLoop",1) end
                if p.coupled then xml:setInt(slot.."#crossingReturn",1) end
            end
            index=index+1
        end
    end
    index=0
    for farm,list in pairs(W.gaps) do
        if g_farmManager:getFarmById(farm) then
            for _,g in ipairs(list) do
                if W.validGap(g) then
                    local path=string.format("survey.gap(%d)",index)
                    xml:setInt(path.."#farm",farm)
                    xml:setInt(path.."#material",g.k)
                    for _,key in ipairs({"ax","az","bx","bz"}) do xml:setFloat(path.."#"..key,g[key]) end
                    index=index+1
                end
            end
        end
    end
    W.age.save(xml)
    xml:save()
    xml:delete()
end
local function restore(mission)
    if W.ready or not mission or g_currentMission~=mission then return end
    W.ready=true
    if not g_server then return end
    if not mission.missionInfo.isValid then W.age.restore(nil) return end
    if mission.terrainDeformationSyncer then
        for k=1,2 do
            local parent=W.parent(k,false)
            if parent then
                for _,seg in ipairs(parent:getFence():getSegments()) do
                    if seg:getId()=="SEGMENT" or W.specs[k].repairs[seg:getId()] then W.watchTerrain(seg) end
                end
            end
        end
    end
    local dir=mission.missionInfo.savegameDirectory
    local xml=dir and XMLFile.loadIfExists("wfSurveyLoad",dir..file)
    if not xml then W.age.restore(nil) return end
    local format=xml:getInt("survey#format")
    if format==1 or format==2 then
        for _,line in xml:iterator("survey.line") do
            local farm=xml:getInt(line.."#farm",0)
            local k=xml:getInt(line.."#material",0)
            local r={}
            for i,peg in xml:iterator(line..".peg") do
                r[i]={x=xml:getFloat(peg.."#x"),z=xml:getFloat(peg.."#z"),bays=xml:getInt(peg.."#bays")}
                if format==2 then
                    r[i].cross=xml:getInt(peg.."#crossing",0)
                    r[i].snapEnd=xml:getInt(peg.."#snapEnd")
                    r[i].closeLoop=xml:getInt(peg.."#closeLoop",0)==1 or nil
                    r[i].coupled=xml:getInt(peg.."#crossingReturn",0)==1 or nil
                end
                if i>W.maxPegs then break end
            end
            if g_farmManager.mergedFarms then farm=g_farmManager.mergedFarms[farm] or farm end
            if farm>0 and g_farmManager:getFarmById(farm) and W.validRun(r,k) and not W.route(farm,k) then
                W.routes[W.key(farm,k)]=r
                W.revisions[W.key(farm,k)]=1
            else
                Logging.warning("Welsh Fencing: ignored an invalid, duplicate or orphan survey.")
            end
        end
        if format==2 then
            for _,path in xml:iterator("survey.gap") do
                local farm=xml:getInt(path.."#farm",0)
                if g_farmManager.mergedFarms then farm=g_farmManager.mergedFarms[farm] or farm end
                local g={k=xml:getInt(path.."#material",0)}
                for _,key in ipairs({"ax","az","bx","bz"}) do g[key]=xml:getFloat(path.."#"..key) end
                if farm>0 and g_farmManager:getFarmById(farm) and W.validGap(g) then
                    local list=W.withOpening(farm,g)
                    if list then W.gaps[farm],W.gapVersions[farm]=list,1 end
                end
            end
        end
    else
        Logging.warning("Welsh Fencing: unrecognised survey file version.")
    end
    W.age.restore((format==1 or format==2) and xml or nil)
    xml:delete()
end
function W:farmRemoved(farm)
    if not farm then return end
    W.age.announced[farm]=nil
    W.gaps[farm],W.gapVersions[farm]=nil,nil
    for id,job in pairs(W.removal) do if job.farm==farm then W.removal[id]=nil end end
    if W.lifting and W.lifting.farm==farm then W.lifting=nil end
    for k=1,2 do
        local id=W.key(farm,k)
        W.routes[id],W.revisions[id]=nil,nil
    end
    W.markerDirty=true
end
function W:loadMap()
    W.age.reset()
    W.routes,W.revisions,W.pending,W.retry={},{},{},{}
    W.gaps,W.gapVersions,W.removal,W.lifting={},{},{},nil
    W.lastInput,W.syncTimes,W.confirm={},{},{}
    W.noticeCode,W.localFarm,W.noticeTime=nil,nil,0
    W.ready,W.markerDirty,W.selection,W.choice=false,true,W.timber,0
    W.impacts.start()
    if g_server then g_currentMission.derwenWelshBoundary=W.pastureBoundary end
    g_messageCenter:subscribe(MessageType.FARM_DELETED,W.farmRemoved,W)
    if g_server then g_messageCenter:subscribe(MessageType.PERIOD_CHANGED,W.age.advance,W) end
end
function W:deleteMap()
    if g_currentMission and g_currentMission.derwenWelshBoundary==W.pastureBoundary then
        g_currentMission.derwenWelshBoundary=nil
    end
    W.impacts.stop()
    W.age.reset()
    W.ready=false
    W.gaps,W.gapVersions,W.removal,W.lifting={},{},{},nil
    W.routes,W.revisions,W.pending={},{},{}
    g_messageCenter:unsubscribeAll(W)
    W.freeMarkers()
end
function W:update(dt)
    if not g_currentMission or not g_currentMission.isRunning then return end
    if not W.ready then restore(g_currentMission) end
    W.impacts.update()
    W.age.update()
    if g_server and next(W.removal) then
        for id,job in pairs(W.removal) do
            if g_time>job.at+4000 then W.removal[id]=nil end
        end
    end
    if not g_localPlayer then return end
    local farm=g_localPlayer:getFarmId()
    if W.localFarm~=farm then
        if not g_server then W.routes,W.revisions,W.gaps,W.gapVersions={},{},{},{} end
        W.markerDirty,W.localFarm,W.nextSyncAt=true,farm,0
        W.selection,W.choice=W.timber,0
        local held=g_localPlayer:getHeldHandTool()
        if held and held.wfMallet then W.resetAlter(held.wfMallet) held.wfMallet.manual=nil W.selectWork(g_localPlayer) end
    end
    if farm and farm>0 then
        if not g_server and g_time>=(W.nextSyncAt or 0) then
            W.send(W.commands.sync,W.timber)
            local initial=W.revisions[W.key(farm,1)] and W.revisions[W.key(farm,2)]
            W.nextSyncAt=g_time+(initial and 30000 or 1500)
        end
        W.markers(farm,dt)
    elseif W.markerDirty then
        W.freeMarkers()
        W.markerDirty=false
    end
end
FSBaseMission.onFinishedLoading=Utils.appendedFunction(FSBaseMission.onFinishedLoading,restore)
FSCareerMissionInfo.saveToXMLFile=Utils.appendedFunction(FSCareerMissionInfo.saveToXMLFile,save)
addModEventListener(W)
