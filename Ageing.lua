-- Welsh Fencing | Per-bay service history. Only the server owns this table.
-- Native fence XML persists the appearance. IDs belong to a network session,
-- so save only the measured span, material and service history in the sidecar.
local W=WelshFencing
local A={speed=3}
W.age=A
A.stages={{"SEGMENT","WEATHERED","FAILING","BROKEN"},
          {"SEGMENT","WEATHERED","DIPPED","CRUMBLING","BREACHED"}}
local timings={{0,24,60,150},{0,60,120,240,420}}
local limits={{120,180},{360,480}}
local speeds={[0]=1,[1]=3,[3]=6,[6]=0}
function A.rank(k,id)
    if k==1 and id=="PATCHED" or k==2 and id=="BROKEN" then return 3 end
    for i,v in ipairs(A.stages[k] or {}) do if v==id then return i end end
end
function A.month()
    local e=g_currentMission and g_currentMission.environment
    if e and e.currentYear and e.currentPeriod then return (e.currentYear-1)*12+e.currentPeriod end
end
function A.reset()
    A.speed,A.total,A.live,A.last=3,0,0,nil
    A.records=setmetatable({},{__mode="k"})
    A.pending,A.queue,A.cursor,A.nextTry={},{},1,0
    A.requests,A.announced,A.alerts={},{},{}
    A.remindAt=g_time+5000
end
-- Deterministic variation by location, independent of save order or direction.
-- Avoid changing the random series used by the rest of the game.
local function lifespan(k,a)
    local x=math.floor((a.ax+a.bx)*50+.5)
    local z=math.floor((a.az+a.bz)*50+.5)
    local noise=math.sin(x*12.9898+z*78.233+k*43.397)*43758.5453
    local lo,hi=limits[k][1],limits[k][2]
    return lo+math.floor((noise-math.floor(noise))*(hi-lo+1))
end
local function start(k,stage,r)
    local times=timings[k]
    return math.floor(times[stage]*r.life/times[#times]+.5)
end
local function adopt(k,id,r)
    r.life=lifespan(k,r)
    r.born=A.total-start(k,A.rank(k,id),r)
    r.entered=A.live
    if id=="FAILING" or id=="DIPPED" or id=="CRUMBLING" or k==2 and id=="BROKEN" then r.unread=true end
    if id=="PATCHED" then r.used,r.untilAge=true,A.total+24 end
    return r
end
local function near(a,b)
    return W.distance(a.ax,a.az,b.ax,b.az)<.016 and W.distance(a.bx,a.bz,b.bx,b.bz)<.016
        or W.distance(a.ax,a.az,b.bx,b.bz)<.016 and W.distance(a.bx,a.bz,b.ax,b.az)<.016
end
-- Bucket the saved centres, then match both ends to tolerate XML rounding
-- without giving a nearby parallel run or different template the same age.
local function cell(r,dx,dz)
    return (math.floor((r.ax+r.bx)*.5)+dx)..":"..(math.floor((r.az+r.bz)*.5)+dz)
end
local function put(index,id,r)
    local key=cell(r,0,0)
    index[key]=index[key] or {}
    index[key][r]=id
end
local function take(index,id,a)
    if not index then return end
    for i=-1,1 do for j=-1,1 do
        local bucket=index[cell(a,i,j)]
        if bucket then
            for r,template in pairs(bucket) do
                if id==template and near(r,a) then
                    bucket[r]=nil
                    r.ax,r.az,r.bx,r.bz=a.ax,a.az,a.bx,a.bz
                    return r
                end
            end
        end
    end end
end
local function attach(k,seg,index)
    local id=seg:getId()
    if not A.rank(k,id) or seg.notYetFinalized or not seg.root or not entityExists(seg.root) then return end
    local records={}
    for i,node in seg:iteratorPanels() do
        local x,_,z,tx,_,tz=seg:getSegmentPartStartEnd(node)
        if not x or not tx then return end
        local a={ax=x,az=z,bx=tx,bz=tz}
        records[i]=take(index,id,a) or adopt(k,id,a)
        if records[i].impact then W.impacts.resume(k,seg,i,node,records[i]) end
        if records[i].unread then A.alerts[records[i]]=seg end
    end
    if #records>0 then A.records[seg]=records return records end
end
function A.survivors(k,old,parts)
    local rows=A.records[old]
    if not rows or not parts then return end
    local index={}
    for _,r in ipairs(rows) do put(index,old:getId(),r) end
    A.records[old]=nil
    for _,part in ipairs(parts) do attach(k,part,index) end
end
local function watch(k,f)
    -- Construction's own bulldozer can split an old multi-panel stroke.
    -- Wrap only our two live fence instances. A later rebuild in an empty
    -- span is a new object, even if its coordinates and material are equal.
    if f.wfAgeSplit or not f.deleteSegmentPart then return end
    f.wfAgeSplit=true
    local previous=f.deleteSegmentPart
    f.deleteSegmentPart=function(fence,seg,node,whole)
        if g_server and W.ready and seg and A.rank(k,seg:getId()) then
            A.get(k,seg)
            local parts=previous(fence,seg,node,whole)
            A.survivors(k,seg,parts)
            return parts
        end
        return previous(fence,seg,node,whole)
    end
end
function A.get(k,seg)
    if not g_server or not seg or not seg.fence or not A.rank(k,seg:getId()) then return end
    if A.records[seg] then return A.records[seg] end
    watch(k,seg.fence)
    return attach(k,seg,A.pending[k])
end
function A.canBrace(k,seg,i)
    if k~=W.timber or (seg:getId()~="FAILING" and seg:getId()~="BROKEN") then return false end
    local rows=A.get(k,seg)
    return rows and rows[i] and not rows[i].used or false
end
function A.cost(hit)
    if hit.id=="SEGMENT" then return 0 end
    if hit.k==1 then return 1 end
    return W.stoneCost(W.distance(hit.ax,hit.az,hit.bx,hit.bz),hit.id)
end
local function goal(k,id,r)
    local stage=A.rank(k,id)
    if stage==#A.stages[k] then return nil,0 end
    if id=="PATCHED" then return "FAILING",math.max(0,r.untilAge-A.total) end
    local remaining=math.max(0,start(k,stage+1,r)-(A.total-r.born))
    if stage>=3 then
        -- Active calendar months, even when 6 service months elapse per month.
        remaining=math.max(remaining,(12-(A.live-r.entered))*A.speed)
    end
    return A.stages[k][stage+1],remaining
end
function A.inspect(k,id,r)
    local age=A.total-r.born
    local stage=A.rank(k,id)
    local nextId,left=goal(k,id,r)
    local condition=math.max(1,math.min(100,math.ceil(100*(r.life-age)/r.life)))
    if not nextId then condition=0
    elseif id=="PATCHED" then condition=math.max(25,condition) end
    return age,condition,nextId and (A.speed==0 and -1 or math.ceil(left/A.speed)) or -2
end
function A.commit(k,old,parts,runs,rows,changes,natural)
    A.records[old]=nil
    for j,part in ipairs(parts) do
        local run=runs[j]
        local records={}
        for i=run.first,run.last do
            local r=rows[i]
            local id=changes[i]
            if id then
                r.entered=A.live
                r.untilAge=nil
                if id=="SEGMENT" or id=="PATCHED" then r.unread,A.alerts[r]=nil,nil end
                if natural and (id=="FAILING" or id=="DIPPED" or id=="CRUMBLING") then r.unread=true end
                if id=="SEGMENT" then
                    r.born,r.used=A.total,nil
                elseif id=="PATCHED" then
                    r.used,r.untilAge=true,A.total+24
                else
                    -- A worn bay has reached at least the threshold for its new stage.
                    r.born=math.min(r.born,A.total-start(k,A.rank(k,id),r))
                end
            end
            if r.unread then A.alerts[r]=part end
            records[#records+1]=r
        end
        A.records[part]=records
    end
end
local function visit(fn)
    for k=1,2 do
        local parent,why=W.parent(k,false)
        if parent then
            for _,seg in ipairs(parent:getFence():getSegments()) do
                if not seg.parentBackup and not seg.notYetFinalized then
                    local records=A.get(k,seg)
                    if records then fn(k,parent,seg,records) end
                end
            end
        end
        if why~="wait" then A.pending[k]=nil end
    end
end
local function due(k,seg,records,changes)
    local count=0
    local id=seg:getId()
    for i,r in ipairs(records) do
        local new,left=goal(k,id,r)
        if new and left<=0 then
            if not changes then return true end
            changes[i]=new
            count=count+1
        end
    end
    return count>0
end
local function schedule()
    A.queue,A.cursor,A.nextTry={},1,0
    if A.speed==0 then return end
    visit(function(k,p,seg,records)
        if due(k,seg,records) then A.queue[#A.queue+1]={k=k,parent=p,seg=seg} end
    end)
end
function A.advance()
    if not g_server or not W.ready then return end
    local month=A.month()
    if not month or month==A.last then return end
    local elapsed=A.last and month-A.last or 0
    A.last=month
    if elapsed<=0 or A.speed==0 then return end
    -- Adopt construction-menu additions before crediting the past period.
    -- Per-frame work is just a calendar comparison and any queued swaps.
    visit(function() end)
    A.total,A.live=A.total+elapsed*A.speed,A.live+elapsed
    schedule()
end
function A.cycleSpeed()
    A.advance()
    A.speed=speeds[A.speed]
    schedule()
end
-- A warning can mature with nobody online. Keep it on the affected bay
-- until a farmer can receive it. Check current ownership on delivery.
local function announce()
    if not next(A.alerts) or g_time<A.remindAt then return end
    A.remindAt=g_time+5000
    local ready={}
    local function add(player)
        local farm=player and player:getFarmId()
        if farm and farm>0 then
            ready[farm]=ready[farm] or {}
            table.insert(ready[farm],player)
        end
    end
    add(g_localPlayer)
    for _,conn in pairs(g_server.clientConnections or {}) do
        if not conn:getIsLocal() and conn.isReadyForEvents and conn.isConnected then add(g_currentMission:getPlayerByConnection(conn)) end
    end
    if not next(ready) then return end
    for r,seg in pairs(A.alerts) do
        if not r.unread or not seg.fence or seg.fence:getSegmentById(seg.id)~=seg then
            A.alerts[r]=nil
        else
            local farm=g_farmlandManager:getOwnerIdAtWorldPosition((r.ax+r.bx)/2,(r.az+r.bz)/2)
            if ready[farm] then
                if not A.announced[farm] or A.live>=A.announced[farm]+12 then
                    for _,player in ipairs(ready[farm]) do W.tell(player,"ageWarning") end
                    A.announced[farm]=A.live
                end
                r.unread,A.alerts[r]=nil,nil
            end
        end
    end
end
function A.update()
    if not g_server then return end
    A.advance()
    if A.speed==0 or not A.queue[A.cursor] or g_time<A.nextTry then announce() return end
    local budget=8
    local last=#A.queue
    while A.cursor<=last and budget>0 do
        local job=A.queue[A.cursor]
        A.cursor=A.cursor+1
        local k,p,seg=job.k,job.parent,job.seg
        local records=A.records[seg]
        local current,why=W.parent(k,false)
        budget=budget-1
        if why=="wait" or current==p and (W.fenceBusy(p) or seg.parentBackup or seg.pendingUpdateTimer or W.impacts.waiting(seg)) then
            A.queue[#A.queue+1]=job
        elseif current==p and records and p:getFence():getSegmentById(seg.id)==seg
            and seg.needsSaving~=false and p:getFence():getAllowSegmentDeletion() and seg:getCanBeDeleted() then
            local changes={}
            if due(k,seg,records,changes) then
                W.changeBays(p,k,seg,changes)
                -- A failed transaction keeps the old appearance and history.
                -- Retry on a new period, never burn through IDs every frame.
                budget=budget-#records
            end
        end
    end
    if A.cursor>last then
        announce()
        local retries={}
        for i=A.cursor,#A.queue do retries[#retries+1]=A.queue[i] end
        A.queue,A.cursor,A.nextTry=retries,1,g_time+1100
    end
end

-- Extra optional data inside the existing format-2 survey file. The game
-- still saves the actual structures. The old peg and gap layouts are intact.
local root="survey.ageing"
function A.save(xml)
    A.advance()
    xml:setInt(root.."#format",1)
    xml:setInt(root.."#speed",A.speed)
    local count=0
    visit(function(k,_,seg,rows)
        if seg.needsSaving==false then return end
        for i,r in ipairs(rows) do
            local slot=string.format("%s.bay(%d)",root,count)
            xml:setInt(slot.."#material",k)
            xml:setString(slot.."#stage",seg:getId())
            for _,v in ipairs({"ax","az","bx","bz"}) do xml:setFloat(slot.."#"..v,r[v]) end
            xml:setInt(slot.."#life",r.life)
            xml:setInt(slot.."#age",math.min(120000,A.total-r.born))
            xml:setInt(slot.."#warning",math.min(12,A.live-r.entered))
            if r.unread then xml:setBool(slot.."#alert",true) end
            if r.used then xml:setBool(slot.."#braced",true) end
            W.impacts.save(xml,slot,seg,i)
            if r.untilAge then xml:setInt(slot.."#braceLeft",math.max(0,r.untilAge-A.total)) end
            count=count+1
        end
    end)
end
function A.restore(xml)
    A.last=A.month()
    if xml and xml:getInt(root.."#format")==1 then
        local speed=xml:getInt(root.."#speed",3)
        if speeds[speed] then A.speed=speed end
        for _,slot in xml:iterator(root..".bay") do
            local k=xml:getInt(slot.."#material",0)
            local id=xml:getString(slot.."#stage")
            local life=xml:getInt(slot.."#life",0)
            local age=xml:getInt(slot.."#age",-1)
            local elapsed=xml:getInt(slot.."#warning",-1)
            local left=xml:getInt(slot.."#braceLeft",24)
            local r={}
            for _,v in ipairs({"ax","az","bx","bz"}) do r[v]=xml:getFloat(slot.."#"..v) end
            if A.rank(k,id) and life>=limits[k][1] and life<=limits[k][2]
                and age>=0 and age<=120000 and elapsed>=0 and elapsed<=12 and left>=0 and left<=24
                and W.finite(r.ax) and W.finite(r.az) and W.finite(r.bx) and W.finite(r.bz) then
                r.life,r.born,r.entered=life,-age,-elapsed
                r.impact=W.impacts.read(xml,slot)
                r.unread=xml:getBool(slot.."#alert",false)
                r.used=k==1 and (id=="PATCHED" or xml:getBool(slot.."#braced",false))
                if id=="PATCHED" then r.untilAge=left end
                A.pending[k]=A.pending[k] or {}
                put(A.pending[k],id,r)
            end
        end
    end
    visit(function() end)
    schedule()
end
