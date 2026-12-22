-- Derwen DP 200. Only its own specialization receives these inputs or
-- enforces the working limit. All placement runs on the controlling server.
WelshPostDriver={}
local D=WelshPostDriver
local W,C=WelshFencing,WelshFencing.commands
function D.prerequisitesPresent(specs)
    return SpecializationUtil.hasSpecialization(Attachable,specs) and SpecializationUtil.hasSpecialization(FillUnit,specs)
end
function D.registerEventListeners(t)
    for _,key in ipairs({"onLoad","onDelete","onPostDetach","onDeactivate","onReadStream","onWriteStream",
             "onRegisterActionEvents","onUpdate","onUpdateTick"}) do
        SpecializationUtil.registerEventListener(t,key,D)
    end
end
function D.registerOverwrittenFunctions(t)
    SpecializationUtil.registerOverwrittenFunction(t,"doCheckSpeedLimit",D.doCheckSpeedLimit)
end
function D:doCheckSpeedLimit(super)
    if self.wfPostDriver and self.wfPostDriver.enabled then return true end
    return super(self)
end
function D:onLoad()
    local s={events={},enabled=false,repair=false,armed=false,cooldown=0,step=0,clock=0}
    self.wfPostDriver=s
    for _,id in ipairs({"postRack","readyPost","dropWeight","cap","station","liftCable"}) do
        s[id]=I3DUtil.indexToObject(self.components,id,self.i3dMappings)
    end
    if self.isClient then
        local file=XMLFile.loadIfExists("dpImpact",W.directory.."sounds/impact.xml")
        if file then
            s.sound=g_soundManager:loadSampleFromXML(file,"sounds","strike",W.directory,self.components,1,AudioGroup.VEHICLE,self.i3dMappings,self)
            file:delete()
        end
    end
end
function D:onDelete()
    local s=self.wfPostDriver
    if s and s.sound then g_soundManager:deleteSample(s.sound) s.sound=nil end
end
function D:onReadStream(stream,c)
    if c:getIsServer() then
        local s=self.wfPostDriver
        s.enabled=streamReadBool(stream)
        s.repair=streamReadBool(stream)
    end
end
function D:onWriteStream(stream,c)
    if not c:getIsServer() then
        local s=self.wfPostDriver
        streamWriteBool(stream,s.enabled)
        streamWriteBool(stream,s.repair)
    end
end
function W.visualState(tool,enabled,repair,strike)
    local s=tool.wfPostDriver
    s.enabled,s.repair=enabled,repair
    if strike and tool.isClient then s.drop=0 s.hits=0 end
end

-- Three impacts followed by a lift. The cap and post descend together, the
-- weight only contacts the cap, and the cable stays attached to the crosshead.
local function stroke(s,dt)
    local t=s.drop
    if not t then return end
    t=t+dt
    local penetration,hammer=0,0
    if t<570 then
        local k=math.floor(t/190)
        local phase=t/190-k
        local contact=phase>=.49 and 1 or (phase/.49)^2
        local lift=phase>.69 and ((phase-.69)/.31)^.78 or 0
        local step=math.min(1,math.max(0,(phase-.49)/.2))
        penetration=.226*(k+step)
        hammer=penetration+.278*(contact-lift)
        if phase>=.49 and s.hits<=k then
            if s.sound then g_soundManager:playSample(s.sound) end
            s.hits=k+1
        end
    else
        penetration=.678*math.max(0,(705-t)/135)
        hammer=penetration
    end
    setTranslation(s.dropWeight,0,-hammer,0)
    setTranslation(s.cap,0,-penetration,0)
    setTranslation(s.readyPost,0,-penetration,0)
    setScale(s.liftCable,1,.32+hammer,1)
    if t>=705 then s.drop=nil else s.drop=t end
end
local function contents(tool,s)
    local n=W.posts(tool)
    local inStroke=s.drop~=nil
    local atCap=inStroke and s.drop<570 or (not inStroke and s.enabled and n>0)
    local count=n-((atCap and not inStroke) and 1 or 0)
    if count~=s.visibleCount then
        for j=1,25 do setVisibility(getChildAt(s.postRack,j-1),j<=count) end
        s.visibleCount=count
    end
    if s.visibleReady~=atCap then setVisibility(s.readyPost,atCap) s.visibleReady=atCap end
end
local function help(tool,s)
    local n=W.rackLevel(tool)
    local key=math.floor(n*8+.5)*4+(s.enabled and 2 or 0)+(s.repair and 1 or 0)
    if s.label==key then return end
    s.label=key
    local function label(action,text)
        local entry=s.events[action]
        if entry then g_inputBinding:setActionEventText(entry.actionEventId,text) end
    end
    label(InputAction.WF_DRIVE,W.t(s.enabled and not s.repair and "pause" or "drive"))
    label(InputAction.WF_REPAIR,W.t(s.enabled and s.repair and "pauseRepair" or "repair"))
    label(InputAction.WF_LOAD,string.format(W.t("load"),W.stockText(n)))
end
function D:onRegisterActionEvents(active)
    if not self.isClient then return end
    local s=self.wfPostDriver
    self:clearActionEventsTable(s.events)
    s.label=nil
    if active then
        for _,action in ipairs({InputAction.WF_DRIVE,InputAction.WF_LOAD,InputAction.WF_REPAIR}) do
            local ok,id=self:addActionEvent(s.events,action,self,D.input,false,true,false,true,nil)
            if ok then g_inputBinding:setActionEventTextPriority(id,GS_PRIO_VERY_HIGH) end
        end
        help(self,s)
    end
end
function D:input(action)
    local cmd
    if action==InputAction.WF_DRIVE then cmd=C.drive
    elseif action==InputAction.WF_REPAIR then cmd=C.repair
    elseif action==InputAction.WF_LOAD then cmd=C.load end
    if cmd then W.send(cmd,W.timber,self) end
end
function D:onUpdate(dt,active)
    if self.isClient then
        local s=self.wfPostDriver
        stroke(s,dt)
        contents(self,s)
        if active then help(self,s) end
    end
end

local function reset(s)
    s.armed,s.x,s.z,s.revision,s.step=false,nil,nil,nil,0
    s.clock,s.cooldown,s.hint=0,0,0
    s.driver,s.farm=nil,nil
end
local function stop(tool,player,code,n,hit)
    local s=tool.wfPostDriver
    reset(s)
    W.broadcastDriver(tool,false,false,hit)
    W.tell(player,code,n)
end
function D:onPostDetach()
    local s=self.wfPostDriver
    if self.isServer and s and s.enabled then stop(self) end
end
function D:onDeactivate()
    D.onPostDetach(self)
end
local function allowed(tool,root)
    if not root.getIsMotorStarted or not root:getIsMotorStarted() then return false,"motor" end
    if not tool:getIsLowered(false) then return false,"lower" end
    if W.posts(tool)<1 then return false,"stock",1 end
    return true
end
function W.driverAction(tool,cmd,farm,player,root)
    local s=tool.wfPostDriver
    if cmd==C.load then
        if s.enabled then stop(tool) end
        return W.refill(tool,farm)
    end
    local repair=cmd==C.repair
    if s.enabled and s.repair==repair then
        stop(tool)
        return true,"paused"
    end
    if not repair and W.nextCrossing(W.route(farm,W.timber)) then
        if s.enabled then stop(tool) end
        return false,"needMallet"
    end
    local ok,code,n=allowed(tool,root)
    if not ok then return false,code,n end
    if not repair then
        if not W.nextBay(W.route(farm,W.timber)) then return false,"empty" end
        W.parent(W.timber,true)
    end
    reset(s)
    s.driver,s.farm=player.userId,farm
    W.broadcastDriver(tool,true,repair,false)
    return true,repair and "fixMode" or "go"
end

-- Work at a swept point just past the rearmost foot. The bar behind the
-- implement clears a post before it becomes a static collision. Raising the
-- linkage, swapping drivers, reversing or jumping cannot skip a bay.
local function advance(tool,s,farm,player,x,z,dx,dz)
    local r=W.route(farm,W.timber)
    local ax,az,bx,bz=W.nextBay(r)
    if not ax then return stop(tool,player,"empty") end
    local rev=W.revision(farm,W.timber)
    if s.revision~=rev then s.armed=false s.revision=rev end
    local _,along,side,len=W.relative(x,z,ax,az,bx,bz)
    local heading=(dx*(bx-ax)+dz*(bz-az))/len
    if math.abs(side)>1.03 or heading<.48 or along<-.85 or along>len+.69 then
        s.armed=false
    elseif along>=-.70 and along<=math.min(1.04,len*.72) then
        s.armed=true
    end
    if not s.armed then
        if s.hint<=0 then W.tell(player,"align") s.hint=4200 end
        return
    end
    -- Both the survey plane and the rear plane of the actual machine
    -- must clear the endpoint. The loaded rack overhangs the offside.
    if along<len or (x-bx)*dx+(z-bz)*dz<-.00001 or s.cooldown>0 then return end
    local ok,code,n=W.build(farm,W.timber,tool)
    if not ok then return stop(tool,player,code,n) end
    if code=="complete" then return stop(tool,player,"complete",nil,true) end
    if W.nextCrossing(W.route(farm,W.timber)) then return stop(tool,player,"needMallet",nil,true) end
    if W.posts(tool)<1 then return stop(tool,player,"reload",nil,true) end
    s.armed=false
    s.cooldown=530
    s.hint=1600
    W.broadcastDriver(tool,true,false,true)
end
function D:onUpdateTick(dt)
    local s=self.wfPostDriver
    if not self.isServer or not s.enabled then return end
    s.clock=s.clock+dt
    if s.clock<40 then return end
    local elapsed=s.clock
    s.clock=0
    local farm,player,root=W.driver(self,nil)
    if not farm or farm~=s.farm or s.driver~=player.userId then return stop(self) end
    if not s.repair and W.nextCrossing(W.route(farm,W.timber)) then return stop(self,player,"needMallet") end
    local ok,why,amount=allowed(self,root)
    if not ok then return stop(self,player,why,amount) end
    s.cooldown=math.max(0,s.cooldown-elapsed)
    s.hint=s.hint-elapsed
    local x,_,z=localToWorld(s.station,0,0,-.52)
    local dx,_,dz=localDirectionToWorld(self.rootNode,0,0,1)
    local dist=math.sqrt(dx*dx+dz*dz)
    if dist<.75 then return stop(self,player,"lower") end
    dx,dz=dx/dist,dz/dist
    local px,pz=s.x,s.z
    s.x,s.z=x,z
    if not px then return end
    local shift=W.distance(px,pz,x,z)
    if elapsed>480 or shift>math.max(.56,elapsed*.0028) then
        s.armed=false
        return
    end
    if root:getLastSpeed()>.05 and (root.movingDirection or 0)<0 then s.armed=false return end
    if root:getLastSpeed()<.12 or (x-px)*dx+(z-pz)*dz<.001 then return end
    if root:getLastSpeed()>6.2 then
        s.armed=false
        if s.hint<=0 then W.tell(player,"slow") s.hint=2800 end
        return
    end
    if not s.repair then return advance(self,s,farm,player,x,z,dx,dz) end
    -- Keep a safe lateral separation by driving beside the existing fence.
    s.step=s.step+shift
    if s.cooldown>0 or s.step<.12 then return end
    s.step=0
    local repaired,reason,n=W.mend(farm,W.timber,self,x,z,dx,dz)
    if repaired then
        if W.posts(self)<1 then return stop(self,player,"reload",nil,true) end
        W.broadcastDriver(self,true,true,true)
        s.cooldown=650
    elseif reason~="none" then
        stop(self,player,reason,n)
    end
end
