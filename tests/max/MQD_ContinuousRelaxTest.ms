/* Load only into an empty MQD test host. Call setup(), runs and history checks
   separately, from the main thread. No pointer events or scene resets. */
global MQDFlowTest
struct MQDFlowTestState (
    nodes=#(), board, surface, axes, before, after, ideal, pinned, undoBase, nextUndo,
    checks=0, failures=#(), rows=#(), startPx, lastPx, stepPx, planeSize,
    fn check label condition = (
        checks+=1
        if not condition do append failures label
        condition
    ),
    fn result = #(checks,failures.count,failures),
    fn snapshot = (for i=1 to polyop.getNumVerts board.baseObject collect polyop.getVert board.baseObject i),
    fn maxDelta a b indices:undefined = (
        local high=0.
        if a.count!=b.count do return 1.e8
        for i=1 to a.count where indices==undefined or indices[i] do high=amax high (distance a[i] b[i])
        high
    ),
    fn screen p = (
        gw.setTransform (matrix3 1)
        local sp=gw.wTransPoint p
        [sp.x,sp.y]
    ),
    fn safe = (
        if PBTrackGetToolActive() or theHold.Holding() or theHold.IsSuspended() or maxFileName!="" do throw "Idle unsaved test host required"
        for n in objects where (findItem nodes n)==0 do throw "Unrelated scene object, stopping"
        if objects.count!=nodes.count do throw "Fixture changed"
        true
    ),
    fn setup res:24 kind:#plain offset:0.0 targetRes:2 = (
        safe()
        if nodes.count==0 and ((theHold.getUndoNames()).count!=0 or (theHold.getRedoNames()).count!=0) do throw "Nonempty Undo history"
        if (theHold.getRedoNames()).count!=0 do throw "Redo pending"
        local inv=inverse (viewport.getTM())
        axes=matrix3 (normalize inv.row1) (normalize inv.row2) (normalize inv.row3) [0,0,0]
        local unit=100. / (distance (screen [0,0,0]) (screen (axes.row1*100.)))
        planeSize=unit*216.
        stepPx=216./res

        undo off (
            for n in nodes do n.isHidden=true
            surface=plane name:(uniqueName "MQD_Flow_Surface_") width:(planeSize*1.13) length:(planeSize*1.13) lengthsegs:targetRes widthsegs:targetRes
            surface.transform=axes
            surface.wirecolor=color 105 105 105
            append nodes surface
            board=plane name:(uniqueName "MQD_Flow_Grid_") width:planeSize length:planeSize lengthsegs:res widthsegs:res
            convertToPoly board
            board.transform=axes
            board.wirecolor=color 75 165 226
            append nodes board
            local b=board.baseObject
            pinned=polyOp.getVertsUsingEdge b (polyOp.getOpenEdges b)
            ideal=snapshot()
            local spacing=planeSize/res
            local pp=for i=1 to ideal.count collect (
                local p=ideal[i]
                local x=p.x/spacing
                local y=p.y/spacing
                local jitter=if pinned[i] then [0,0,0] else spacing*[0.25*(sin (81*x+38*y+32))+0.28*(sin (32*y+12)),0.21*(cos (24*x-87*y))+0.23*(sin (31*x)),0]
                p+jitter+[0,0,offset]
            )
            polyop.setVert b #{1..pp.count} pp
            if kind==#TurboSmooth do addModifier board (TurboSmooth iterations:1)
            if kind==#OpenSubdiv do addModifier board (OpenSubdiv iterations:1)
            update board
        )
        startPx=(screen [0,0,0])
        lastPx=startPx+[72,0]
        startPx-=[72,0]
        before=snapshot()
        undoBase=theHold.getUndoNames()
        local warm=MQDNativeV16SurfaceHit surface startPx.x startPx.y offset
        #(board.name,before.count,pinned.numberSet,startPx,lastPx,stepPx,planeSize,warm,undoBase)
    ),
    fn rough sample = (
        local v=0.
        local n=0
        local b=board.baseObject
        for i=1 to sample.count where (abs ideal[i].x < planeSize*0.26 and abs ideal[i].y < planeSize*0.085) do (
            local edges=polyop.getEdgesUsingVert b #{i}
            local nbrs=(polyop.getVertsUsingEdge b edges)-#{i}
            local average=[0,0,0]
            for j in nbrs do average+=sample[j]-sample[i]
            v+=(length (average/nbrs.numberSet))
            n+=1
        )
        if n>0 then v/n else 0.
    ),

    fn sweep legacy:false steps:12 passes:3 r:72.0 strength:1.0 focus:50 offset:0.0 commit:false measure:true = (
        safe()
        if (maxDelta before (snapshot()))>0.000001 do throw "Wrong starting mesh"
        local startFn=if legacy then MQDCompareV20Begin else MQDRelaxBegin
        local stepFn=if legacy then MQDCompareV20Step else MQDRelaxStep
        local stopFn=if legacy then (if commit then MQDCompareV20End else MQDCompareV20Cancel) else (if commit then MQDRelaxEnd else MQDRelaxCancel)
        local notes=#()
        local elapsed=0
        local started=timeStamp()
        if not (startFn board surface r focus strength offset) do throw "begin failed"
        local init=timeStamp()-started
        try (
            for k=1 to passes do (
                local a=if (mod k 2)==1 then startPx else lastPx
                local b=if (mod k 2)==1 then lastPx else startPx
                local beginIndex=if k==1 then 0 else 1
                started=timeStamp()
                for j=beginIndex to steps do (
                    local pt=a+(b-a)*(j as float/steps)
                    stepFn pt.x pt.y
                )
                elapsed+=timeStamp()-started
                if measure do append notes (rough (snapshot()))
            )
            after=snapshot()
        )catch(
            if legacy then MQDCompareV20Cancel() else MQDRelaxCancel()
            throw()
        )
        started=timeStamp()
        local done=stopFn()
        local endMs=timeStamp()-started
        local stats=if legacy then MQDCompareV20Status() else MQDRelaxStatus()
        local delta=maxDelta before after
        local moved=for i=1 to before.count where distance before[i] after[i]>0.00001 collect i
        local report=#(legacy,steps,passes,init,elapsed,endMs,notes,delta,moved.count,stats)
        append rows report

        check "Pinned boundary" ((maxDelta before after indices:pinned)==0)
        check "No leaked Hold" (not theHold.Holding())
        if not commit then (
            check "Cancel returns to start" ((maxDelta before (snapshot()))==0)
            check "No extra Undo" ((theHold.getUndoNames() as string)==(undoBase as string))
        ) else (
            nextUndo=theHold.getUndoNames()
            check "One brush record" (done and nextUndo.count==(undoBase.count+1) and nextUndo[1]=="MQD Relax")
        )
        report
    ),
    fn history redoFlag = (
        safe()
        local entries=if redoFlag then theHold.getRedoNames() else theHold.getUndoNames()
        if entries.count<1 or entries[1]!="MQD Relax" do throw "Wrong history top"
        if (maxDelta (snapshot()) (if redoFlag then before else after))!=0 do throw "Unexpected geometry before history"
        if redoFlag then (max redo) else (max undo)
        check "Exact history round trip" ((maxDelta (snapshot()) (if redoFlag then after else before))==0)
        result()
    )
)
MQDFlowTest=MQDFlowTestState()
