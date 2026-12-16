/* Max 2024. Load MQD_InteractionQueryTest.ms and this file after the
   MQD runtime. Exit MQD and use an empty untitled perspective test scene
   in shaded mode. Run MQDFrameTest.run() from the MAXScript listener.
   Samples the current DIB before any control redraw. No image is written.
   Use allowedNodes only with the isolated harness that restores selection. */
global MQDFrameTest
global MQDInteractionFixtures
global MayaQuadDrawR6
global MayaQuadDrawR3
global MayaQuadDrawR1
global PBo_Pickobject
struct MQDFrameTestState (
    frames=0,
    fn onFrame = (frames+=1),
    fn sampleView =
    (
        local bm=gw.getViewportDib gammaCorrect:false
        local vals=#()
        try (
            -- Sample in the interior of the hole, away from the cursor.
            for offset in #([0.27,0.08],[-0.22,-0.09],[-0.08,0.26],[0.12,-0.20]) do (
                local pt=[bm.width,bm.height]*0.5 + offset*(56.0*bm.width/(getViewSize()).x)
                local rgb=(getPixels bm pt 1)[1]
                append vals [rgb.r,rgb.g,rgb.b]
            )
        ) catch (close bm; throw())
        close bm
        vals
    ),
    fn diff a b =
    (
        local d=0.0
        for i=1 to a.count do d=amax d (distance a[i] b[i])
        d
    ),
    fn checkFixture b kind =
    (
        local c=MayaQuadDrawR6
        local g=MayaQuadDrawR3
        local r=MayaQuadDrawR1
        if c.active or PBTrackGetToolActive() or theHold.Holding() or theHold.IsSuspended() or (theHold.getRedoNames()).count!=0 or b.made.count!=0 do throw "Test needs idle host"
        local timer=dotNetObject "System.Diagnostics.Stopwatch"
        local err=undefined; local ownHold=false; local rows=#()
        local n=undefined; local p=undefined; local surface=undefined
        local savedPick=PBo_Pickobject
        local registered=false
        local quad=#([-2,-2,0],[2,-2,0],[2,2,0],[-2,2,0])
        local pts=quad
        local polys=#()
        if kind==#ring do (
            pts=quad+#([-5,-5,0],[5,-5,0],[5,5,0],[-5,5,0])
            polys=#(#(5,6,2,1),#(6,7,3,2),#(7,8,4,3),#(8,5,1,4))
        )
        if kind==#tri do (
            pts=#([-2,-2,0],[2,-2,0],[0,2,0],[0,-4,0],[4,1,0],[-4,1,0])
            polys=#(#(2,1,4),#(3,2,5),#(1,3,6))
        )
        try (
            undo off (
                b.start()
                local ray0=mapScreenToWorldRay ((getViewSize())*0.5)
                b.center=ray0.pos + normalize(ray0.dir)*20.0
                b.unit*=0.2
                surface=b.fixture "FrameTarget" #([-6,-6,0],[6,-6,0],[6,6,0],[-6,6,0]) #(#(1,2,3,4))
                n=b.fixture "FrameMesh" pts polys
                n.wirecolor=(color 235 54 105)
                n.isHidden=false
                select n
                modPanel.setCurrentObject n.baseObject node:n
                subObjectLevel=0
                PBo_Pickobject=surface
                p=b.screen [0,0,0]
            )
            if not MayaQuadDrawR6_Start() or not c.hasSessionContext() or c.ownerNode!=n do throw "Fixture session unavailable"
            registerRedrawViewsCallback onFrame
            registered=true
            local edges=polyop.getNumEdges n.baseObject
            for shown in #(true,false) do (
                r.resetHover #none false
                g.invalidateCaches "Fixture"
                if shown do (
                    c.refreshRecognition true false false recordFree:true atPoint:p
                    if not g.candidateValid do throw ("Invalid test preview "+g.previewStatus)
                )
                completeRedraw()
                local before=sampleView()
                local frame0=frames
                theHold.Begin()
                ownHold=theHold.Holding()
                if not ownHold do throw "Could not start temporary undo"
                timer.Restart()
                local ok=c.directFaceCommit clickPoint:p resolveAtPress:true
                timer.Stop()
                local ms=timer.Elapsed.TotalMilliseconds as float
                local draws=frames-frame0
                local after=sampleView()
                local stable=draws==frames-frame0
                local count=polyop.getNumFaces n.baseObject
                local delta=(polyop.getNumEdges n.baseObject)-edges
                -- Only now request the reference frame.
                completeRedraw()
                local full=sampleView()
                theHold.Cancel();ownHold=false
                local clean=polyop.getNumFaces n.baseObject==polys.count and polyop.getNumVerts n.baseObject==pts.count and (polyop.getNumEdges n.baseObject)==edges
                local changed=diff before full
                local mismatch=diff after full
                local pass=ok and clean and count==polys.count+1 and delta==(if kind==#dots then 4 else 0) and draws==1 and stable and changed>2.0 and mismatch<=1.0
                append rows #(kind,shown,pass,count,delta,draws,stable,changed,mismatch,ms,clean)
                if not clean or not ok do throw "Unexpected fixture state"
            )
        ) catch (err=getCurrentException())
        if ownHold and theHold.Holding() do theHold.Cancel()
        if registered do unregisterRedrawViewsCallback onFrame
        if c.active and c.ownerNode==n do MayaQuadDrawR6_Stop()
        undo off (
            PBo_Pickobject=savedPick
            b.cleanup()
        )
        if err!=undefined do throw err
        rows
    ),
    fn run allowedNodes:#() =
    (
        if maxFileName!="" or viewport.getType()!=#view_persp_user or isSceneRedrawDisabled() or objects.count!=allowedNodes.count do throw "Isolated perspective test required"
        for ob in objects where (findItem allowedNodes ob)==0 do throw "Unexpected scene object"
        local before=(theHold.getUndoNames()) as string
        local rows=#()
        for kind in #(#dots,#ring,#tri) do join rows (checkFixture (MQDInteractionFixtures()) kind)
        local failures=for row in rows where not row[3] collect row
        if (theHold.getUndoNames() as string)!=before or objects.count!=allowedNodes.count or theHold.Holding() do throw "Fixture cleanup failed"
        #(rows.count,failures.count,rows)
    )
)
MQDFrameTest=MQDFrameTestState()
