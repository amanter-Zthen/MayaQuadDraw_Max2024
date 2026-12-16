/* In Max 2024, load the current MQD runtime and exit MQD before running this file.
   In an untitled, empty scene, call MQDInteractionTest.run() from the main thread.
   Each polygon is checked inside a separate cancelled hold. Nothing calls undo,
   clears history, resets a scene, sends pointer events or loads an external file.
   Optional allowedNodes is for the isolated test harness with existing fixtures. */
global MQDInteractionTest
global MayaQuadDrawR1
global MayaQuadDrawR3
global MayaQuadDrawR6
global PBo_Pickobject

struct MQDInteractionSnapshot (
    timer,
    fn capture node = (for i=1 to (polyop.getNumVerts node.baseObject) collect polyop.getVert node.baseObject i),
    fn cycles node = (for i=1 to (polyop.getNumFaces node.baseObject) collect ((polyop.getFaceVerts node.baseObject i) as string)),
    fn same a b = (a.count==b.count and (for i=1 to a.count where a[i]!=b[i] collect i).count==0),
    fn elapsed = (timer.Stop(); timer.Elapsed.TotalMilliseconds as float)
)

struct MQDInteractionFixtures (
    made=#(), center, unit, toward, rightAxis, upAxis, screenCenter, target,
    fn toWorld a = (center + (rightAxis*a.x + upAxis*a.y + toward*a.z)*unit),
    fn screen a = (gw.setTransform (matrix3 1);local q=gw.wTransPoint (toWorld a);[q.x,q.y]),
    fn fixture label points polygons = (
        local ob=undefined
        undo off (
            ob=editable_mesh name:(uniqueName ("MQD_SPEED_TMP_"+label+"_"))
            append made ob
            ob.isHidden=true
            convertTo ob Editable_Poly
            for pt in points do polyop.createVert ob (toWorld pt)
            for ids in polygons do polyop.createPolygon ob ids
            update ob
        )
        ob
    ),
    fn start = (
        if made.count>0 do throw "Test objects already present"
        screenCenter=(getViewSize())*0.5
        local ray0=mapScreenToWorldRay screenCenter
        local ray1=mapScreenToWorldRay (screenCenter+[28,0])
        local basis=inverse (viewport.getTM())
        toward=normalize basis.row3;rightAxis=normalize basis.row1;upAxis=normalize (cross toward rightAxis)
        center=ray0.pos + normalize(ray0.dir)*100.
        local d=dot (center-ray1.pos) toward
        unit=distance center (ray1.pos+ray1.dir*(d/(dot ray1.dir toward)))
        target=fixture "Surface" #([-18,-9,0],[18,-9,0],[18,9,0],[-18,9,0]) #(#(1,2,3,4))
        #((screen [0,0,0]),(screen [1,0,0]),unit)
    ),
    fn cleanup = (
        for ob in made where isValidNode ob do (
            if not matchPattern ob.name pattern:"MQD_SPEED_TMP_*" do throw "Foreign node"
        )
        for ob in made where isValidNode ob do delete ob
        made=#()
        true
    )
)

struct MQDInteractionCases (
    b, v, c, r, g, target, n, good=0, failures=#(), notes=#(), ownHold=false, savedPick, startUndo, startRedo,
    fn check label val = (if val then good+=1 else append failures label; val),
    fn makeCurrent ob =
    (
        n=ob
        c.ownerNode=n; c.targetNode=target; r.ownerNode=n; r.targetNode=target
        r.active=true; g.active=true
        r.resetHover #none false
        g.invalidateCaches "Test"
        r.syncSharedState()
        true
    ),
    fn arm p shown =
    (
        if shown do (c.refreshRecognition true false false recordFree:true atPoint:p)
        c.resolveFaceClick p
    ),
    fn reversible p goal cold:false =
    (
        if theHold.Holding() or theHold.IsSuspended() or (theHold.getRedoNames()).count!=0 do throw "Busy history"
        local before=v.capture n
        local cycles=v.cycles n
        local ids=deepcopy g.candidateVerts
        local wasHole=g.candidateIsHole
        if cold do g.invalidateCaches "No free move before button-down"
        theHold.Begin()
        ownHold=theHold.Holding()
        if not ownHold do throw "Test hold not acquired"
        v.timer.Restart()
        local ok=c.directFaceCommit clickPoint:p resolveAtPress:true
        local ms=v.elapsed()
        local after=v.capture n
        local count=polyop.getNumFaces n.baseObject
        local actual=if count==cycles.count+1 then polyop.getFaceVerts n.baseObject count else #()
        theHold.Cancel();ownHold=false
        local clean=(v.same before (v.capture n)) and (v.same cycles (v.cycles n)) and (v.same startUndo (theHold.getUndoNames())) and (v.same startRedo (theHold.getRedoNames()))
        check (goal+" commit") (ok and v.same ids actual)
        check (goal+" coordinates") (v.same before after)
        check (goal+" rollback") clean
        append notes #(goal,wasHole,ids,actual,ms,clean)
        if not clean do throw "Unexpected rollback"
        true
    ),
    fn testPoint label ob p expected shown:false commit:false =
    (
        makeCurrent ob
        local ok=arm p shown
        if not (check (label+" valid") (ok==expected)) do append failures #(label,g.previewStatus,g.lastValidationReason,r.hoverLevel, g.candidateVerts)
        if ok and expected and commit do reversible p label cold:(not shown)
        ok
    ),
    fn closedTest =
    (
        local p=b.screen [0,0,0]
        local quad=#([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0])
        local pts=quad+#([-6,-6,0],[6,-6,0],[6,6,0],[-6,6,0],[2.3,0,0])
        local faces=#(#(5,6,2,1),#(6,7,3,2),#(7,8,4,3),#(8,5,1,4))
        local ring=b.fixture "ring" pts faces
        makeCurrent ring
        r.updateHover p true false false false force:true
        g.refreshVisibleCaches()
        local seed=g.nearestQuadIds p
        local rim=g.enclosedQuad ring p
        append notes #("nearest vs rim",seed,rim)
        check "5th point was nearer" ((findItem seed 9)!=0)
        check "closed rim found" (classOf rim==Array and (rim as bitArray)==#{1..4})
        if testPoint "rim" ring p true shown:true commit:true do check "proper hole flag" (notes[notes.count][2])
        testPoint "off center" ring (b.screen [1.1,0.5,0]) true commit:true
        local edgeP=b.screen [0,-2,0]
        local nearP=edgeP-[0,2]
        makeCurrent ring
        c.refreshRecognition true false false recordFree:true atPoint:p
        local rimIds=deepCopy g.candidateVerts
        check "displayed hole to rim" (c.resolveFaceClick nearP and r.hoverLevel==#boundaryEdge and v.same rimIds g.candidateVerts)
        check "same rim validates" (g.validateCandidateForCommit ring rimIds nearP)[1]
        check "past the edge" (not (c.resolveFaceClick (edgeP+[0,2])) or not (g.validateCandidateForCommit ring rimIds (edgeP+[0,2]))[1])
        testPoint "cold rim" ring nearP true commit:true
        testPoint "corner" ring ((b.screen [-2,-2,0])+[2,-2]) true shown:true commit:true
        testPoint "outside rim" ring (edgeP+[0,2]) false
        makeCurrent ring
        c.refreshRecognition true false false recordFree:true atPoint:p
        r.hoverLevel=#vertex
        r.hoverIndex=9
        check "other vertex" (not (g.validateCandidateForCommit ring rimIds p)[1])
        r.hoverLevel=#boundaryEdge
        r.hoverIndex=(polyOp.getEdgesUsingVert ring.baseObject #{5} as array)[1]
        check "other edge" (not (g.validateCandidateForCommit ring rimIds p)[1])
        local blocked=b.fixture "blocked" (pts+#([1,0.5,0])) faces
        testPoint "interior point" blocked p false
        local crossMesh=b.fixture "cross" (quad+#([0,-4,0],[0,4,0],[7,4,0])) #(#(5,6,7))
        testPoint "cross" crossMesh p false
        local back=b.fixture "back" (quad+#([0,0,-0.3])) #()
        testPoint "back" back p true commit:true
        local triple=b.fixture "tri" #([0,0,0],[2,0,0],[1,2,0],[1,-2,0],[4,2,0],[-2,2,0]) #(#(2,1,4),#(3,2,5),#(1,3,6))
        testPoint "triangle" triple (b.screen [1,0.67,0]) true commit:true
        testPoint "triangle rim" triple ((b.screen [1,0,0])-[0,2]) true shown:true commit:true
        testPoint "triangle outside" triple ((b.screen [1,0,0])+[0,2]) false
        testPoint "loose triangle" (b.fixture "ltriangle" #([-2,-2,0],[2,-2,0],[0,2,0]) #()) p false
        local pair=b.fixture "pair" (quad+#([5,-2,0],[9,-2,0],[9,2,0],[5,2,0])) #()
        makeCurrent pair
        c.refreshRecognition true false false recordFree:true atPoint:p
        local displayed=deepcopy g.candidateVerts
        local distant=b.screen [7,0,0]
        local ready=c.resolveFaceClick distant
        check "refuse changed cursor" (not ready or (not (g.validateCandidateForCommit n displayed distant)[1] and v.same displayed g.candidateVerts))
        check "stable mouse down" ((c.resolveFaceClick p) and (g.validateCandidateForCommit n displayed p)[1])
        local initial=polyop.getVert pair.baseObject 1
        undo off (polyop.setVert pair.baseObject 1 (initial+b.toward*b.unit); update pair)
        check "changed point" (not (g.validateCandidateForCommit pair displayed p)[1])
        undo off (polyop.setVert pair.baseObject 1 initial; update pair)
        local oldTime=g.candidateTime
        g.candidateTime=oldTime+1t
        check "changed time" (not (g.validateCandidateForCommit pair displayed p)[1])
        g.candidateTime=oldTime
        local oldView=g.candidateViewTM
        g.candidateViewTM=oldView*(transMatrix [1,0,0])
        check "changed view" (not (g.validateCandidateForCommit pair displayed p)[1])
        g.candidateViewTM=oldView
        r.targetNode=ring
        check "changed target" (not (g.validateCandidateForCommit pair displayed p)[1])
        r.targetNode=target
        check "no replacement" (not (g.validateCandidateForCommit pair displayed distant strictNativeNext:true)[1] and v.same displayed g.candidateVerts)
        local edgeCut=b.fixture "diagonal" (quad+#([3,0,0])) #(#(1,3,5))
        check "diagonal" (not (g.validateCandidateIds edgeCut #(1,2,3,4))[1])
        testPoint "occupied" (b.fixture "existing" quad #(#(1,2,3,4))) p false
        testPoint "cold outline" (b.fixture "outside" quad #()) (b.screen [2.35,0,0]) false
        true
    ),
    fn run allowedNodes:#() =
    (
        if maxFileName!="" or objects.count!=allowedNodes.count or (theHold.getRedoNames()).count!=0 or theHold.RestoreOrRedoing() do throw "Use an untitled isolated test scene"
        for ob in objects where (findItem allowedNodes ob)==0 do throw "Unexpected object"
        c=MayaQuadDrawR6; r=MayaQuadDrawR1; g=MayaQuadDrawR3
        v=MQDInteractionSnapshot timer:(dotNetObject "System.Diagnostics.Stopwatch")
        b=MQDInteractionFixtures()
        if c.active or c.exitInProgress or c.historyPending or c.contextPending or r.active or g.active or PBTrackGetToolActive() or theHold.Holding() or theHold.IsSuspended() or b.made.count>0 do throw "Idle only"
        good=0; failures=#();notes=#()
        savedPick=PBo_Pickobject; startUndo=theHold.getUndoNames();startRedo=theHold.getRedoNames()
        local err=undefined
        try (
            undo off (b.start();target=b.target;PBo_Pickobject=target)
            local p=b.screen [0,0,0]
            local quad=undefined
            undo off (quad=b.fixture "dots" #([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0]) #())
            testPoint "no freeMove" quad p true commit:true
            testPoint "prelit" quad p true shown:true commit:true
            closedTest()
        ) catch (err=getCurrentException())
        if ownHold and theHold.Holding() do (theHold.Cancel();ownHold=false)
        undo off (
            PBo_Pickobject=savedPick
            g.onToolStop refresh:false
            r.onToolStop refresh:false
            c.ownerNode=undefined;c.targetNode=undefined
            b.cleanup()
        )
        local retained=objects.count==allowedNodes.count
        for ob in objects where (findItem allowedNodes ob)==0 do retained=false
        check "fixture cleanup" retained
        check "restore surface" (PBo_Pickobject==savedPick)
        check "history" (not theHold.Holding() and v.same startUndo (theHold.getUndoNames()) and v.same startRedo (theHold.getRedoNames()))
        if err!=undefined do append failures err
        #(good,failures.count,failures,notes)
    )
)
MQDInteractionTest=MQDInteractionCases()
