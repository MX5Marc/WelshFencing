-- Clients send a key press, never an elapsed driving distance, vehicle
-- capacity, price or completion. Server resolves the farm and the next bay.
local W,C=WelshFencing,WelshFencing.commands
function W.t(key)
    return g_i18n:getText("wf_"..key,W.modName)
end
local function localNotice(code,value)
    if not g_localPlayer or not code then return end
    if code=="ageWarning" then
        g_currentMission:addIngameNotification(FSBaseMission.INGAME_NOTIFICATION_INFO,W.t(code))
        return
    end
    if code=="gatePeg" or code=="stilePeg" then W.choice=0 end
    W.alterNotice(code,value)
    local stone=code=="stoneBuilt" or code=="stoneMended" or code=="stoneDone"
    local timber=code=="braced" or code=="woodBuilt" or code=="woodMended" or code=="woodDone"
    local removed=code=="tookWood" or code=="tookStone" or code=="liftGate" or code=="liftStile"
    if removed or stone or timber or code=="gateInstalled" or code=="stileInstalled" or code=="returnWood" or code=="returnStone" then
        local held=g_localPlayer:getHeldHandTool()
        if held and held.wfMallet then held.wfMallet.stroke=0 end
        local p=W.parent(stone and W.stone or (timber and W.timber or W.selection),false)
        if removed then
            if p and p.playDestroySound then p:playDestroySound(true) end
        elseif p and p.playPlaceSound then p:playPlaceSound() end
    end
    if W.noticeCode==code and g_time<(W.noticeTime or 0) then return end
    W.noticeCode,W.noticeTime=code,g_time+400
    if code=="loaded" or code=="postRoom" or code=="tookWood" then value=W.stockText((value or 0)/8) end
    g_currentMission:showBlinkingWarning(string.format(W.t(code),value or 0),1750)
end
local function eachPeer(farm,fn)
    for _,c in pairs(g_server.clientConnections or {}) do
        if not c:getIsLocal() then
            local player=g_currentMission:getPlayerByConnection(c)
            if player and player:getFarmId()==farm then fn(c) end
        end
    end
end

WFSurveyStateEvent={}
local State=WFSurveyStateEvent
local stateMT=Class(State,Event)
InitEventClass(State,"WFSurveyStateEvent")
function State.emptyNew() return Event.new(stateMT) end
local function snapshot(c,farm,k)
    local e=State.emptyNew()
    e.farm,e.kind,e.rev,e.points=farm,k,W.revision(farm,k),W.route(farm,k) or {}
    c:sendEvent(e)
end
function State:writeStream(s,_)
    streamWriteUInt8(s,self.farm)
    streamWriteUInt8(s,self.kind)
    streamWriteInt32(s,self.rev)
    streamWriteUInt8(s,#self.points)
    for _,pt in ipairs(self.points) do
        streamWriteFloat32(s,pt.x)
        streamWriteFloat32(s,pt.z)
        streamWriteUInt16(s,pt.bays)
        streamWriteUInt8(s,pt.cross or 0)
        streamWriteUInt8(s,pt.snapEnd or 0)
        streamWriteBool(s,pt.coupled==true)
        streamWriteBool(s,pt.closeLoop==true)
    end
end
function State:readStream(s,c)
    self.farm=streamReadUInt8(s)
    self.kind=streamReadUInt8(s)
    self.rev=streamReadInt32(s)
    self.points={}
    local n=streamReadUInt8(s)
    for i=1,n do
        local x=streamReadFloat32(s)
        local z=streamReadFloat32(s)
        local bays=streamReadUInt16(s)
        local cross=streamReadUInt8(s)
        local material=streamReadUInt8(s)
        self.points[i]={x=x,z=z,bays=bays,cross=cross,snapEnd=material~=0 and material or nil,coupled=streamReadBool(s) or nil}
        self.points[i].closeLoop=streamReadBool(s) or nil
    end
    self:run(c)
end
function State:run(c)
    if g_server or not c:getIsServer() or not g_localPlayer or self.farm~=g_localPlayer:getFarmId()
        or not W.specs[self.kind] or (#self.points>0 and not W.validRun(self.points,self.kind)) then return end
    local id=W.key(self.farm,self.kind)
    local first=W.revisions[id]==nil
    W.routes[id],W.revisions[id]=#self.points>0 and self.points or nil,self.rev
    if first and W.selectWork then W.selectWork(g_localPlayer) end
    W.markerDirty=true
end
function W.publish(farm,k)
    W.markerDirty=true
    eachPeer(farm,function(c) snapshot(c,farm,k) end)
end

WFNoticeEvent={}
local Notice=WFNoticeEvent
local noticeMT=Class(Notice,Event)
InitEventClass(Notice,"WFNoticeEvent")
function Notice.emptyNew() return Event.new(noticeMT) end
function Notice:writeStream(s,_)
    streamWriteString(s,self.code)
    streamWriteInt32(s,self.value)
end
function Notice:readStream(s,c)
    self.code=streamReadString(s)
    self.value=streamReadInt32(s)
    self:run(c)
end
function Notice:run(c)
    if not g_server and c:getIsServer() then localNotice(self.code,self.value) end
end
function W.tell(player,code,value)
    if not player or not code then return end
    if g_localPlayer==player then localNotice(code,value) return end
    if not g_server then return end
    local user=g_currentMission.userManager:getUserByUserId(player.userId)
    local c=user and user:getConnection()
    if c and not c:getIsLocal() and g_currentMission:getPlayerByConnection(c)==player then
        local e=Notice.emptyNew()
        e.code,e.value=code,value or 0
        c:sendEvent(e)
    end
end

WFDriverEvent={}
local Drive=WFDriverEvent
local driveMT=Class(Drive,Event)
InitEventClass(Drive,"WFDriverEvent")
function Drive.emptyNew() return Event.new(driveMT) end
function Drive:writeStream(s,_)
    NetworkUtil.writeNodeObject(s,self.tool)
    streamWriteBool(s,self.enabled)
    streamWriteBool(s,self.repair)
    streamWriteBool(s,self.strike)
end
function Drive:readStream(s,c)
    self.tool=NetworkUtil.readNodeObject(s)
    self.enabled=streamReadBool(s)
    self.repair=streamReadBool(s)
    self.strike=streamReadBool(s)
    self:run(c)
end
function Drive:run(c)
    if g_server or not c:getIsServer() or not self.tool or not self.tool.wfPostDriver then return end
    W.visualState(self.tool,self.enabled,self.repair,self.strike)
end
function W.broadcastDriver(tool,enabled,repair,strike)
    W.visualState(tool,enabled,repair,strike)
    local e=Drive.emptyNew()
    e.tool,e.enabled,e.repair,e.strike=tool,enabled,repair,strike==true
    -- A peer may be between its initial vehicle stream and SYNC_CREATED.
    g_server:broadcastEvent(e,false,nil,tool,nil,nil,true)
end

local function handWork(farm,player,e)
    local k,cmd=e.kind,e.cmd
    if cmd==C.peg then return W.peg(farm,k,player,e.x,e.z,e.choice,e.snap) end
    if cmd==C.undo then return W.undo(farm,k,false) end
    if cmd==C.clear then
        if not W.route(farm,k) then return false,"empty" end
        local prev=W.confirm[player.userId]
        if not prev or prev.expiry<g_time or prev.id~=W.key(farm,k) or prev.rev~=e.rev then
            W.confirm[player.userId]={expiry=g_time+3000,id=W.key(farm,k),rev=e.rev}
            return false,"confirm"
        end
        W.confirm[player.userId]=nil
        return W.undo(farm,k,true)
    end
    if not W.enabled(k) then return false,"walls" end
    local x,y,z=player:getPosition()
    if math.abs(W.height(x,z)-y)>3.5 then return false,"reach" end
    local dx,dz=player:getCurrentFacingDirection()
    if cmd==C.lay then
        local a,b,c,d=W.nextBay(W.route(farm,k))
        if not a then return false,"empty" end
        if W.relative(x,z,a,b,c,d)>3.25 or W.distance(x,z,(a+c)*.5,(b+d)*.5)>4 then return false,"walk" end
        local ok,why,n=W.build(farm,k,player,true)
        if not ok or why=="gateInstalled" or why=="stileInstalled" then return ok,why,n end
        local done=why=="complete"
        if k==W.timber then return true,done and "woodDone" or "woodBuilt",n end
        return true,done and "stoneDone" or "stoneBuilt",n
    end
    if cmd==C.mend then
        local ok,why,n=W.mend(farm,k,player,x,z,dx,dz,true)
        return ok,ok and (k==W.timber and "woodMended" or "stoneMended") or why,n
    end
end
local function handle(e,connection)
    if not g_server or not W.ready or not g_currentMission.isRunning or not W.specs[e.kind] then return end
    local actor
    if connection then actor=g_currentMission:getPlayerByConnection(connection) else actor=g_localPlayer end
    if not actor or not actor.userId then return end
    local id=actor.userId
    if e.cmd==C.sync then
        local farm=actor:getFarmId()
        local last=W.syncTimes[id]
        if not connection or not farm or farm<1 or (last and last.farm==farm and g_time<last.untilTime) then return end
        W.syncTimes[id]={farm=farm,untilTime=g_time+600}
        snapshot(connection,farm,W.timber)
        snapshot(connection,farm,W.stone)
        if W.gapRevision(farm)>0 then W.sendGaps(connection,farm) end
        return
    end
    if g_time<(W.lastInput[id] or 0) then return end
    W.removal[id]=nil
    W.lastInput[id]=g_time+120
    local ok,code,n
    if e.cmd==C.drive or e.cmd==C.repair or e.cmd==C.load then
        local farm,player,tractor=W.driver(e.tool,connection)
        if not farm or actor~=player then return W.tell(actor,"denied") end
        ok,code,n=W.driverAction(e.tool,e.cmd,farm,player,tractor)
    elseif e.cmd>=C.peg and e.cmd<=C.mend then
        local farm,player=W.surveyor(connection,e.cmd==C.lay or e.cmd==C.mend)
        if not farm or actor~=player then return W.tell(actor,"denied") end
        if e.rev~=W.revision(farm,e.kind) then
            if connection then snapshot(connection,farm,e.kind) end
            return W.tell(actor,"changed")
        end
        ok,code,n=handWork(farm,player,e)
        if ok and (e.cmd==C.lay or e.cmd==C.mend) then W.lastInput[id]=g_time+475 end
    end
    W.tell(actor,code,n)
end

WFCommandEvent={}
local Command=WFCommandEvent
local commandMT=Class(Command,Event)
InitEventClass(Command,"WFCommandEvent")
function Command.emptyNew() return Event.new(commandMT) end
local function writeEnd(s,p)
    streamWriteUInt8(s,p.k)
    streamWriteUInt16(s,p.id)
    streamWriteUInt8(s,p.side)
    streamWriteFloat32(s,p.x)
    streamWriteFloat32(s,p.z)
end
local function readEnd(s)
    local p={}
    p.k=streamReadUInt8(s)
    p.id=streamReadUInt16(s)
    p.side=streamReadUInt8(s)
    p.x=streamReadFloat32(s)
    p.z=streamReadFloat32(s)
    return p
end
function Command:writeStream(s,_)
    streamWriteUInt8(s,self.cmd)
    streamWriteUInt8(s,self.kind)
    streamWriteInt32(s,self.rev)
    if self.cmd==C.peg then
        streamWriteFloat32(s,self.x)
        streamWriteFloat32(s,self.z)
        streamWriteUInt8(s,self.choice or 0)
        local snap=self.snap
        if streamWriteBool(s,snap~=nil) then
            streamWriteBool(s,snap.loop==true)
            streamWriteBool(s,snap.invalid==true)
            if not snap.loop then
                writeEnd(s,snap.target)
                if streamWriteBool(s,snap.source~=nil) then
                    writeEnd(s,snap.source)
                    streamWriteInt32(s,snap.version)
                    streamWriteUInt16(s,snap.tail and snap.tail.bays or 0)
                end
            end
        end
    elseif self.cmd>=C.load then
        NetworkUtil.writeNodeObject(s,self.tool)
    end
end
function Command:readStream(s,c)
    self.cmd=streamReadUInt8(s)
    self.kind=streamReadUInt8(s)
    self.rev=streamReadInt32(s)
    if self.cmd==C.peg then
        self.x=streamReadFloat32(s)
        self.z=streamReadFloat32(s)
        self.choice=streamReadUInt8(s)
        if streamReadBool(s) then
            self.snap={loop=streamReadBool(s)}
            self.snap.invalid=streamReadBool(s)
            if not self.snap.loop then
                self.snap.target=readEnd(s)
                if streamReadBool(s) then
                    self.snap.source=readEnd(s)
                    self.snap.version=streamReadInt32(s)
                    local n=streamReadUInt16(s)
                    if n>0 then self.snap.tail={bays=n} end
                end
            end
        end
    elseif self.cmd>=C.load then
        self.tool=NetworkUtil.readNodeObject(s)
    end
    self:run(c)
end
function Command:run(c)
    if g_server and not c:getIsServer() then handle(self,c) end
end
function W.send(cmd,k,tool)
    if not g_localPlayer or not W.ready then return end
    local farm=g_localPlayer:getFarmId()
    if not farm or farm<1 then return end
    local e=Command.emptyNew()
    e.kind,e.cmd,e.rev,e.tool=k,cmd,W.revision(farm,k),tool
    if cmd==C.peg then
        e.choice=W.choice or 0
        local aim=W.reelAim(g_localPlayer,farm,k,e.choice,true)
        e.x,e.z,e.snap=aim.x,aim.z,aim.snap
    end
    if g_server then handle(e,nil)
    elseif g_client and g_client:getServerConnection() then g_client:getServerConnection():sendEvent(e) end
end

WFAlterEvent={}
local Alter=WFAlterEvent
local alterMT=Class(Alter,Event)
InitEventClass(Alter,"WFAlterEvent")
function Alter.emptyNew() return Event.new(alterMT,NetworkNode.CHANNEL_MAIN) end
function Alter:writeStream(s,_)
    streamWriteUInt8(s,self.action)
    streamWriteUInt8(s,self.kind)
    streamWriteUInt16(s,self.index)
    streamWriteUInt16(s,self.ordinal)
    streamWriteBool(s,self.flip)
    streamWriteBool(s,self.confirm)
    streamWriteInt32(s,self.version)
    streamWriteInt32(s,self.token)
    streamWriteFloat32(s,self.ax)
    streamWriteFloat32(s,self.az)
    streamWriteFloat32(s,self.bx)
    streamWriteFloat32(s,self.bz)
end
function Alter:readStream(s,c)
    self.action=streamReadUInt8(s)
    self.kind=streamReadUInt8(s)
    self.index=streamReadUInt16(s)
    self.ordinal=streamReadUInt16(s)
    self.flip=streamReadBool(s)
    self.confirm=streamReadBool(s)
    self.version=streamReadInt32(s)
    self.token=streamReadInt32(s)
    self.ax=streamReadFloat32(s)
    self.az=streamReadFloat32(s)
    self.bx=streamReadFloat32(s)
    self.bz=streamReadFloat32(s)
    self:run(c)
end
function Alter:run(c)
    if g_server and not c:getIsServer() then W.handleAlter(self,c) end
end

WFOpeningEvent={}
local Gaps=WFOpeningEvent
local gapsMT=Class(Gaps,Event)
InitEventClass(Gaps,"WFOpeningEvent")
function Gaps.emptyNew() return Event.new(gapsMT,NetworkNode.CHANNEL_MAIN) end
function Gaps:writeStream(s,_)
    streamWriteUInt8(s,self.farm)
    streamWriteInt32(s,self.version)
    streamWriteUInt8(s,#self.list)
    for _,g in ipairs(self.list) do
        streamWriteUInt8(s,g.k)
        streamWriteFloat32(s,g.ax)
        streamWriteFloat32(s,g.az)
        streamWriteFloat32(s,g.bx)
        streamWriteFloat32(s,g.bz)
    end
end
function Gaps:readStream(s,c)
    self.farm=streamReadUInt8(s)
    self.version=streamReadInt32(s)
    self.list={}
    local n=streamReadUInt8(s)
    for i=1,n do
        local g={k=streamReadUInt8(s)}
        g.ax=streamReadFloat32(s)
        g.az=streamReadFloat32(s)
        g.bx=streamReadFloat32(s)
        g.bz=streamReadFloat32(s)
        self.list[i]=g
    end
    self:run(c)
end
function Gaps:run(c)
    if g_server or not c:getIsServer() or not g_localPlayer or g_localPlayer:getFarmId()~=self.farm
        or #self.list>W.maxGaps or self.version<0 then return end
    for _,g in ipairs(self.list) do if not W.validGap(g) then return end end
    W.gaps[self.farm],W.gapVersions[self.farm]=self.list,self.version
    W.markerDirty=true
end
function W.sendGaps(c,farm)
    local e=Gaps.emptyNew()
    e.farm,e.version,e.list=farm,W.gapRevision(farm),W.gaps[farm] or {}
    c:sendEvent(e)
end
function W.publishGaps(farm)
    W.markerDirty=true
    eachPeer(farm,function(c) W.sendGaps(c,farm) end)
end

-- One neighbour may gain a new endpoint post after its former owner
-- disappears. Use the native deletion channel so it cannot overtake it.
WFEndPostEvent={}
local Post=WFEndPostEvent
local postMT=Class(Post,Event)
InitEventClass(Post,"WFEndPostEvent")
function Post.emptyNew() return Event.new(postMT,NetworkNode.CHANNEL_MAIN) end
function Post:writeStream(s,_)
    NetworkUtil.writeNodeObject(s,self.parent)
    streamWriteUInt16(s,self.index)
    streamWriteBool(s,self.first)
    streamWriteBool(s,self.last)
end
function Post:readStream(s,c)
    self.parent=NetworkUtil.readNodeObject(s)
    self.index=streamReadUInt16(s)
    self.first=streamReadBool(s)
    self.last=streamReadBool(s)
    self:run(c)
end
function Post:run(c)
    if g_server or not c:getIsServer() or not self.parent or not self.parent:getIsSynchronized()
        or not self.parent.getFence or not self.parent:getFence() then return end
    local seg=self.parent:getFence():getSegmentById(self.index)
    if seg and seg.metadata.poles and (seg.hasStartPole~=self.first or seg.hasEndPole~=self.last) then
        seg.hasStartPole,seg.hasEndPole=self.first,self.last
        seg:rebuildMeshes()
    end
end
function W.postUpdate(p,seg)
    local e=Post.emptyNew()
    e.parent,e.index,e.first,e.last=p,seg.id,seg.hasStartPole==true,seg.hasEndPole==true
    g_server:broadcastEvent(e,false,nil,p)
end
