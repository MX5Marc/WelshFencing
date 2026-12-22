-- Altering existing work is separate from building a survey or repairing.
-- The command carries what was highlighted. It never dictates the geometry,
-- authority, recipient or yield. A stale selection can only fail.
local W=WelshFencing
local function score(x,z,dx,dz,ax,az,bx,bz)
    local d=W.relative(x,z,ax,az,bx,bz)
    if d>3.5 then return end
    local u=(ax-x)*dx+(az-z)*dz
    local v=(bx-x)*dx+(bz-z)*dz
    if math.max(u,v)<.04 then return end
    local sa=(ax-x)*dz-(az-z)*dx
    local sb=(bx-x)*dz-(bz-z)*dx
    local t=.5
    if math.abs(sb-sa)>.00001 then t=math.max(0,math.min(1,-sa/(sb-sa))) end
    local forward=u+(v-u)*t
    local lateral=math.abs(sa+(sb-sa)*t)
    if forward<0 or forward>3.6 or lateral>math.max(.18,forward*.30) then return end
    return forward+lateral*6+math.abs(t-.5)*.02
end
function W.pickPiece(player)
    local x,_,z=player:getPosition()
    local dx,dz=player:getCurrentFacingDirection()
    local best,rank
    for k=1,2 do
        local parent=W.parent(k,false)
        if parent then
            for _,seg in ipairs(parent:getFence():getSegments()) do
                if not seg.parentBackup and not seg.pendingUpdateTimer and not seg.notYetFinalized then
                    local id=seg:getId()
                    local sx,sy,sz=seg:getStartPos()
                    local ex,ey,ez=seg:getActualEndPos()
                    if sx and ex and W.relative(x,z,sx,sz,ex,ez)<=3.55 then
                        local function consider(node,ordinal,cross,ax,ay,az,bx,by,bz)
                            if not ax or not bx or not node or not entityExists(node) then return end
                            local s=score(x,z,dx,dz,ax,az,bx,bz)
                            if s and (not rank or s<rank) then
                                rank=s
                                best={k=k,id=id,parent=parent,seg=seg,node=node,ordinal=ordinal,cross=cross,
                                    ax=ax,ay=ay,az=az,bx=bx,by=by,bz=bz}
                            end
                        end
                        if id=="FIELD_GATE" or id=="STEP_STILE" then
                            consider(seg.root,0,id=="FIELD_GATE" and 1 or 3,sx,sy,sz,ex,ey,ez)
                        elseif id=="SEGMENT" or W.specs[k].repairs[id] then
                            for i,node in seg:iteratorPanels() do
                                consider(node,i,nil,seg:getSegmentPartStartEnd(node))
                            end
                        end
                    end
                end
            end
        end
    end
    return best
end
local function sameTarget(a,b)
    return W.sameSpan(a,b) and a.seg==b.seg and a.parent==b.parent and a.ordinal==b.ordinal
        and a.node==b.node and a.id==b.id
end
function W.revalidateTarget(job,farm,player)
    local hit=W.pickPiece(player)
    if not sameTarget(hit,job.hit) or farm~=job.farm then return nil,"changed" end
    local ok,why=W.canRemove(farm,hit)
    if not ok then return nil,why end
    local x,y,z=player:getPosition()
    if math.abs(y-W.height(x,z))>3.5 then return nil,"reach" end
    return hit
end

-- Native fence endpoints are compressed on their way to a client. Match
-- the server's own aim, stroke id and panel index as well as the endpoints.
local function matches(e,span)
    return span and e.kind==span.k and W.finite(e.ax) and W.finite(e.az) and W.finite(e.bx) and W.finite(e.bz)
        and W.distance(e.ax,e.az,span.ax,span.az)<.04 and W.distance(e.bx,e.bz,span.bx,span.bz)<.04
end
local function process(e,connection,actor)
    local remove=e.action==0
    local forget=e.action==6
    if e.action>6 or e.token<=0 or not W.specs[e.kind] then return false,"changed" end
    local permission=remove and Farm.PERMISSION.SELL_PLACEABLE or Farm.PERMISSION.BUY_PLACEABLE
    local farm,player,tool=W.surveyor(connection,true,permission)
    local id=actor.userId
    local prev=W.removal[id]
    W.removal[id]=nil
    if not farm or actor~=player then return false,"denied" end
    if W.lifting and W.lifting.player==player then return false,"wait" end
    local x,y,z=player:getPosition()
    if math.abs(W.height(x,z)-y)>3.5 then return false,"reach" end
    if e.version~=W.gapRevision(farm) then
        if connection then W.sendGaps(connection,farm) end
        return false,"changed"
    end
    local hit,opening
    if remove then
        hit=W.pickPiece(player)
        if not matches(e,hit) or e.index~=hit.seg.id or e.ordinal~=hit.ordinal then return false,"changed" end
        local ok,why=W.canRemove(farm,hit)
        if not ok then return false,why end
    else
        opening=W.findOpening(farm,player)
        if not opening or opening.index~=e.index or not matches(e,opening.gap) then return false,"gapGone" end
        if not forget then
            if e.confirm then return false,"changed" end
            -- Keep the previewed end if the player is on the midpoint.
            if opening.flip~=e.flip then
                local g=opening.gap
                if math.abs(W.distance(x,z,g.ax,g.az)-W.distance(x,z,g.bx,g.bz))>.18 then return false,"changed" end
            end
            local plan,why=W.planGap(opening.gap,opening.index,e.action,e.flip)
            if not plan then return false,why end
            return W.fillGap(farm,player,plan)
        end
    end
    if not e.confirm then
        W.removal[id]={hit=hit,opening=opening and opening.gap,token=e.token,version=e.version,tool=tool,
            farm=farm,player=player,connection=connection,at=g_time}
        return false,remove and "armCut" or "armForget",e.token
    end
    if not prev or prev.farm~=farm or prev.tool~=tool or prev.player~=player or prev.connection~=connection
        or prev.token~=e.token or prev.version~=e.version or g_time-prev.at<250 or g_time-prev.at>4000 then return false,"changed" end
    if forget then
        if prev.opening~=opening.gap then return false,"changed" end
        local list={}
        for i,g in ipairs(W.gaps[farm]) do if i~=e.index then list[#list+1]=g end end
        W.gapsChanged(farm,list)
        return true,"forgotten"
    end
    if not sameTarget(hit,prev.hit) then return false,"changed" end
    local list,why=W.withOpening(farm,hit)
    if not list then return false,why end
    if hit.cross then return W.liftKit(prev) end
    local accept,code,amount=W.recover(farm,player,hit)
    if not accept then return false,code,amount end
    local ok,reason=W.removeOne(farm,hit,list,accept)
    if not ok then return false,reason end
    return true,code,amount
end
function W.handleAlter(e,connection)
    if not g_server or not W.ready or not g_currentMission.isRunning then return end
    local actor
    if connection then actor=g_currentMission:getPlayerByConnection(connection) else actor=g_localPlayer end
    if not actor or not actor.userId or g_time<(W.lastInput[actor.userId] or 0) then return end
    W.lastInput[actor.userId]=g_time+120
    local ok,code,n=process(e,connection,actor)
    if ok then W.lastInput[actor.userId]=g_time+475 end
    W.tell(actor,code,n)
end

local titles={"gapWood","gapStone","gapGate","gapFlip","gapStile"}
local function price(hit)
    if hit.cross then return W.t(hit.cross==1 and "removeGate" or "removeStile") end
    local q=W.yieldFor(hit)
    if hit.k==W.stone then return string.format(W.t("removeWall"),q) end
    return string.format(W.t("removeFence"),W.stockText(q))
end
function W.resetAlter(s,choice)
    W.stopInspection(s)
    s.alter,s.armed,s.hit,s.opening,s.plan,s.invalid=choice,nil,nil,nil,nil,nil
    s.kind,s.nextLook,s.alterTitle=nil,nil,nil
    W.markerDirty=true
end
function W.inspectAlter(s,force)
    if not s.alter or (not force and s.nextLook and g_time<s.nextLook) then return end
    s.nextLook=g_time+55
    local farm=g_localPlayer:getFarmId()
    local armed=s.armed
    local hit,opening,plan,reason,title
    if s.alter==0 then
        hit=W.pickPiece(g_localPlayer)
        title=hit and price(hit) or W.t("aimCut")
    else
        opening=W.findOpening(farm,g_localPlayer)
        local name=W.t(titles[s.alter])
        if opening then
            plan,reason=W.planGap(opening.gap,opening.index,s.alter,opening.flip)
            local g=opening.gap
            if plan and #plan.route==3 then
                title=string.format(W.t("plusReturn"),name,plan.route[3].bays,W.t(plan.k==1 and "mTimber" or "mStone"))
            else
                title=string.format(W.t("openingSize"),name,W.distance(g.ax,g.az,g.bx,g.bz),plan and "" or W.t("noFit"))
            end
        else title=string.format(W.t("aimGap"),name) end
    end
    if armed and (g_time>armed.untilTime or armed.farm~=farm or armed.version~=W.gapRevision(farm)
        or (armed.hit and not sameTarget(armed.hit,hit)) or (armed.gap and (not opening or not W.sameSpan(armed.gap,opening.gap)))) then
        s.armed=nil
    end
    if s.armed and s.armed.ready and hit then title=W.t("confirmCut") end
    if s.hit and not sameTarget(s.hit,hit) or hit and not s.hit
        or opening and (not s.opening or opening.index~=s.opening.index or opening.flip~=s.opening.flip
        or not W.sameSpan(opening.gap,s.opening.gap)) or s.opening and not opening
        or title~=s.alterTitle then W.markerDirty=true s.kind=nil end
    s.hit,s.opening,s.plan,s.invalid,s.alterTitle=hit,opening,plan,reason,title
end
function W.alterLabels(s,label)
    W.inspectAlter(s,false)
    local nextOption=(s.alter+1)%6
    if nextOption==2 and not W.enabled(W.stone) then nextOption=3 end
    s.nextOption=nextOption
    label("switch",false)
    label("primary",true,s.alterTitle)
    label("secondary",true,string.format(W.t("cycleGap"),W.t(titles[nextOption] or "cutMode")))
    label("clear",s.opening~=nil,W.t(s.armed and s.armed.ready and "confirmForget" or "dismiss"))
end
function W.alterNotice(code,token)
    local tool=g_localPlayer:getHeldHandTool()
    local s=tool and tool.wfMallet
    if not s or not s.alter then return end
    if code=="armCut" or code=="armForget" then
        if s.armed and s.armed.token==token then s.armed.ready=true s.kind=nil s.nextLook=nil end
    elseif code=="returnWood" or code=="returnStone" then
        W.resetAlter(s,code=="returnWood" and 1 or 2)
    elseif code=="tookWood" or code=="tookStone" or code=="liftGate" or code=="liftStile" or code=="forgotten" then
        W.resetAlter(s,0)
    end
end
function W.alterInput(s,action)
    if action==InputAction.WF_TOOL_OPTION then W.resetAlter(s,s.nextOption) return end
    if action~=InputAction.ACTIVATE_HANDTOOL and action~=InputAction.WF_CLEAR then return end
    local last=s.hit
    local selected=s.opening
    W.inspectAlter(s,true)
    local hit,opening=s.hit,s.opening
    local forget=action==InputAction.WF_CLEAR
    if (s.alter==0 and (not hit or forget)) or (s.alter~=0 and not opening) then
        return W.tell(g_localPlayer,s.alter==0 and "aimCut" or "gapGone")
    end
    if hit and not sameTarget(last,hit) or opening and (not selected or not W.sameSpan(selected.gap,opening.gap)
        or selected.flip~=opening.flip) then return W.tell(g_localPlayer,"changed") end
    if not hit and not forget and not s.plan then return W.tell(g_localPlayer,s.invalid) end
    local g=hit or opening.gap
    local farm=g_localPlayer:getFarmId()
    local e=WFAlterEvent.emptyNew()
    e.kind,e.version,e.action=g.k,W.gapRevision(farm),forget and 6 or s.alter
    e.ax,e.az,e.bx,e.bz=g.ax,g.az,g.bx,g.bz
    e.index,e.ordinal,e.flip=hit and hit.seg.id or opening.index,hit and hit.ordinal or 0,opening and opening.flip or false
    W.alterSerial=(W.alterSerial or 0)%2147483646+1
    e.token,e.confirm=W.alterSerial,false
    if hit or forget then
        -- The server requires distinct, deliberate presses. A fast second
        -- click must not spend the one-use acknowledgement or change aim.
        if s.armed and g_time<s.armed.earliest then return end
        if s.armed and s.armed.ready then
            e.token,e.confirm=s.armed.token,true
            s.armed=nil
        else
            s.armed={hit=hit,gap=opening and opening.gap,farm=farm,version=e.version,token=e.token,earliest=g_time+250,untilTime=g_time+4000}
        end
    else s.armed=nil end
    s.kind,s.nextLook=nil,nil
    if g_server then W.handleAlter(e,nil)
    elseif g_client and g_client:getServerConnection() then g_client:getServerConnection():sendEvent(e) end
end

function W:draw()
    if not g_localPlayer or g_localPlayer:getIsInVehicle() then return end
    local tool=g_localPlayer:getHeldHandTool()
    if tool and tool.wfSurvey and tool:getIsActiveForInput(true) then W.drawSnap(tool.wfSurvey) end
    local s=tool and tool.wfMallet
    if s and (s.alter==0 or s.inspect) and s.hit and tool:getIsActiveForInput(true) and entityExists(s.hit.node) then
        DebugShapeOutline.render(s.hit.node,true,true)
    end
end
