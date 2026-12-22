-- Client-side, non-physical markers. One cached template, a small reuse
-- pool around the viewer, and two live preview shapes while holding the reel.
local W=WelshFencing
local view
local function open()
    if view then return view end
    if W.noMarkers then return end
    local file,request=g_i3DManager:loadSharedI3DFile(W.directory.."objects/handTools/markers.i3d",false,false)
    if not file or file==0 then
        W.noMarkers=true
        Logging.warning("Welsh Fencing: the peg and twine model could not be opened.")
        return
    end
    local pair=getChildAt(file,0)
    local root=createTransformGroup("derwenSurvey")
    link(getRootNode(),root)
    setVisibility(file,false)
    view={file=file,request=request,root=root,peg=getChildAt(pair,0),line=getChildAt(pair,1),
        pegs={false},lines={false},mates={},elapsed=0,nextPreview=0,
        gateModel=getChildAt(pair,2),stileModel=getChildAt(pair,3),
        gates={false},stiles={false}}
    return view
end
function W.freeMarkers()
    if view then
        if entityExists(view.root) then delete(view.root) end
        if entityExists(view.file) then delete(view.file) end
        if view.request then g_i3DManager:releaseSharedI3DFile(view.request) end
    end
    W.noMarkers,view=nil,nil
end
local function take(pool,index,model)
    local n=pool[index]
    if not n then
        n=clone(model,false,false,false)
        link(view.root,n)
        pool[index]=n
    end
    setVisibility(n,true)
    return n
end
local function peg(i,x,y,z,scale,dx,dz,tall,pool)
    local n=take(pool or view.pegs,i,view.peg)
    setScale(n,scale,tall and 3.05 or scale,scale)
    setWorldTranslation(n,x,y,z)
    local len=math.sqrt(dx*dx+dz*dz)
    if len>.01 then setWorldDirection(n,dx/len,0,dz/len,0,1,0) end
    return n
end
local function line(i,x,y,z,a,b,c)
    local dx,dy,dz=a-x,b-y,c-z
    local l=math.sqrt(dx^2+dy^2+dz^2)
    if l<.02 or dx*dx+dz*dz<.0001 then
        if view.lines[i] then setVisibility(view.lines[i],false) end
        return
    end
    local n=take(view.lines,i,view.line)
    setWorldTranslation(n,x,y,z)
    setWorldDirection(n,dx/l,dy/l,dz/l,0,1,0)
    setScale(n,1,1,l)
end
-- The guides are geometry only. No gate animations, triggers or network
-- objects exist until a player actually fits a kit.
local function guide(i,spec,a,b)
    local stile=spec.id=="STEP_STILE"
    local n=take(stile and view.stiles or view.gates,i,stile and view.stileModel or view.gateModel)
    if spec.reverse then a,b=b,a end
    local y=W.height(a.x,a.z)
    local dx,dy,dz=b.x-a.x,W.height(b.x,b.z)-y,b.z-a.z
    local l=math.sqrt(dx*dx+dy*dy+dz*dz)
    if l>.01 then
        setWorldTranslation(n,a.x,y,a.z)
        setWorldDirection(n,dx/l,dy/l,dz/l,0,1,0)
    end
end
local function hide(pool,i)
    if pool[i] then setVisibility(pool[i],false) end
end
local function refresh(farm,x,z)
    local np,nl,ng,ns=1,1,1,1 -- slot one is reserved for the preview
    for k=1,2 do
        local r=W.route(farm,k)
        if r and W.enabled(k) then
            local px,pz=r[1].x,r[1].z
            local sc=1.44
            if W.distance(x,z,px,pz)<85 then
                np=np+1
                peg(np,px,W.height(px,pz),pz,sc,0,1,r[1].snapEnd)
            end
            for i=2,#r do
                local a,b=r[i-1],r[i]
                local spec=W.crossings[b.cross]
                if spec and W.distance(x,z,b.x,b.z)<85 then
                    if spec.id=="STEP_STILE" then ns=ns+1 guide(ns,spec,a,b)
                    else ng=ng+1 guide(ng,spec,a,b) end
                end
                for j=1,b.bays do
                    local tx,tz=W.point(a.x,a.z,b.x,b.z,j/b.bays)
                    local scale=j==b.bays and 1.07 or .74
                    if W.distance(x,z,tx,tz)<85 then
                        local y=W.height(tx,tz)
                        np=np+1
                        peg(np,tx,y,tz,scale,tx-px,tz-pz,j==b.bays and b.snapEnd)
                        if not spec then
                            nl=nl+1
                            line(nl,px,W.height(px,pz)+.33*sc,pz,tx,y+.33*scale,tz)
                        end
                    end
                    px,pz,sc=tx,tz,scale
                end
            end
        end
    end
    -- Only the selected opening or panel is marked. A valid fit shows
    -- the paid crossing and each future return. No guide is physical.
    local held=g_localPlayer:getHeldHandTool()
    local s=held and held.wfMallet
    if s and s.alter and held:getIsActiveForInput(true) then
        local function stake(a,h)
            if W.distance(x,z,a.x,a.z)<85 then
                np=np+1
                peg(np,a.x,W.height(a.x,a.z),a.z,h,0,1)
            end
        end
        local function stringLine(a,b,h)
            nl=nl+1
            line(nl,a.x,W.height(a.x,a.z)+h,a.z,b.x,W.height(b.x,b.z)+h,b.z)
        end
        if s.hit then
            local a,b={x=s.hit.ax,z=s.hit.az},{x=s.hit.bx,z=s.hit.bz}
            stake(a,1.65) stake(b,1.65)
            stringLine(a,b,1.56)
        elseif s.opening then
            local g=s.opening.gap
            local r=s.plan and s.plan.route
            if r then
                stake(r[1],1.65)
                for i=2,#r do
                    local a,b=r[i-1],r[i]
                    local spec=W.crossings[b.cross]
                    if spec then
                        if spec.id=="STEP_STILE" then ns=ns+1 guide(ns,spec,a,b)
                        else ng=ng+1 guide(ng,spec,a,b) end
                        stake(b,1.18)
                    else
                        local prev=a
                        for j=1,b.bays do
                            local tx,tz=W.point(a.x,a.z,b.x,b.z,j/b.bays)
                            local nextPeg={x=tx,z=tz}
                            if W.distance(x,z,tx,tz)<85 then
                                stake(nextPeg,j==b.bays and 1.18 or .93)
                                stringLine(prev,nextPeg,.39)
                            end
                            prev=nextPeg
                        end
                    end
                end
            else
                stake({x=g.ax,z=g.az},1.3) stake({x=g.bx,z=g.bz},1.3)
            end
        end
    end
    for i=np+1,#view.pegs do setVisibility(view.pegs[i],false) end
    for i=nl+1,#view.lines do setVisibility(view.lines[i],false) end
    for i=ng+1,#view.gates do hide(view.gates,i) end
    for i=ns+1,#view.stiles do hide(view.stiles,i) end
    W.markerDirty=false
    view.x,view.z,view.elapsed=x,z,0
end
function W.markers(farm,dt)
    local held=not g_localPlayer:getIsInVehicle() and g_localPlayer:getHeldHandTool()
    local live=held and held.wfSurvey and held:getIsActiveForInput(true)
    local changing=held and held.wfMallet and held.wfMallet.alter and held:getIsActiveForInput(true)
    if not live and not changing and not W.route(farm,1) and not W.route(farm,2) then
        if view then W.freeMarkers() end
        return
    end
    local v=open()
    if not v then return end
    local x,_,z=g_localPlayer:getPosition()
    v.elapsed=v.elapsed+dt
    if W.markerDirty or not v.x or W.distance(v.x,v.z,x,z)>5 or v.elapsed>3000 then refresh(farm,x,z) end
    if not live then
        hide(v.pegs,1) hide(v.lines,1) hide(v.gates,1) hide(v.stiles,1)
        for i=1,#v.mates do hide(v.mates,i) end
        v.focus,v.active,v.nextPreview=nil,nil,0
        return
    end
    local reel=held.wfSurvey
    local k,choice=W.selection,W.choice or 0
    local old=reel.aim
    if old and old.choice==choice and old.k==k and old.farm==farm and old.rev==W.revision(farm,k)
        and g_time<v.nextPreview then return end
    v.nextPreview=g_time+47
    hide(v.gates,1) hide(v.stiles,1) hide(v.pegs,1) hide(v.lines,1)
    for i=1,#v.mates do hide(v.mates,i) end
    v.focus,v.active=nil,nil
    local r=W.route(farm,k)
    local a=r and r[#r]
    if choice~=0 and (not a or W.distance(x,z,a.x,a.z)>3.35) then
        reel.aim=nil
        return
    end
    local aim=W.reelAim(g_localPlayer,farm,k,choice,false)
    local pt,snap=aim.point,aim.snap
    if choice~=0 then
        if not pt then return end
        local dx,dz=pt.x-a.x,pt.z-a.z
        local tip=peg(1,pt.x,W.height(pt.x,pt.z),pt.z,1.07,dx,dz,snap and not snap.tail)
        guide(1,W.crossings[choice],a,pt)
        if snap then
            v.active,v.focus=aim,tip
            local tail=snap.tail
            if tail then
                line(1,pt.x,W.height(pt.x,pt.z)+.35,pt.z,tail.x,W.height(tail.x,tail.z)+.35,tail.z)
                for j=1,tail.bays do
                    local tx,tz=W.point(pt.x,pt.z,tail.x,tail.z,j/tail.bays)
                    local n=peg(j,tx,W.height(tx,tz),tz,1.1,dx,dz,j==tail.bays,v.mates)
                    if j==tail.bays then v.focus=n end
                end
            end
        end
        return
    end
    local target=pt or (snap and snap.target) or aim
    local tx,tz=target.x,target.z
    local y=W.height(tx,tz)
    local tip=peg(1,tx,y,tz,pt and (snap and 1.25 or 1) or .45,tx-x,tz-z,snap and pt)
    if pt and snap then v.active,v.focus=aim,tip end
    if pt and a then
        local lastScale=#r==1 and 1.44 or 1.07
        line(1,a.x,W.height(a.x,a.z)+.33*lastScale,a.z,tx,y+.33,tz)
    end
end
function W.drawSnap(reel)
    if not view or not view.focus or not view.active or reel.aim~=view.active then return end
    local a=view.active
    if a.farm==g_localPlayer:getFarmId() and a.k==W.selection and a.choice==(W.choice or 0)
        and a.rev==W.revision(a.farm,a.k) and entityExists(view.focus) then
        DebugShapeOutline.render(view.focus,true,true)
    end
end
