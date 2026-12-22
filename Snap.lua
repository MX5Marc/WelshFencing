-- A reel preview is only a proposal. The server resolves both physical ends
-- again on click and checks the complete opening before the first stroke.
local W=WelshFencing
local radius=.80
local contact=.035 -- also covers the compressed native endpoints on a client
local function collect(x,z,range)
    local spans={}
    local r=range+contact
    for k=1,2 do
        local p,why=W.parent(k,false)
        if p then
            local fence=p:getFence()
            for _,seg in ipairs(fence:getSegments()) do
                if not seg.parentBackup and not seg.notYetFinalized and seg.id then
                    local ax,_,az=seg:getStartPos()
                    local bx,_,bz=seg:getEndPos()
                    -- Keep local spans only, including long runs across the query.
                    if ax and bx and math.min(ax,bx)<=x+r and math.max(ax,bx)>=x-r
                        and math.min(az,bz)<=z+r and math.max(az,bz)>=z-r
                        and fence:getSegmentById(seg.id)==seg and W.distance(ax,az,bx,bz)>.01 then
                        spans[#spans+1]={k=k,id=seg.id,ax=ax,az=az,bx=bx,bz=bz}
                    end
                end
            end
        elseif why=="wait" then spans.wait=true end
    end
    return spans
end
local function exposed(spans,owner,x,z)
    for _,v in ipairs(spans) do
        if v~=owner and W.relative(x,z,v.ax,v.az,v.bx,v.bz)<=contact then return false end
    end
    return true
end
local function before(a,b)
    if a.k~=b.k then return a.k<b.k end
    if a.id~=b.id then return a.id<b.id end
    return a.side<b.side
end
local function closest(spans,farm,x,z,range,filter)
    local best,score
    local function visit(v,side,ax,az,bx,bz)
        local distance=W.distance(ax,az,x,z)
        if distance>range+.000001 then return end
        local p={x=ax,z=az,k=v.k,id=v.id,side=side,otherX=bx,otherZ=bz}
        local n=distance
        if filter then n=filter(p,distance) end
        if not n or (best and (n>score or n==score and not before(p,best))) then return end
        if exposed(spans,v,ax,az) and g_farmlandManager:getIsOwnedByFarmAtWorldPosition(farm,ax,az) then
            best,score=p,n
        end
    end
    for _,v in ipairs(spans) do
        visit(v,1,v.ax,v.az,v.bx,v.bz)
        visit(v,2,v.bx,v.bz,v.ax,v.az)
    end
    return best,score
end
local function anchor(spans,farm,a)
    local p=closest(spans,farm,a.x,a.z,g_server and .004 or contact)
    if p and (not a.snapEnd or p.k==a.snapEnd) then return p end
end
local function plain(farm,k,r,x,z)
    local a=r[#r]
    local spans=collect(x,z,radius)
    local hit,d=closest(spans,farm,x,z,radius,function(p,dist)
        if not a or W.distance(p.x,p.z,a.x,a.z)>contact then return dist end
    end)
    local snap
    if hit then snap={target=hit} end
    if #r>=3 then
        local gap=W.distance(x,z,r[1].x,r[1].z)
        -- Building the first side occupies its anchor. Keep a closing peg
        -- tied to the route origin even if it currently coincides with an end.
        local same=hit and W.distance(hit.x,hit.z,r[1].x,r[1].z)<=contact
        if gap<=radius and (same or not d or gap<d) then snap={loop=true,target=r[1]} end
    end
    if snap then
        if spans.wait then return nil,"wait",false,snap end
        x,z=snap.target.x,snap.target.z
    end
    local b,why,adjusted=W.propose(r,k,x,z,snap and not g_server and not snap.loop)
    if snap then
        -- A locked stake must never slide into the stone length dead band.
        if adjusted then return nil,"badFit",false,snap end
        if b then
            if snap.loop then b.closeLoop=true else b.snapEnd=hit.k end
        end
    end
    return b,why,adjusted,snap
end
-- Prefer the opening left by the mallet. Also recognise opposed free
-- ends from Construction. Do not reach across a field to an unrelated run.
local function mate(spans,farm,a,source,dx,dz,length)
    local recorded={}
    for i,g in ipairs(W.gaps[farm] or {}) do
        if W.distance(a.x,a.z,g.ax,g.az)<=contact then
            recorded[#recorded+1]={x=g.bx,z=g.bz,index=i}
        elseif W.distance(a.x,a.z,g.bx,g.bz)<=contact then
            recorded[#recorded+1]={x=g.ax,z=g.az,index=i}
        end
    end
    return closest(spans,farm,a.x,a.z,length+7.2,function(p,d)
        if d<.5 or p.id==source.id and p.k==source.k then return end
        local ux,uz=(p.x-a.x)/d,(p.z-a.z)/d
        local lateral=math.abs(ux*dz-uz*dx)*length
        if ux*dx+uz*dz<=0 or lateral>radius+.000001 then return end
        for _,g in ipairs(recorded) do
            if W.distance(g.x,g.z,p.x,p.z)<=contact then
                p.gap=g.index
                return lateral+d*.001
            end
        end
        if d>length+3.6+.004 then return end
        -- Approaches may meet a corner, but neither may double back into
        -- the proposed opening. Closest obstruction wins, even if too short.
        if (source.otherX-a.x)*ux+(source.otherZ-a.z)*uz>.004 or
           (p.otherX-p.x)*ux+(p.otherZ-p.z)*uz<-.004 then return end
        return 1+d
    end)
end
function W.surveyProposal(farm,k,x,z,choice)
    local r=W.route(farm,k) or {}
    if not W.finite(x) or not W.finite(z) then return nil,"blocked" end
    if not choice or choice==0 then return plain(farm,k,r,x,z) end
    local a,spec=r[#r],W.crossings[choice]
    if not a or not spec then return nil,"firstPeg" end
    local len=math.sqrt(x*x+z*z)
    if len<.5 or len>1.5 then return nil,"blocked" end
    local spans=collect(a.x,a.z,spec.length+7.2)
    local source=anchor(spans,farm,a)
    if a.snapEnd and not source then return nil,"snapLost" end
    local target=source and mate(spans,farm,a,source,x/len,z/len,spec.length)
    if not target then return W.projectCrossing(r,choice,x,z) end
    local lock={source=source,target=target,version=target.gap and W.gapRevision(farm) or 0}
    if spans.wait then return nil,"wait",false,lock end
    local g={k=k,ax=a.x,az=a.z,bx=target.x,bz=target.z}
    local plan,why=W.planGap(g,target.gap,choice+2,false,k)
    if not plan then return nil,why,false,lock end
    local b,tail=plan.route[2],plan.route[3]
    if #r+#plan.route-1>W.maxPegs or W.remaining(r)+W.remaining(plan.route)>W.maxBays then
        return nil,"limit",false,lock
    end
    if #r>=2 then
        local prev=r[#r-1]
        local d=W.distance(prev.x,prev.z,a.x,a.z)*W.distance(a.x,a.z,b.x,b.z)
        if (b.x-a.x)*(prev.x-a.x)+(b.z-a.z)*(prev.z-a.z)>.96*d then return nil,"backtrack",false,lock end
    end
    if tail then tail.coupled=true end
    local last=plan.route[#plan.route]
    if #r>=3 and W.distance(target.x,target.z,r[1].x,r[1].z)<=(g_server and .004 or contact) then
        last.closeLoop=true
    else last.snapEnd=target.k end
    if not tail and g_server then last.x,last.z=target.x,target.z end
    lock.plan,lock.tail=plan,tail
    return b,nil,false,lock
end

-- A physical target needs both the same native segment end and the same
-- position. A free click must never become a snap in transit or vice versa.
local function sameEnd(a,b)
    if not a or not b then return a==b end
    return a.k==b.k and a.id==b.id and a.side==b.side and W.finite(a.x) and W.finite(a.z)
        and W.distance(a.x,a.z,b.x,b.z)<=contact
end
function W.sameSnap(expected,actual)
    if not expected or not actual then return expected==actual end
    if expected.invalid then return false end
    if expected.loop or actual.loop then return expected.loop==actual.loop end
    return sameEnd(expected.source,actual.source) and sameEnd(expected.target,actual.target)
        and (expected.version or 0)==(actual.version or 0)
        and (expected.tail and expected.tail.bays or 0)==(actual.tail and actual.tail.bays or 0)
end
-- A route stores coordinates and material only. Native segment IDs can
-- change when the game loads a save or an unrelated bay gets repaired.
function W.checkSurveyEnds(farm,k,r)
    if not r or not r[2] then return true end
    local a,b=r[1],r[2]
    local last=r[3] and r[3].coupled and r[3] or b
    for _,pt in ipairs({a,last}) do
        if pt.snapEnd then
            local spans=collect(pt.x,pt.z,contact)
            if spans.wait then return false,"wait" end
            if not anchor(spans,farm,pt) then return false,"snapLost" end
        end
    end
    if a.snapEnd or last.snapEnd or last.closeLoop then
        local path={a,b}
        if last~=b then path[3]=last end
        return W.checkOpening(farm,{route=path,k=k,bx=last.x,bz=last.z})
    end
    return true
end

-- Use the same resolver for the ghost, F1 and the click. Keep the last
-- visible target for one preview interval so a replaced end is never
-- silently substituted between draw and input. Never reuse its aim vector.
function W.reelAim(player,farm,k,choice,click)
    local held=player:getHeldHandTool()
    local reel=held and held.wfSurvey
    local x,z
    if choice~=0 then x,z=player:getCurrentFacingDirection()
    else x,z=W.surveyPoint(player) end
    local rev=W.revision(farm,k)
    local last=reel and reel.aim
    if click and last and last.farm==farm and last.k==k and last.rev==rev and last.choice==choice then
        return {x=x,z=z,snap=last.snap}
    end
    local pt,why,_,snap=W.surveyProposal(farm,k,x,z,choice)
    if snap and not pt then snap.invalid=true end
    local aim={x=x,z=z,point=pt,reason=why,snap=snap,farm=farm,k=k,choice=choice,rev=rev,time=g_time}
    if reel and not click then reel.aim=aim end
    return aim
end
function W.reelHint(reel,farm,k,choice,rev)
    local a=reel and reel.aim
    if not a or a.farm~=farm or a.k~=k or a.rev~=rev or a.choice~=choice or g_time-a.time>250 then return end
    if a.reason=="snapLost" then return W.t("snapLostShort") end
    local lock=a.snap
    if not lock then return end
    if not a.point then
        if a.reason=="tooNarrow" then return W.t("snapShort") end
        if a.reason=="badFit" or a.reason=="short" then return W.t("snapUnfit") end
        return W.t(a.reason)
    end
    if lock.loop then return W.t("snapLoop") end
    if not lock.source then return W.t(lock.target.k==W.timber and "snapWood" or "snapStone") end
    local label=W.t(choice==3 and "gapStile" or choice==2 and "gapFlip" or "gapGate")
    if not lock.tail then return string.format(W.t("snapExact"),label) end
    local metres=string.format("%.2f",W.distance(a.point.x,a.point.z,lock.tail.x,lock.tail.z))
    return string.format(W.t("snapFill"),label,metres,W.t(k==W.timber and "mTimber" or "mStone"))
end
