-- One shared specialization, two separately purchasable hand tools.
-- Held role and ownership are also checked by the server for every command.
WelshSurvey={}
local S,W=WelshSurvey,WelshFencing
local C=W.commands
function S.prerequisitesPresent(_) return true end
function S.registerEventListeners(t)
    for _,name in ipairs({"onLoad","onHeldStart","onHeldEnd","onRegisterActionEvents","onUpdate"}) do
        SpecializationUtil.registerEventListener(t,name,S)
    end
end
function S:onLoad()
    if W.sameFile(self.configFileName,W.directory.."objects/handTools/fencingMallet.xml") then
        self.wfMallet={events={},pivot=I3DUtil.indexToObject(self.components,"strikePivot",self.i3dMappings)}
    else
        self.wfSurvey={events={}}
    end
end

-- Welsh gate triggers and the held tools use the same native action. Let
-- the activatable system release just this gate while one of our tools is
-- selected. Other gates and every other hand tool keep their native rules.
local function isWelshGate(active)
    local obj=active and active.animatedObject
    return obj and obj.saveId=="welshFieldGate" and obj.controls and obj.controls.posAction=="ACTIVATE_HANDTOOL"
end
if AnimatedObjectActivatable and AnimatedObjectActivatable.getIsActivatable then
    AnimatedObjectActivatable.getIsActivatable=Utils.overwrittenFunction(AnimatedObjectActivatable.getIsActivatable,
        function(active,super,...)
            if isWelshGate(active) and g_localPlayer and not g_localPlayer:getIsInVehicle() then
                local t=g_localPlayer:getHeldHandTool()
                if t and (t.wfSurvey or t.wfMallet) and t:getIsHeld() then return false end
            end
            return super(active,...)
        end)
end

local function near(r,x,z)
    local a,b,c,d=W.nextBay(r)
    return a and W.relative(x,z,a,b,c,d)<=3.25 and W.distance(x,z,(a+c)*.5,(b+d)*.5)<=4
end
function W.selectWork(player)
    local held=player and player:getHeldHandTool()
    if held and held.wfMallet and not held.wfMallet.manual then
        local farm=player:getFarmId()
        if farm and farm>0 then
            local k=W.selection
            local current,other=W.route(farm,k),W.route(farm,3-k)
            local x,_,z=player:getPosition()
            if other and other[2] and W.enabled(3-k) and
                (not current or not current[2] or (not near(current,x,z) and near(other,x,z))) then
                W.selection=3-k
            end
        end
    end
end
function S:onHeldStart(player)
    if not player or player~=g_localPlayer then return end
    W.choice=0
    if self.wfMallet then W.resetAlter(self.wfMallet) self.wfMallet.manual=nil end
    W.selectWork(player)
    -- onHeldStart is raised before HandTool:registerActionEvents. This
    -- covers equipping while already standing in an open gate's trigger.
    local system=g_currentMission and g_currentMission.activatableObjectsSystem
    if system and system.isActive and isWelshGate(system:getActivatable()) then system:updateObjects(0) end
end
function S:onHeldEnd()
    local held=self.wfMallet or self.wfSurvey
    held.waitingFor,held.retry,held.aim,held.snapHint=nil,nil,nil,nil
    local s=self.wfMallet
    if s then
        W.resetAlter(s)
        s.stroke=nil
        if s.pivot then setRotation(s.pivot,0,0,0) end
    end
end

local choices={"pickGate","flipGate","pickStile","pickLine"}
local titles={"markGate","markReverse","markStile"}
local function labels(tool)
    local mallet=tool.wfMallet
    local s=mallet or tool.wfSurvey
    local k,choice=W.selection,W.choice or 0
    local farm=g_localPlayer:getFarmId()
    if not farm then return end
    local r=W.route(farm,k)
    local revision=W.revision(farm,k)
    local hint=W.reelHint(tool.wfSurvey,farm,k,choice,revision)
    if s.kind==k and s.revision==revision and s.farm==farm and s.choice==choice and hint==s.snapHint then return end
    s.snapHint=hint
    if not r then W.choice,choice=0,0 end
    s.kind,s.revision,s.farm,s.choice=k,revision,farm,choice
    local function label(key,on,title)
        local id=s.events[key]
        if not id then return end
        g_inputBinding:setActionEventActive(id,on)
        g_inputBinding:setActionEventTextVisibility(id,on)
        if title then g_inputBinding:setActionEventText(id,title) end
    end
    if mallet then
        label("inspect",true,W.t(mallet.inspect and "backBuild" or "inspectMode"))
        if mallet.inspect then W.inspectionLabels(mallet,label) return end
        label("alter",true,W.t(mallet.alter and "backBuild" or "alterMode"))
        if mallet.alter then W.alterLabels(mallet,label) return end
        label("clear",false)
    end
    local stone=k==W.stone
    label("switch",W.enabled(W.stone),string.format(W.t("switch"),W.t(stone and "mTimber" or "mStone")))
    if mallet then
        local spec=W.nextCrossing(r)
        local a,b,c,d=W.nextBay(r)
        local title
        if spec then title=W.t(spec.label)
        elseif not a then title=W.t("setLine")
        elseif stone then title=string.format(W.t("lay"),W.stoneCost(W.distance(a,b,c,d)))
        else title=string.format(W.t("layWood"),W.remaining(r)) end
        label("primary",true,title)
        label("secondary",true,W.t(stone and "mend" or "mendWood"))
    else
        local material=W.t(stone and "mStone" or "mTimber")
        local title=choice>0 and W.t(titles[choice]) or string.format(W.t(r and "continue" or "first"),material,W.remaining(r))
        label("primary",true,hint or title)
        label("secondary",r~=nil,W.t(choices[choice+1]))
        label("undo",r~=nil,W.t("undo"))
        label("clear",r~=nil and #r>1,W.t("clear"))
    end
end
local function bind(tool,s,action,key,priority)
    local ok,id=tool:addActionEvent(action,tool,S.input,false,true,false,true,nil)
    if ok then
        s.events[key]=id
        g_inputBinding:setActionEventTextPriority(id,priority)
    end
end
function S:onRegisterActionEvents()
    if not self:getIsActiveForInput(true) or not g_localPlayer then return end
    local s=self.wfSurvey or self.wfMallet
    s.events,s.kind,s.retry={},nil,nil
    bind(self,s,InputAction.ACTIVATE_HANDTOOL,"primary",GS_PRIO_VERY_HIGH)
    bind(self,s,InputAction.WF_TOOL_OPTION,"secondary",GS_PRIO_VERY_HIGH)
    bind(self,s,InputAction.WF_MATERIAL,"switch",GS_PRIO_HIGH)
    if self.wfSurvey then
        bind(self,s,InputAction.WF_UNDO,"undo",GS_PRIO_HIGH)
    else
        bind(self,s,InputAction.WF_INSPECT,"inspect",GS_PRIO_HIGH)
        bind(self,s,InputAction.WF_ALTER,"alter",GS_PRIO_HIGH)
    end
    bind(self,s,InputAction.WF_CLEAR,"clear",GS_PRIO_NORMAL)
    labels(self)
end
function S:input(action)
    if not self:getIsActiveForInput(true) then return end
    local s=self.wfMallet
    if s and action==InputAction.WF_INSPECT then
        local opening=not s.inspect
        W.resetAlter(s)
        if opening then s.inspect=true W.lookAtBay(s,true) end
        labels(self)
        W.tell(g_localPlayer,opening and "inspectOn" or "inspectOff")
        return
    end
    if s and s.inspect then W.inspectionInput(s,action) labels(self) return end
    if s and action==InputAction.WF_ALTER then
        if s.alter then W.resetAlter(s) else W.resetAlter(s,0) end
        labels(self)
        W.tell(g_localPlayer,s.alter and "alterOn" or "alterOff")
        return
    end
    if s and s.alter then W.alterInput(s,action) labels(self) return end
    if action==InputAction.WF_MATERIAL then
        if W.selection==W.timber and not W.enabled(W.stone) then return W.tell(g_localPlayer,"walls") end
        W.selection,W.choice=3-W.selection,0
        if self.wfMallet then self.wfMallet.manual=true end
        labels(self)
        W.tell(g_localPlayer,W.selection==W.stone and "chooseStone" or "chooseTimber")
        return
    end
    if self.wfMallet then
        if action==InputAction.ACTIVATE_HANDTOOL then W.send(C.lay,W.selection)
        elseif action==InputAction.WF_TOOL_OPTION then W.send(C.mend,W.selection) end
    elseif action==InputAction.WF_TOOL_OPTION then
        if W.route(g_localPlayer:getFarmId(),W.selection) then
            W.choice=((W.choice or 0)+1)%(#W.crossings+1)
            labels(self)
        end
    elseif action==InputAction.ACTIVATE_HANDTOOL then W.send(C.peg,W.selection)
    elseif action==InputAction.WF_UNDO then W.choice=0 W.send(C.undo,W.selection)
    elseif action==InputAction.WF_CLEAR then W.choice=0 W.send(C.clear,W.selection) end
end
function S:onUpdate(dt)
    if not g_localPlayer or not self:getIsActiveForInput(true) then return end
    -- A non-Welsh trigger can already hold the primary button at equip.
    -- When it leaves, HandTool has no registration to restore. Rebind
    -- only the missing primary, under the normal player input context.
    local held=self.wfSurvey or self.wfMallet
    if not held.events.primary and held.events.secondary then
        local sys=g_currentMission.activatableObjectsSystem
        local obj=sys and sys:getActivatable()
        if obj~=held.waitingFor or not held.retry or held.retry<=g_time then
            held.retry,held.waitingFor=g_time+400,obj
            if not obj or not obj.animatedObject or not obj.animatedObject.controls or
                obj.animatedObject.controls.posAction~="ACTIVATE_HANDTOOL" then
                g_inputBinding:beginActionEventsModification(PlayerInputComponent.INPUT_CONTEXT_NAME)
                bind(self,held,InputAction.ACTIVATE_HANDTOOL,"primary",GS_PRIO_VERY_HIGH)
                g_inputBinding:endActionEventsModification()
                held.kind=nil
            end
        end
    end
    local s=self.wfMallet
    if s and s.alter then W.inspectAlter(s,false) end
    if s and s.inspect then W.lookAtBay(s,false) end
    labels(self)
    if s and s.stroke and s.pivot then
        local t=math.min(1,(s.stroke+dt)/425)
        local angle
        if t<.23 then angle=-.32*math.sin(t/.23*math.pi*.5)
        elseif t<.49 then angle=-.32+1.49*((t-.23)/.26)^2
        else angle=1.17*(1+math.cos((t-.49)/.51*math.pi))*.5 end
        setRotation(s.pivot,angle,0,.12*angle)
        if t==1 then s.stroke=nil else s.stroke=s.stroke+dt end
    end
end
