-- From the mod root, run with Lua 5.1+. No map or save is opened.
local function noop() end
g_time,g_server,g_currentMission=0,{},{}
g_messageCenter={subscribe=noop,unsubscribeAll=noop}
MessageType={}
FSBaseMission,FSCareerMissionInfo,Utils={},{},{appendedFunction=noop}
addModEventListener,Class,InitEventClass=noop,noop,noop
entityExists=function(node) return node>0 end
for _,name in ipairs({"LinePlan","Ageing","Impacts","PastureBoundary","Inspection","SurveySave"}) do
    dofile("scripts/"..name..".lua")
end
local W=WelshFencing
W.freeMarkers=noop
W:loadMap()
local query=g_currentMission.derwenWelshBoundary.damaged
local polygon={{x=0,z=0},{x=4,z=0},{x=4,z=3},{x=0,z=3},{x=0,z=2}}
assert(query(polygon)==nil)
W.ready=true
local parts={{},{}}
local waiting
function W.parent(k,create)
    assert(create==false)
    if waiting==k then return nil,"wait" end
    return {getFence=function() return {getSegments=function() return parts[k] end} end}
end
local function segment(k,id,panels)
    local first,last=panels[1],panels[#panels]
    local s={template=id,root=1}
    function s:getId() return self.template end
    function s:getStartPos() return first[1],11,first[2] end
    function s:getEndPos() return last[3],12,last[4] end
    function s:iteratorPanels() return ipairs(panels) end
    function s:getSegmentPartStartEnd(p) return p[1],11,p[2],p[3],12,p[4],p==first,p==last end
    table.insert(parts[k],s)
    return s
end
local timber=segment(1,"BROKEN",{{0,0,2,0},{2,0,4,0},{4,0,6,0}})
local wall=segment(2,"BREACHED",{{0,3,0,0}})
segment(2,"FIELD_GATE",{{4,0,4,3}})
segment(1,"STEP_STILE",{{0,3,2,3}})
segment(1,"BROKEN",{{2,-1,2,1}})      -- centre touches edge but line crosses it
segment(2,"BREACHED",{{0,.1,3,.1}})   -- adjacent parallel
segment(2,"BREACHED",{{2,3,5,3}})     -- only partially covered
segment(2,"BREACHED",{{4,3,4,0}}).notYetFinalized=true
segment(2,"BREACHED",{{4,3,4,0}}).needsSaving=false
segment(2,"BREACHED",{{4,3,4,0}}).parentBackup=1
segment(2,"BREACHED",{{4,3,4,0}}).pendingUpdateTimer={}
local results=query(polygon)
assert(#results==3)
assert(results[1].x==1 and results[2].x==3 and results[2].z==0)
assert(results[1].stage=="BROKEN" and results[1].material=="timber" and results[1].risk==.6)
assert(results[3].x==0 and results[3].z==1.5 and results[3].material=="stone" and results[3].risk==.6)
-- Collision held on panel one while the rest of the stroke still stands.
timber.template="FAILING"
timber.fence={parentObject={}}
W.impacts.resume(1,timber,1,10,{impact={force=1},ax=0,az=0,bx=2,bz=0})
assert(W.impacts.waiting(timber) and W.impacts.waiting(timber,1) and not W.impacts.waiting(timber,2))
assert(#query(polygon)==2 and query(polygon)[1].x==3)
W.impacts.stop()
wall.template="SEGMENT"
for code,chance in pairs({SEGMENT=0,WEATHERED=0,PATCHED=.01,FAILING=.10,BROKEN=.60}) do
    timber.template=code
    local rows=query(polygon)
    assert(chance==0 and #rows==0 or #rows==2 and rows[1].risk==chance and rows[2].risk==chance)
end
timber.template="SEGMENT"
for code,chance in pairs({SEGMENT=0,WEATHERED=0,DIPPED=.03,BROKEN=.10,CRUMBLING=.25,BREACHED=.60}) do
    wall.template=code
    local rows=query(polygon)
    assert(chance==0 and #rows==0 or #rows==1 and rows[1].risk==chance)
end
waiting=2
assert(query(polygon)==nil)
waiting=nil
assert(query({})==nil and query({{}, {}, {}})==nil)
g_server=nil
assert(query(polygon)==nil)
g_server={}

-- Deliberate inspection only. Simulate a client with an existing server report.
InputAction={ACTIVATE_HANDTOOL=1}
local farm,reads,text=7,0
g_currentMission.getFarmId=function() return farm end
g_currentMission.showBlinkingWarning=function(_,msg) text=msg end
g_currentMission.derwenPastureRecovery={inspect=function(id,x,z)
    reads=reads+1
    assert(x==1 and z==0)
    if id==7 then return "Tracks" end
end}
local hit={k=1,id="BROKEN",ax=0,az=0,bx=2,bz=0,ay=0,by=0}
W.height=function() return 0 end
W.pickPiece=function() return hit end
W.sameSpan=function() return true end
W.t=function(key) return key end
local ctx={hit=hit,readAt=500,report={percent=0,age=16,left=-2,cost=1}}
W.lookAtBay(ctx,true)
W.inspectionLabels(ctx,noop)
assert(reads==0 and text==nil)
local function detail() W.inspectionInput(ctx,InputAction.ACTIVATE_HANDTOOL) end
detail()
assert(reads==1 and text:find("Tracks"))
farm=8
detail()
assert(reads==2 and not text:find("Tracks"))
farm=0
detail()
assert(reads==2 and not text:find("Tracks"))
g_currentMission.derwenPastureRecovery=nil
farm=7
detail()
assert(reads==2 and not text:find("Tracks"))
W:deleteMap()
assert(not g_currentMission.derwenWelshBoundary and query(polygon)==nil)
print("Pasture boundary and inspection checks passed")
