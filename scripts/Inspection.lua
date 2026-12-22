-- Inspect one physical bay. The server determines its condition and cost.
local W,A=WelshFencing,WelshFencing.age
local READ,REPAIR,BRACE,SPEED=0,1,2,3
local function same(hit,other)
    return hit and other and hit.seg==other.seg and hit.node==other.node and hit.id==other.id
        and hit.parent==other.parent and hit.ordinal==other.ordinal and W.sameSpan(hit,other)
        and math.abs(hit.ay-other.ay)<.001 and math.abs(hit.by-other.by)<.001
end
local function matches(e,hit)
    return hit and not hit.cross and e.k==hit.k and e.index==hit.seg.id and e.ordinal==hit.ordinal
        and W.finite(e.ax) and W.finite(e.az) and W.finite(e.bx) and W.finite(e.bz)
        and W.distance(e.ax,e.az,hit.ax,hit.az)<.04 and W.distance(e.bx,e.bz,hit.bx,hit.bz)<.04
end
local function mallet()
    if not g_localPlayer or g_localPlayer:getIsInVehicle() then return end
    local tool=g_localPlayer:getHeldHandTool()
    if tool and tool.wfMallet and tool:getIsActiveForInput(true) then return tool.wfMallet end
end

WFInspectEvent={}
local Request=WFInspectEvent
local requestMT=Class(Request,Event)
InitEventClass(Request,"WFInspectEvent")
function Request.emptyNew() return Event.new(requestMT,NetworkNode.CHANNEL_MAIN) end
local function writeTarget(e,s)
    streamWriteUInt8(s,e.k)
    streamWriteUInt16(s,e.index)
    streamWriteUInt16(s,e.ordinal)
    streamWriteFloat32(s,e.ax)
    streamWriteFloat32(s,e.az)
    streamWriteFloat32(s,e.bx)
    streamWriteFloat32(s,e.bz)
end
local function readTarget(e,s)
    e.k=streamReadUInt8(s)
    e.index=streamReadUInt16(s)
    e.ordinal=streamReadUInt16(s)
    e.ax=streamReadFloat32(s)
    e.az=streamReadFloat32(s)
    e.bx=streamReadFloat32(s)
    e.bz=streamReadFloat32(s)
end
local function aim(e,hit)
    e.k,e.index,e.ordinal=hit.k,hit.seg.id,hit.ordinal
    e.ax,e.az,e.bx,e.bz=hit.ax,hit.az,hit.bx,hit.bz
end
function Request:writeStream(s,_)
    streamWriteUInt8(s,self.op)
    if self.op~=SPEED then writeTarget(self,s) end
end
function Request:readStream(s,c)
    self.op=streamReadUInt8(s)
    if self.op~=SPEED then readTarget(self,s) end
    self:run(c)
end
function Request:run(c)
    if g_server and not c:getIsServer() then W.handleInspection(self,c) end
end

WFBayConditionEvent={}
local Report=WFBayConditionEvent
local reportMT=Class(Report,Event)
InitEventClass(Report,"WFBayConditionEvent")
function Report.emptyNew() return Event.new(reportMT,NetworkNode.CHANNEL_MAIN) end
function Report:writeStream(s,_)
    writeTarget(self,s)
    streamWriteInt32(s,self.age)
    streamWriteUInt8(s,self.percent)
    streamWriteInt32(s,self.left)
    streamWriteUInt16(s,self.cost)
    streamWriteUInt8(s,self.speed)
    streamWriteBool(s,self.admin)
    streamWriteBool(s,self.brace)
end
function Report:readStream(s,c)
    readTarget(self,s)
    self.age=streamReadInt32(s)
    self.percent=streamReadUInt8(s)
    self.left=streamReadInt32(s)
    self.cost=streamReadUInt16(s)
    self.speed=streamReadUInt8(s)
    self.admin=streamReadBool(s)
    self.brace=streamReadBool(s)
    self:run(c)
end
local function showReport(e)
    local s=mallet()
    if s and s.inspect and matches(e,s.hit) then s.report,s.kind=e,nil end
end
function Report:run(c)
    if not g_server and c:getIsServer() then showReport(self) end
end

local function handle(e,conn,actor)
    if e.op~=READ and e.op~=REPAIR and e.op~=BRACE and e.op~=SPEED then return false,"denied" end
    local farm,player=W.surveyor(conn,true,Farm.PERMISSION.BUY_PLACEABLE)
    if not farm or actor~=player then return false,"denied" end
    local admin=conn==nil and player==g_localPlayer or conn~=nil and g_currentMission.userManager:getIsConnectionMasterUser(conn)
    if e.op~=READ then
        W.removal[actor.userId]=nil
        if W.lifting and W.lifting.player==player then return false,"wait" end
    end
    if e.op==SPEED then
        if not admin then return false,"adminOnly" end
        A.cycleSpeed()
        return true,"speed"..A.speed
    end
    local x,y,z=player:getPosition()
    if math.abs(W.height(x,z)-y)>3.5 then return false,"reach" end
    local hit=W.pickPiece(player)
    if not matches(e,hit) then return false,"changed" end
    local k,old,i=hit.k,hit.seg,hit.ordinal
    local rows=A.get(k,old)
    if not rows or not rows[i] then return false,"wait" end
    if e.op==READ then
        local report=Report.emptyNew()
        aim(report,hit)
        report.age,report.percent,report.left=A.inspect(k,hit.id,rows[i])
        report.cost,report.speed,report.admin,report.brace=A.cost(hit),A.speed,admin,A.canBrace(k,old,i)
        if conn then conn:sendEvent(report) else showReport(report) end
        return true
    end
    local ok,why=W.canRemove(farm,hit)
    if not ok then return false,why end
    local done,code,n=W.repairBay(farm,k,player,hit.parent,hit,true,e.op==BRACE)
    if not done then return false,code,n end
    if e.op==BRACE then return true,"braced" end
    return true,k==1 and "woodMended" or "stoneMended",n
end
function W.handleInspection(e,conn)
    if not g_server or not W.ready or not g_currentMission.isRunning then return end
    local actor
    if conn then actor=g_currentMission:getPlayerByConnection(conn) else actor=g_localPlayer end
    if not actor or not actor.userId then return end
    local uid=actor.userId
    if e.op==READ then
        if conn and g_time<(A.requests[uid] or 0) then return end
        A.requests[uid]=g_time+140
    else
        if g_time<(W.lastInput[uid] or 0) then return end
        W.lastInput[uid]=g_time+200
    end
    local ok,code,n=handle(e,conn,actor)
    if e.op~=READ then
        if ok then W.lastInput[uid]=g_time+475 end
        W.tell(actor,code,n)
    end
end
local function send(s,op)
    local e=Request.emptyNew()
    e.op=op
    if op~=SPEED then aim(e,s.hit) end
    if g_server then W.handleInspection(e,nil)
    elseif g_client and g_client:getServerConnection() then g_client:getServerConnection():sendEvent(e) end
end

function W.stopInspection(s)
    if s.inspect then s.kind=nil end
    s.inspect,s.report,s.readAt,s.lookAt,s.hit=nil,nil,nil,nil,nil
end
local names={{SEGMENT="healthy",WEATHERED="silver",PATCHED="patch",FAILING="sag",BROKEN="rails"},
    {SEGMENT="healthy",WEATHERED="worn",DIPPED="dipped",BROKEN="endStone",CRUMBLING="crumble",BREACHED="breach"}}
local function stageName(k,id) return W.t(names[k][id]) end
function W.lookAtBay(s,force)
    if not force and s.lookAt and s.lookAt>g_time then return end
    s.lookAt=g_time+80
    local hit=W.pickPiece(g_localPlayer)
    if hit and hit.cross then hit=nil end
    if hit then
        -- A terminal panel can report the old saved Y while the actual
        -- terrain underneath has already moved during a mesh rebuild.
        hit.ay,hit.by=W.height(hit.ax,hit.az),W.height(hit.bx,hit.bz)
    end
    if (hit or s.hit) and not same(hit,s.hit) then
        s.report,s.readAt,s.kind=nil,nil,nil
    end
    s.hit=hit
    if not hit then return end
    if not s.readAt or g_time>=s.readAt then
        send(s,READ)
        s.readAt=g_time+(s.report and 1500 or 320)
    end
end
local function conditionText(s)
    local data=s.report
    local stage=stageName(s.hit.k,s.hit.id)
    if not data then return stage end
    return string.format(W.t("inspection"),stage,data.percent,math.floor(data.age/12),data.age%12)
end
local function repairText(s)
    if s.hit.id=="SEGMENT" then return W.t("noWork") end
    local cost=s.report and s.report.cost or A.cost(s.hit)
    return s.hit.k==1 and W.t("replaceWood") or string.format(W.t("replaceStone"),cost)
end
local function detail(s)
    if not s.report then return W.tell(g_localPlayer,"wait") end
    local left=s.report.left
    local when=left==-2 and W.t("failed") or left==-1 and W.t("wearPaused") or string.format(W.t("untilWear"),left)
    -- Only the player's explicit detail request can reveal a trail at this bay.
    local api=g_currentMission.derwenPastureRecovery
    if type(api)=="table" and type(api.inspect)=="function" then
        local farm=g_currentMission:getFarmId()
        if farm and farm>0 then
            local h=s.hit
            local trail=api.inspect(farm,(h.ax+h.bx)*.5,(h.az+h.bz)*.5)
            if type(trail)=="string" and trail~="" then when=when.."\n"..trail end
        end
    end
    g_currentMission:showBlinkingWarning(conditionText(s).."  ·  "..repairText(s).."\n"..when,3200)
end
function W.inspectionLabels(s,label)
    label("alter",false)
    local info=s.report
    label("primary",true,s.hit and conditionText(s) or W.t("lookBay"))
    label("secondary",s.hit~=nil and s.hit.id~="SEGMENT",s.hit and repairText(s) or nil)
    label("clear",info~=nil and info.brace or false,W.t("braceAction"))
    local speed=info and info.speed or A.speed
    label("switch",g_server~=nil or info~=nil and info.admin or false,W.t("speedLabel"..speed))
end
function W.inspectionInput(s,action)
    local last=s.hit
    W.lookAtBay(s,true)
    if action==InputAction.WF_MATERIAL then
        send(s,SPEED)
        s.readAt,s.report,s.kind=nil,nil,nil
        return
    end
    if not s.hit then return W.tell(g_localPlayer,"lookBay") end
    if not same(last,s.hit) then return W.tell(g_localPlayer,"changed") end
    if action==InputAction.ACTIVATE_HANDTOOL then detail(s)
    elseif action==InputAction.WF_TOOL_OPTION or action==InputAction.WF_CLEAR then
        send(s,action==InputAction.WF_CLEAR and BRACE or REPAIR)
        s.hit,s.report,s.readAt,s.kind=nil,nil,nil,nil
    end
end
