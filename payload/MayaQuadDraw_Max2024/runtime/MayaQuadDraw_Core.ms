/*
Maya Quad Draw 1.2 for 3ds Max 2024.

    V16 owns the PBStartTrack channel, preserves the V15 input ABI, and adds
    Maya-style target-surface visibility filtering for hover and possible faces.
    A confirmed component can move on the first delta. A Shift stroke in
    the mesh interior starts at one logical pixel. Other drags use six.
    - Surface-blank click: native PolyBPolyDrawBuild creates one point.
    - Vertex drag: real mouseMove/mousePoint events are forwarded to native Move.
    - Shift + surface-blank click: ordered node-local EPoly creation with Undo.
    - Shift + boundary-edge drag: real mouseMove/mousePoint events are forwarded
      to Autodesk PolyBPolyDrawBorder.
    - Ctrl + Shift + boundary-edge drag: native Border extends the complete
      open boundary loop and creates a ring of new faces.
    - Ctrl + click over a connected quad strip: Autodesk Swift Loop previews
      and inserts one edge loop without leaving the unified tracker.
    - Ctrl + Alt + click vertex/edge/face: context delete with isolated-vertex
      cleanup. Vertex deletion also deletes every incident face.
    - Shift-hover inside a closed three-edge boundary hole: purple triangle
      preview; Shift-click fills it through the same guarded native face entry.
    - Three loose dots never form a triangle candidate.
    - Shift + rim click: recheck the indicated cycle before a fill.
    - Shift + surface-blank drag: blocked (not a click, not an edge drag).
    - Vertex release near another visible vertex: weld the dragged vertex to it.
    - Edge drag: call native Drag with its Shift behavior internally.
    - Face drag: call native Drag with its Ctrl behavior internally.
    - Preview and commit share one Maya-style topology gate, preventing folded,
      overlapping, crossing, diagonal-spanning and non-manifold candidates.
    - Shift-drag inside the control cage runs continuous surface-constrained
      Relax. The V16 input bridge owns both sampling and the target index.
*/

global MayaQuadDrawR1
global MayaQuadDrawR3
global MayaQuadDrawR6
global MayaQuadDrawR6_DrawCallback
global MayaQuadDrawR6_BuildDelegate
global MayaQuadDrawR6_MoveDelegate
global MayaQuadDrawR6_BorderDelegate
global MayaQuadDrawR6_OptimizerDelegate
global MayaQuadDrawR6_Start
global MayaQuadDrawR6_Stop
global PolyToolsUI
global PBo_Pickobject
global PolyToolsModeling
global PolyBPolyDrawBuild
global PolyBPolyDrawMove
global PolyBPolyDrawBorder
global PolyBPolyDrawSwiftLoop
global MayaQuadDrawUIState
global MayaQuadDrawUIFloater
global MayaQuadDrawUIRollout
global MayaQuadDrawUI_Open
global MayaQuadDrawUI_Close
global MayaQuadDrawUI_IsOpen
global MayaQuadDrawUI_Toggle
global MayaQuadDrawUIPosition
global MayaQuadDrawUI_ReadPosition
global MayaQuadDrawUI_SavePosition
global MayaQuadDrawRootPath
global MayaQuadDrawInstalledRuntimeVersion

MayaQuadDrawInstalledRuntimeVersion = "1.2.0-max2024"

try (if MayaQuadDrawR6 != undefined and MayaQuadDrawR6.active do MayaQuadDrawR6.stopManual()) catch()

try (unregisterRedrawViewsCallback MayaQuadDrawR6_DrawCallback) catch()

fileIn (MayaQuadDrawRootPath + "runtime\\MayaQuadDraw_CandidatePreview.ms")

struct MayaQuadDrawUIStateStruct
(
    relaxRadius = 72.0,
    relaxFocus = 50.0,
    relaxStrength = 1.0,
    weldDistance = 10.0,
    suppressEvents = false,

    fn nativeWeldDistance =
    (
        try (PolyToolsUI.PDDistance as float) catch (weldDistance)
    ),

    fn writeNativeWeldDistance value =
    (
        weldDistance = value
        local wroteValue = false
        try
        (
            PolyToolsUI.PDDistance = value
            PolyToolsUI.PolyDrawSettings()
            wroteValue = true
        )
        catch()
        wroteValue
    ),

    fn syncWeldFromNative spinnerControl:undefined =
    (
        if suppressEvents then false
        else
        (
            local nativeValue = nativeWeldDistance()
            if abs (nativeValue-weldDistance) > 0.0001 do
            (
                suppressEvents = true
                weldDistance = nativeValue
                if spinnerControl != undefined do spinnerControl.value = weldDistance
                suppressEvents = false
            )
            true
        )
    )
)

try
(
    if MayaQuadDrawUIFloater != undefined do
    (
        try (if MayaQuadDrawUIFloater.dialogBar do cui.UnRegisterDialogBar MayaQuadDrawUIFloater) catch()
        try (closeRolloutFloater MayaQuadDrawUIFloater) catch()
    )
)
catch()
MayaQuadDrawUIFloater = undefined
MayaQuadDrawUIState = MayaQuadDrawUIStateStruct()

fn MayaQuadDrawUI_ReadPosition =
(
    -- Only UI coordinates are stored here; no scene state or executable text.
    local positionValue = [32,160]
    local settingsPath = (getDir #plugcfg) + "\\MayaQuadDraw_Max2024_UI.ini"
    try
    (
        local xText = getINISetting settingsPath "Window" "X"
        local yText = getINISetting settingsPath "Window" "Y"
        if xText != "" and yText != "" do positionValue = [xText as integer,yText as integer]
    )
    catch()
    positionValue
)

fn MayaQuadDrawUI_SavePosition =
(
    if MayaQuadDrawUIPosition == undefined then false
    else
    (
        local settingsPath = (getDir #plugcfg) + "\\MayaQuadDraw_Max2024_UI.ini"
        try
        (
            setINISetting settingsPath "Window" "X" ((MayaQuadDrawUIPosition.x as integer) as string)
            setINISetting settingsPath "Window" "Y" ((MayaQuadDrawUIPosition.y as integer) as string)
            true
        )
        catch (false)
    )
)

fn MayaQuadDrawUI_IsOpen =
(
    try (MayaQuadDrawUIFloater != undefined and MayaQuadDrawUIFloater.open) catch (false)
)

if MayaQuadDrawUIPosition == undefined do MayaQuadDrawUIPosition = MayaQuadDrawUI_ReadPosition()

rollout MayaQuadDrawUIRollout "参数" width:196 height:118
(
    spinner radiusSpinner "半径 (px):" range:[1.0,500.0,72.0] type:#float scale:0.5 fieldWidth:70 pos:[10,8]
    spinner focusSpinner "松弛焦距:" range:[0,100,50] type:#integer scale:1 fieldWidth:70 pos:[10,35]
    spinner strengthSpinner "松弛强度:" range:[0.0,1.0,1.0] type:#float scale:0.01 fieldWidth:70 pos:[10,62]
    spinner weldSpinner "自动焊接:" range:[0.1,1000.0,10.0] type:#float scale:0.1 fieldWidth:70 pos:[10,89]
    timer nativeSyncTimer interval:350 active:false

    on MayaQuadDrawUIRollout open do
    (
        MayaQuadDrawUIState.suppressEvents = true
        MayaQuadDrawUIState.weldDistance = MayaQuadDrawUIState.nativeWeldDistance()
        radiusSpinner.value = MayaQuadDrawUIState.relaxRadius
        focusSpinner.value = MayaQuadDrawUIState.relaxFocus
        strengthSpinner.value = MayaQuadDrawUIState.relaxStrength
        weldSpinner.value = MayaQuadDrawUIState.weldDistance
        MayaQuadDrawUIState.suppressEvents = false
        nativeSyncTimer.active = true
    )

    on radiusSpinner changed value do if not MayaQuadDrawUIState.suppressEvents do MayaQuadDrawUIState.relaxRadius = value
    on focusSpinner changed value do if not MayaQuadDrawUIState.suppressEvents do MayaQuadDrawUIState.relaxFocus = value
    on strengthSpinner changed value do if not MayaQuadDrawUIState.suppressEvents do MayaQuadDrawUIState.relaxStrength = value
    on weldSpinner changed value do if not MayaQuadDrawUIState.suppressEvents do MayaQuadDrawUIState.writeNativeWeldDistance value
    on nativeSyncTimer tick do MayaQuadDrawUIState.syncWeldFromNative spinnerControl:weldSpinner
    on MayaQuadDrawUIRollout moved positionValue do MayaQuadDrawUIPosition = positionValue
    on MayaQuadDrawUIRollout close do
    (
        nativeSyncTimer.active = false
        MayaQuadDrawUI_SavePosition()
        MayaQuadDrawUIFloater = undefined
    )
)

fn MayaQuadDrawUI_Close =
(
    if MayaQuadDrawUI_IsOpen() do try (MayaQuadDrawUIPosition = MayaQuadDrawUIFloater.pos) catch()
    MayaQuadDrawUI_SavePosition()
    try (if MayaQuadDrawUIFloater != undefined and MayaQuadDrawUIFloater.dialogBar do cui.UnRegisterDialogBar MayaQuadDrawUIFloater) catch()
    try (if MayaQuadDrawUIFloater != undefined do closeRolloutFloater MayaQuadDrawUIFloater) catch()
    MayaQuadDrawUIFloater = undefined
    true
)

fn MayaQuadDrawUI_Open =
(
    if not MayaQuadDrawUI_IsOpen() then
    (
        local windowPos = MayaQuadDrawUIPosition
        -- Explicit x/y matches the Max 2024 host probe (older docs reverse
        -- these positional argument labels). Max also brings
        -- off-screen floaters back into view after monitor-layout changes.
        MayaQuadDrawUIFloater = newRolloutFloater "MQD 参数设置" 202 148 (windowPos.x as integer) (windowPos.y as integer)
        addRollout MayaQuadDrawUIRollout MayaQuadDrawUIFloater
        MayaQuadDrawUIPosition = MayaQuadDrawUIFloater.pos
    )
    true
)

fn MayaQuadDrawUI_Toggle =
(
    if MayaQuadDrawUI_IsOpen() then MayaQuadDrawUI_Close() else MayaQuadDrawUI_Open()
)

struct MayaQuadDrawR6State
(
    active = false,
    ownerNode = undefined,
    targetNode = undefined,
    borderGestureActive = false,
    borderLoopGesture = false,
    borderStartEdge = 0,
    borderMoveEvents = 0,
    borderBeforeVerts = 0,
    borderBeforeEdges = 0,
    borderBeforeFaces = 0,
    relaxGestureActive = false,
    relaxReleasePending = false,
    relaxLastPoint = undefined,
    relaxHoverPoint = undefined,
    relaxRing = (for i=0 to 47 collect [cos(i*7.5),sin(i*7.5),0]),
    relaxMoveEvents = 0,
    relaxChangedSteps = 0,
    relaxStrokeCommits = 0,
    lastRelaxReport = "",
    moveGestureActive = false,
    moveStartVertex = 0,
    lastMoveTimings = #(),
    moveBeginMs = 0,
    movePeakMs = 0,
    moveStartLevel = #none,
    moveStartIndex = 0,
    moveAffectedVerts = #{},
    moveMoveEvents = 0,
    moveBeforeVerts = 0,
    moveBeforeEdges = 0,
    moveBeforeFaces = 0,
    moveStartPosition = [0,0,0],
    autoWeld = true,
    weldDistance = 10.0,
    distanceType = 1,
    autoWeldCommits = 0,
    lastWeldTarget = 0,
    lastWeldUndoTrace = #(),
    pointCommits = 0,
    moveCommits = 0,
    edgeMoveCommits = 0,
    faceMoveCommits = 0,
    recoveredPointClicks = 0,
    recoveredFaceClicks = 0,
    directFaceCommits = 0,
    triangleFillCommits = 0,
    borderCommits = 0,
    loopExtensionCommits = 0,
    swiftLoopCommits = 0,
    swiftLoopSessionArmed = false,
    swiftLoopPreviewActive = false,
    swiftLoopHandoffs = 0,
    vertexDeleteCommits = 0,
    edgeDeleteCommits = 0,
    faceDeleteCommits = 0,
    lastInputView = 0,
    lastFreeHoverLevel = #none,
    lastFreeHoverIndex = 0,
    lastFreePoint = [0,0],
    lastFreeTick = 0,
    statusText = "Not started",
    trackerExpected = false,
    exitInProgress = false,
    lastExitSucceeded = true,
    lastExitErrors = #(),
    lastExitReason = "",
    sessionToken = 0,
    sessionBaseObject = undefined,
    historyPending = false,
    contextPending = false,
    historyRefreshCount = 0,
    contextCheckCount = 0,
    launchStateCaptured = false,
    savedSelection = #(),
    savedCommandPanelMode = undefined,
    savedSubObjectLevel = undefined,
    savedStackObject = undefined,
    savedShowEndResult = undefined,
    savedOwnerVertexTicks = undefined,
    savedPDDrawtype = undefined,
    savedPDAutoWeld = undefined,
    savedPickObject = undefined,
    savedPDTool = 0,
    drawingLevel = 1,
    pluginPath = MayaQuadDrawRootPath + "plugins\\MayaQuadDrawNativeBridge_v16.dlx",
    logPath = MayaQuadDrawRootPath + "logs\\MayaQuadDraw.log",

    -- MAXScript binds struct functions in declaration order. These members
    -- are called by earlier handlers and must be visible when those compile.
    fn abortSession eventValue shiftValue ctrlValue altValue = false,
    fn finishRelaxGesture cancelValue reasonText = false,
    fn physicalShiftDown = false,
    fn previewShiftAt p = false,
    fn stopManual = false,
    fn completeExit reasonText endNativeTrack:true restoreContext:true = false,

    -- Diagnostics in memory on the mouse path. One bounded write on exit.
    sessionNotes = #(),
    fn appendLog textValue =
    (
        if sessionNotes.count >= 256 do deleteItem sessionNotes 1
        append sessionNotes textValue
        true
    ),

    fn initializeLog =
    (
        sessionNotes = #("--- MQD V16 interaction session ---")
        true
    ),

    fn flushSessionNotes =
    (
        local stream = undefined
        try
        (
            stream = openFile logPath mode:"a"
            if stream == undefined do stream = createFile logPath
            if stream != undefined do for line in sessionNotes do format "%\r\n" line to:stream
        ) catch()
        if stream != undefined do try (close stream) catch()
        true
    ),

    fn countsText =
    (
        if not isValidNode ownerNode then "V=<invalid> E=<invalid> F=<invalid>"
        else
        (
            try
            (
                local base = ownerNode.baseObject
                if classOf base != Editable_Poly then "V=<unsupported> E=<unsupported> F=<unsupported>"
                else
                    "V=" + (polyOp.getNumVerts base as string) +
                    " E=" + (polyOp.getNumEdges base as string) +
                    " F=" + (polyOp.getNumFaces base as string)
            )
            catch ("V=<unavailable> E=<unavailable> F=<unavailable>")
        )
    ),

    fn recordExitError stage exceptionText =
    (
        append lastExitErrors (stage + ": " + exceptionText)
        appendLog ("exit.error " + lastExitErrors[lastExitErrors.count])
        false
    ),

    fn makeBits indices =
    (
        local result = #{}
        for indexValue in indices do result[indexValue] = true
        result
    ),

    fn currentPoint =
    (
        try (mouse.pos) catch ([0,0])
    ),

    fn ownsNativeCommand =
    (
        local queryFn = try (globalVars.get #MQDNativeV16SessionOwnsCommand) catch (undefined)
        sessionToken != 0 and queryFn != undefined and (try (queryFn sessionToken) catch (false))
    ),

    fn hasSessionContext =
    (
        try
        (
            isValidNode ownerNode and isValidNode targetNode and
            classOf ownerNode.baseObject == Editable_Poly and ownerNode.baseObject == sessionBaseObject and
            selection.count == 1 and selection[1] == ownerNode and
            getCommandPanelTaskMode() == #modify and modPanel.getCurrentObject() == sessionBaseObject and
            subObjectLevel == drawingLevel
        )
        catch (false)
    ),

    fn invalidateRecognition reasonText =
    (
        MayaQuadDrawR1.lastTick = 0
        MayaQuadDrawR1.lastStateKey = ""
        MayaQuadDrawR1.resetHover #none false
        MayaQuadDrawR3.invalidateCaches reasonText
        lastFreeHoverLevel = #none
        lastFreeHoverIndex = 0
        lastFreeTick = 0
        local hintFn = try (globalVars.get #MQDNativeV15SetMoveHint) catch (undefined)
        local cacheFn = try (globalVars.get #MQDNativeV16InvalidateVisibilityCache) catch (undefined)
        if hintFn != undefined do try (hintFn false) catch()
        if cacheFn != undefined do try (cacheFn()) catch()
        true
    ),

    fn onHostEvent token kind =
    (
        if not active or token != sessionToken or exitInProgress do return false
        contextPending = true
        if kind == #history do
        (
            if relaxGestureActive do finishRelaxGesture true "History changed"
            relaxHoverPoint = undefined
            historyPending = true
            -- Forget index-based preview data before Undo can replace it.
            -- Host geometry and its Undo records remain entirely native.
            invalidateRecognition "Host Undo/Redo"
        )
        local requestFn = try (globalVars.get #MQDNativeV16SessionRequest) catch (undefined)
        if requestFn == undefined then false else try (requestFn sessionToken (if kind == #history then 1 else 2)) catch (false)
    ),

    fn removeSessionCallbacks =
    (
        callbacks.removeScripts id:#MayaQuadDrawSessionLifecycle
        local endFn = try (globalVars.get #MQDNativeV16SessionEnd) catch (undefined)
        if sessionToken != 0 and endFn != undefined do endFn sessionToken
        true
    ),

    fn installSessionCallbacks =
    (
        callbacks.removeScripts id:#MayaQuadDrawSessionLifecycle
        local prefix = "if MayaQuadDrawR6 != undefined do MayaQuadDrawR6.onHostEvent " + (sessionToken as string)
        for eventId in #(#preSceneUndo,#sceneUndo,#preSceneRedo,#sceneRedo) do
            callbacks.addScript eventId (prefix + " #history") id:#MayaQuadDrawSessionLifecycle persistent:false
        for eventId in #(#modPanelObjPostChange,#modPanelSelChanged,#selectionSetChanged,#nodePostDelete) do
            callbacks.addScript eventId (prefix + " #context") id:#MayaQuadDrawSessionLifecycle persistent:false
        true
    ),

    fn onSettingsTab token =
    (
        if not active or token != sessionToken or exitInProgress or historyPending or contextPending do return false
        if not (hasSessionContext()) or not (ownsNativeCommand()) or not PBTrackGetToolActive() do return false
        if moveGestureActive or borderGestureActive or relaxGestureActive do return false
        if theHold.Holding() or theHold.IsSuspended() or theHold.RestoreOrRedoing() do return false
        -- Display only: reuse the loaded floater/settings, without starting or
        -- stopping any modeling tool or adding a geometry Undo record.
        local result = MayaQuadDrawUI_Toggle()
        appendLog ("settings.tab open=" + (MayaQuadDrawUI_IsOpen() as string))
        result
    ),

    fn onHostDeferred token flags ownsMode =
    (
        if not active or token != sessionToken or exitInProgress do return false
        contextCheckCount += 1
        -- The host may report an Undefined edit object midway through a stack
        -- change. Validate the settled context on the deferred main-thread call.
        if not (hasSessionContext()) or not ownsMode or not PBTrackGetToolActive() then
            completeExit "host context changed" endNativeTrack:ownsMode restoreContext:false
        else
        (
            local settingsRequested = flags == 4 and not historyPending and not contextPending
            if (bit.and flags 8)!=0 and not physicalShiftDown() do
            (
                if relaxGestureActive do finishRelaxGesture false "Shift key up"
                if relaxHoverPoint != undefined do (relaxHoverPoint=undefined; setNeedsRedraw())
                if not borderGestureActive and not relaxReleasePending and (bit.and flags 32)==0 do
                    MayaQuadDrawR3.updatePreview [0,0] false
            )
            if flags == 16 and not historyPending and not contextPending and physicalShiftDown() and
                not (relaxGestureActive or borderGestureActive or moveGestureActive or relaxReleasePending) do
                previewShiftAt (currentPoint())
            if historyPending do
            (
                invalidateRecognition "Host Undo/Redo settled"
                if not moveGestureActive and not borderGestureActive and not relaxGestureActive and not relaxReleasePending do
                (
                    local inputFn = globalVars.get #MQDNativeV16SessionResetInput
                    inputFn sessionToken
                )
                historyRefreshCount += 1
            )
            historyPending = false
            contextPending = false
            if settingsRequested do onSettingsTab token
            true
        )
    ),

    fn canDispatch eventValue =
    (
        if not active do return false
        if eventValue == #mouseAbort do return true
        if historyPending or not (hasSessionContext()) or not (ownsNativeCommand()) then
        (
            onHostEvent sessionToken #context
            false
        )
        else true
    ),

    fn refreshRecognition shiftValue ctrlValue altValue recordFree:false preservePreview:false atPoint:undefined =
    (
        relaxHoverPoint = undefined
        local p = if atPoint == undefined then currentPoint() else atPoint
        local deleteChord = ctrlValue and altValue and not shiftValue
        local recognitionAlt = if deleteChord then false else altValue
        local previewShift = shiftValue and not ctrlValue and not altValue
        local recognized = MayaQuadDrawR1.updateHover p shiftValue ctrlValue recognitionAlt false force:(not recordFree)
        if not recognized then MayaQuadDrawR3.invalidateCaches "Recognition unavailable"
        else if not preservePreview do MayaQuadDrawR3.updatePreview p previewShift
        if recordFree do
        (
            local setMoveHintFn = try (globalVars.get #MQDNativeV15SetMoveHint) catch (undefined)
            if setMoveHintFn != undefined do
            (
                local componentMoveReady = not shiftValue and not ctrlValue and not altValue and
                    (MayaQuadDrawR1.hoverLevel == #vertex or MayaQuadDrawR1.hoverLevel == #boundaryEdge or MayaQuadDrawR1.hoverLevel == #interiorEdge or MayaQuadDrawR1.hoverLevel == #face)
                try (setMoveHintFn componentMoveReady) catch()
            )
            lastFreeHoverLevel = MayaQuadDrawR1.hoverLevel
            lastFreeHoverIndex = MayaQuadDrawR1.hoverIndex
            lastFreePoint = p
            lastFreeTick = timeStamp()
        )
        true
    ),

    fn liveTopologyCounts =
    (
        if not isValidNode ownerNode then #(0,0,0)
        else
        (
            local deadVerts = try (polyOp.getDeadVerts ownerNode.baseObject) catch (#{} )
            local deadEdges = try (polyOp.getDeadEdges ownerNode.baseObject) catch (#{} )
            local deadFaces = try (polyOp.getDeadFaces ownerNode.baseObject) catch (#{} )
            #(
                (polyOp.getNumVerts ownerNode.baseObject)-deadVerts.numberSet,
                (polyOp.getNumEdges ownerNode.baseObject)-deadEdges.numberSet,
                (polyOp.getNumFaces ownerNode.baseObject)-deadFaces.numberSet
            )
        )
    ),

    fn isSwiftLoopChord shiftValue ctrlValue altValue =
    (
        ctrlValue and not shiftValue and not altValue
    ),

    fn swiftLoopHoverIsEdge =
    (
        MayaQuadDrawR1.hoverLevel == #boundaryEdge or MayaQuadDrawR1.hoverLevel == #interiorEdge
    ),

    fn nativeSwiftLoopEvent eventValue =
    (
        local auditTopology = eventValue == #mousePoint
        local beforeLive = if auditTopology then liveTopologyCounts() else undefined
        local nativeResult = #continue
        local exceptionText = "none"

        -- Physical Ctrl belongs to the Maya-style wrapper.  Autodesk's
        -- callback receives no modifiers so it runs its native Insert branch;
        -- native Ctrl would select an existing loop instead.
        try (nativeResult = PolyBPolyDrawSwiftLoop eventValue false false false)
        catch
        (
            exceptionText = getCurrentException()
            nativeResult = #continue
        )

        if not auditTopology do
        (
            if eventValue == #freeMove or eventValue == #mouseMove do swiftLoopPreviewActive = true
            if exceptionText != "none" do appendLog ("Swift Loop preview failed " + exceptionText)
            setNeedsRedraw()
            return nativeResult
        )
        try (update ownerNode) catch()
        local afterLive = liveTopologyCounts()
        local topologyChanged = beforeLive[1] != afterLive[1] or beforeLive[2] != afterLive[2] or beforeLive[3] != afterLive[3]

        if topologyChanged do swiftLoopCommits += 1
        if topologyChanged do
        (
            swiftLoopPreviewActive = false
            swiftLoopSessionArmed = false
        )
        statusText = if topologyChanged then "Native Swift Loop inserted" else "Ctrl: Native Swift Loop preview"

        if eventValue != #freeMove do
        (
            local line = "SwiftLoop event=" + (eventValue as string)
            line += " before=" + (beforeLive as string) + " after=" + (afterLive as string)
            line += " changed=" + (topologyChanged as string)
            line += " result=" + (nativeResult as string)
            line += " exception=" + exceptionText
            appendLog line
        )

        if topologyChanged do
        (
            MayaQuadDrawR3.clearCandidate "Native Swift Loop inserted"
            try (MayaQuadDrawR1.resetHover #none false) catch()
        )
        setNeedsRedraw()
        nativeResult
    ),

    fn gentleSwiftLoopHandoff reasonText =
    (
        if not swiftLoopPreviewActive then false
        else
        (
            local nativeResult = #continue
            local exceptionText = "none"
            -- An Alt free-move takes Autodesk Swift Loop out of its Insert
            -- preview without terminating the shared PBStartTrack session.
            try (nativeResult = PolyBPolyDrawSwiftLoop #freeMove false false true)
            catch (exceptionText = getCurrentException())
            swiftLoopPreviewActive = false
            swiftLoopSessionArmed = false
            swiftLoopHandoffs += 1
            appendLog ("SwiftLoop gentle handoff=" + (swiftLoopHandoffs as string) + " reason=" + reasonText + " result=" + (nativeResult as string) + " exception=" + exceptionText)
            setNeedsRedraw()
            true
        )
    ),

    fn routePureCtrlToSwiftLoop eventValue shiftValue ctrlValue altValue =
    (
        refreshRecognition shiftValue ctrlValue altValue recordFree:(eventValue == #freeMove)

        -- Maya-style order: Ctrl may be held anywhere.  Autodesk Swift Loop
        -- receives its first event only after the cursor reaches an edge, so
        -- it always has a valid edge ring from which to build the preview.
        if not swiftLoopSessionArmed and swiftLoopHoverIsEdge() do
        (
            swiftLoopSessionArmed = true
            appendLog ("SwiftLoop armed edge=" + (MayaQuadDrawR1.hoverIndex as string) + " event=" + (eventValue as string))
        )

        if swiftLoopSessionArmed then nativeSwiftLoopEvent eventValue
        else
        (
            statusText = "Ctrl held: move onto an edge to start Swift Loop"
            #continue
        )
    ),

    fn contextDeleteHovered =
    (
        local levelValue = MayaQuadDrawR1.hoverLevel
        local indexValue = MayaQuadDrawR1.hoverIndex
        local supported = levelValue == #vertex or levelValue == #boundaryEdge or levelValue == #interiorEdge or levelValue == #face
        if not supported or indexValue <= 0 or not isValidNode ownerNode then
        (
            statusText = "Delete blocked: cursor is not on a vertex, edge, or face"
            appendLog statusText
            false
        )
        else
        (
            local beforeLive = liveTopologyCounts()
            local operationName = "Unknown"
            local nativeResult = undefined
            local exceptionText = "none"

            try
            (
                undo "MQD R16 Context Delete" on
                (
                    case levelValue of
                    (
                        #vertex:
                        (
                            operationName = "Vertex"
                            nativeResult = polyOp.deleteVerts ownerNode.baseObject (makeBits #(indexValue))
                        )
                        #boundaryEdge:
                        (
                            operationName = "Edge"
                            nativeResult = polyOp.deleteEdges ownerNode.baseObject (makeBits #(indexValue)) delIsoVerts:true
                        )
                        #interiorEdge:
                        (
                            operationName = "Edge"
                            nativeResult = polyOp.deleteEdges ownerNode.baseObject (makeBits #(indexValue)) delIsoVerts:true
                        )
                        #face:
                        (
                            operationName = "Face"
                            nativeResult = polyOp.deleteFaces ownerNode.baseObject (makeBits #(indexValue)) delIsoVerts:true
                        )
                    )
                    update ownerNode
                )
            )
            catch (exceptionText = getCurrentException())

            local afterLive = liveTopologyCounts()
            local successValue = case operationName of
            (
                "Vertex": afterLive[1] < beforeLive[1]
                "Edge": afterLive[2] < beforeLive[2]
                "Face": afterLive[3] < beforeLive[3]
                default: false
            )

            if successValue do
            (
                if operationName == "Vertex" do vertexDeleteCommits += 1
                if operationName == "Edge" do edgeDeleteCommits += 1
                if operationName == "Face" do faceDeleteCommits += 1
            )

            statusText = if successValue then (operationName + " delete committed") else (operationName + " delete made no topology change")
            local line = statusText + " index=" + (indexValue as string) + " result=" + (nativeResult as string)
            line += " liveBefore=" + (beforeLive as string) + " liveAfter=" + (afterLive as string)
            line += " exception=" + exceptionText
            appendLog line
            MayaQuadDrawR3.clearCandidate "Context delete completed"
            try (MayaQuadDrawR1.resetHover #none false) catch()
            setNeedsRedraw()
            successValue
        )
    ),

    -- Use the button-down location, not the position after a short click.
    -- A cold Shift click gets one fresh evaluation. A displayed candidate
    -- always goes through exact-cycle validation and can never be replaced.
    fn resolveFaceClick p immediate:false =
    (
        local hadCandidate = MayaQuadDrawR3.candidateValid
        refreshRecognition true false false preservePreview:true atPoint:p
        local levelValue = MayaQuadDrawR1.hoverLevel
        if levelValue != #surfaceBlank and levelValue != #vertex and levelValue != #boundaryEdge do return false
        if not hadCandidate do
        (
            -- A click without a frame must be inside the polygon itself.
            -- Outline tolerance remains available for explicit previews.
            if not MayaQuadDrawR3.refreshVisibleCaches() do return false
            if not (MayaQuadDrawR3.buildCandidate p immediate:immediate) do return false
            -- No painted frame yet. Only an enclosed hole may own a rim hit.
            if (levelValue != #surfaceBlank and not MayaQuadDrawR3.candidateIsHole and MayaQuadDrawR3.candidateKind != #triangleHole) or
               not (MayaQuadDrawR3.pointInPolygon2D p MayaQuadDrawR3.candidateScreen) do
            (
                MayaQuadDrawR3.clearCandidate "Click is outside the open region"
                return false
            )
        )
        MayaQuadDrawR3.candidateValid
    ),

    fn directFaceCommit clickPoint:undefined resolveAtPress:false =
    (
        local pointValue = if clickPoint == undefined then currentPoint() else clickPoint
        -- Only a new candidate constructed synchronously in this call can
        -- use this event's visibility samples. A displayed preview always
        -- needs fresh inputs, even when the vertex/face counts are unchanged.
        local freshInput = resolveAtPress and not MayaQuadDrawR3.candidateValid
        if resolveAtPress and not (resolveFaceClick pointValue immediate:true) do
        (
            statusText = "Shift click blocked: " + (MayaQuadDrawR1.hoverLevel as string)
            appendLog statusText
            MayaQuadDrawR3.clearCandidate "Shift click did not validate the displayed preview"
            setNeedsRedraw()
            return false
        )
        local candidateCount = MayaQuadDrawR3.candidateVerts.count
        if not MayaQuadDrawR3.candidateValid or not (candidateCount == 3 or candidateCount == 4) then
        (
            statusText = "Direct face blocked: no candidate"
            appendLog statusText
            false
        )
        else
        (
            -- Re-run the same final geometry + visible-surface gate used by
            -- Shift preview so a stale/cross-layer candidate cannot commit.
            local validationResult = MayaQuadDrawR3.validateCandidateForCommit ownerNode (deepCopy MayaQuadDrawR3.candidateVerts) pointValue strictNativeNext:true sameEventInput:freshInput
            if not validationResult[1] do
            (
                statusText = "Direct face blocked: " + MayaQuadDrawR3.lastValidationReason
                appendLog statusText
                MayaQuadDrawR3.clearCandidate MayaQuadDrawR3.lastValidationReason
                setNeedsRedraw()
                return false
            )

            local orderedIds = deepCopy validationResult[3]
            local candidateBits = makeBits orderedIds
            local safeCreateFn = try (globalVars.get #MQDNativeV16CommitStepBuildFace) catch (undefined)
            if safeCreateFn == undefined then
            (
                appendLog "Direct face blocked: safe native creation unavailable"
                return false
            )
            local beforeVerts = polyOp.getNumVerts ownerNode.baseObject
            local beforeEdges = polyOp.getNumEdges ownerNode.baseObject
            local beforeFaces = polyOp.getNumFaces ownerNode.baseObject
            local nativeResult = undefined
            local exceptionText = "none"

            try
            (
                if candidateCount == 3 then
                (
                    undo "MQD Fill Triangle Hole" on
                    (
                        nativeResult = safeCreateFn ownerNode orderedIds
                    )
                )
                else
                (
                    undo "MQD Direct Face" on
                    (
                        nativeResult = safeCreateFn ownerNode orderedIds
                    )
                )
                update ownerNode
            )
            catch (exceptionText = getCurrentException())

            local afterVerts = polyOp.getNumVerts ownerNode.baseObject
            local afterEdges = polyOp.getNumEdges ownerNode.baseObject
            local afterFaces = polyOp.getNumFaces ownerNode.baseObject
            local successValue = nativeResult != undefined and afterVerts == beforeVerts and afterFaces == beforeFaces+1
            if successValue do
            (
                directFaceCommits += 1
                if candidateCount == 3 do triangleFillCommits += 1
            )

            local faceName = if candidateCount == 3 then "Triangle hole fill" else "Direct quad"
            statusText = if successValue then (faceName + " committed " + (candidateBits as string)) else (faceName + " rejected " + (candidateBits as string))
            local line = statusText + " result=" + (nativeResult as string)
            line += " before=V=" + (beforeVerts as string) + " E=" + (beforeEdges as string) + " F=" + (beforeFaces as string)
            line += " after=" + countsText()
            line += " faceDelta=" + ((afterFaces-beforeFaces) as string) + " edgeDelta=" + ((afterEdges-beforeEdges) as string)
            line += " exception=" + exceptionText
            line += " orderedIds=" + (orderedIds as string) + " commitPath=stepbuild-exact-preview"
            if successValue do line += " actualIds=" + ((polyOp.getFaceVerts ownerNode.baseObject nativeResult) as string)
            line += " time=" + (localTime as string)
            appendLog line
            MayaQuadDrawR3.invalidateCaches (if successValue then (faceName + " committed") else ("Native CreateFace rejected " + faceName))
            -- This native tracker can return to an idle viewport without a
            -- MAXScript redraw flush. Present the committed face once, after
            -- the undo scope and preview cleanup. Keep motion asynchronous.
            if successValue then
            (
                MayaQuadDrawR1.resetHover #none false
                redrawViews()
            )
            else setNeedsRedraw()
            successValue
        )
    ),

    fn nativePointCommit eventValue shiftValue ctrlValue altValue =
    (
        local beforeVerts = polyOp.getNumVerts ownerNode.baseObject
        local beforeEdges = polyOp.getNumEdges ownerNode.baseObject
        local beforeFaces = polyOp.getNumFaces ownerNode.baseObject
        local nativeResult = #continue
        local exceptionText = "none"

        try (nativeResult = PolyBPolyDrawBuild eventValue shiftValue ctrlValue altValue)
        catch
        (
            exceptionText = getCurrentException()
            nativeResult = #continue
        )
        update ownerNode

        local afterVerts = polyOp.getNumVerts ownerNode.baseObject
        local afterEdges = polyOp.getNumEdges ownerNode.baseObject
        local afterFaces = polyOp.getNumFaces ownerNode.baseObject
        local successValue = afterVerts == beforeVerts+1 and afterEdges == beforeEdges and afterFaces == beforeFaces
        if successValue then pointCommits += 1

        statusText = if successValue then "Native point created" else "Native point click produced no single point"
        local line = statusText + " result=" + (nativeResult as string)
        line += " deltas=V" + ((afterVerts-beforeVerts) as string) + "/E" + ((afterEdges-beforeEdges) as string) + "/F" + ((afterFaces-beforeFaces) as string)
        line += " after=" + countsText() + " exception=" + exceptionText
        appendLog line
        MayaQuadDrawR3.clearCandidate (if successValue then "Point created" else "Point creation returned no change")
        setNeedsRedraw()
        nativeResult
    ),

    fn canArmMove =
    (
        -- A captured press supersedes potentially stale free-move state. Do
        -- not recompute the hit on later deltas of a claimed move.
        local pressFn = globalVars.get #MQDNativeV16PressPoint
        local pointValue = pressFn false
        if pointValue != undefined do
        (
            if not (MayaQuadDrawR1.updateHover pointValue false false false false force:true) do return false
            lastFreeHoverLevel = MayaQuadDrawR1.hoverLevel
            lastFreeHoverIndex = MayaQuadDrawR1.hoverIndex
            lastFreeTick = timeStamp()
            lastFreePoint = pointValue
            if not (lastFreeHoverLevel == #vertex or lastFreeHoverLevel == #boundaryEdge or lastFreeHoverLevel == #interiorEdge or lastFreeHoverLevel == #face) do return false
            local claim = globalVars.get #MQDNativeV16ClaimMove
            return (claim())
        )
        local elapsed = timeStamp()-lastFreeTick
        local p = currentPoint()
        local dx = p.x-lastFreePoint.x
        local dy = p.y-lastFreePoint.y
        local distanceSq = dx*dx+dy*dy
        (lastFreeHoverLevel == #vertex or lastFreeHoverLevel == #boundaryEdge or lastFreeHoverLevel == #interiorEdge or lastFreeHoverLevel == #face) and lastFreeHoverIndex > 0 and
        elapsed >= 0 and elapsed <= 10000 and distanceSq <= 6400.0
    ),

    fn moveLevelName levelValue =
    (
        case levelValue of
        (
            #vertex: "Vertex"
            #boundaryEdge: "Edge"
            #interiorEdge: "Edge"
            #face: "Face"
            default: "None"
        )
    ),

    fn moveLevelIsSupported levelValue =
    (
        levelValue == #vertex or levelValue == #boundaryEdge or levelValue == #interiorEdge or levelValue == #face
    ),

    fn hoverAllowsNativePointBuild levelValue =
    (
        levelValue == #surfaceBlank or moveLevelIsSupported levelValue
    ),

    fn moveNativeShift levelValue =
    (
        levelValue == #boundaryEdge or levelValue == #interiorEdge
    ),

    fn moveNativeCtrl levelValue =
    (
        levelValue == #face
    ),

    fn affectedVertsForMove levelValue indexValue =
    (
        local result = #{}
        if indexValue <= 0 then result
        else
        (
            case levelValue of
            (
                #vertex: result[indexValue] = true
                #boundaryEdge:
                (
                    local edges = #{}
                    edges[indexValue] = true
                    result = try (polyOp.getVertsUsingEdge ownerNode.baseObject edges) catch (#{} )
                )
                #interiorEdge:
                (
                    local edges = #{}
                    edges[indexValue] = true
                    result = try (polyOp.getVertsUsingEdge ownerNode.baseObject edges) catch (#{} )
                )
                #face:
                (
                    local faces = #{}
                    faces[indexValue] = true
                    result = try (polyOp.getVertsUsingFace ownerNode.baseObject faces) catch (#{} )
                )
            )
            result
        )
    ),

    fn centerOfVerts vertices =
    (
        local center = [0,0,0]
        local count = 0
        for vertexIndex in vertices do
        (
            local pointValue = try (polyOp.getVert ownerNode.baseObject vertexIndex node:ownerNode) catch (undefined)
            if pointValue != undefined do
            (
                center += pointValue
                count += 1
            )
        )
        if count > 0 then center / count else center
    ),

    fn clickRecoveryDistance =
    (
        local p = currentPoint()
        distance p lastFreePoint
    ),

    fn canRecoverClick tolerance:32.0 =
    (
        local elapsed = timeStamp()-lastFreeTick
        elapsed >= 0 and elapsed <= 5000 and (clickRecoveryDistance()) <= tolerance
    ),

    fn clickRecoveryDebug =
    (
        local elapsed = timeStamp()-lastFreeTick
        "lastHover=" + (lastFreeHoverLevel as string) + " currentHover=" + (MayaQuadDrawR1.hoverLevel as string) +
        " elapsed=" + (elapsed as string) + " distance=" + (clickRecoveryDistance() as string)
    ),

    fn syncAutoWeldSettings =
    (
        try (autoWeld = PolyToolsUI.PDAutoWeld) catch (autoWeld = true)
        try (weldDistance = PolyToolsUI.PDDistance) catch (weldDistance = 10.0)
        try (distanceType = PolyToolsUI.PDDistanceType) catch (distanceType = 1)
        true
    ),

    fn findAutoWeldTarget movedVertex =
    (
        syncAutoWeldSettings()
        if not autoWeld or movedVertex <= 0 or not isValidNode ownerNode do return #(0,1.0e20)
        local pointer = currentPoint()
        local threshold = if distanceType == 1 then amax 6.0 (amin 14.0 weldDistance) else 10.0
        local pick = globalVars.get #MQDNativeV16Pick
        local picked = try (pick ownerNode MayaQuadDrawR1.targetNode pointer.x pointer.y threshold MayaQuadDrawR1.offset movedVertex) catch (undefined)
        if picked == undefined then #(0,1.0e20) else picked
    ),

    fn weldUndoState =
    (
        #(theHold.Holding(), theHold.IsSuspended(), theHold.GetBeginDepth(), theHold.SuperLevel(), theHold.GetGlobalPutCount())
    ),

    fn commitAutoWeldTarget movedVertex targetVertex screenDistance =
    (
        local beforeUndo = weldUndoState()
        lastWeldUndoTrace = #(beforeUndo)
        -- Move owns its native record. A released vertex weld owns a separate
        -- record, so Undo first restores topology, then the preceding Move.
        -- Respect another operation's Hold and a caller's suspended history.
        if beforeUndo[1] or beforeUndo[2] or beforeUndo[3] != 0 or beforeUndo[4] != 0 or theHold.IsUndoDisabled() or theHold.RestoreOrRedoing() do
        (
            appendLog ("AutoWeld skipped: native Undo not idle state=" + (beforeUndo as string))
            return #(false, targetVertex, screenDistance, false, "native Undo not idle")
        )
        if not isValidNode ownerNode or classOf ownerNode.baseObject != Editable_Poly do
            return #(false, targetVertex, screenDistance, false, "invalid owner")
        local beforeVerts = polyOp.getNumVerts ownerNode.baseObject
        if movedVertex < 1 or movedVertex > beforeVerts or targetVertex < 1 or targetVertex > beforeVerts or movedVertex == targetVertex do
            return #(false, targetVertex, screenDistance, false, "invalid vertex pair")
        local dead = polyOp.getDeadVerts ownerNode.baseObject
        if dead[movedVertex] or dead[targetVertex] do
            return #(false, targetVertex, screenDistance, false, "dead vertex pair")
        local targetWorld = MayaQuadDrawR1.getWorldVertex ownerNode targetVertex
        local weldResult = false
        local successValue = false
        local exceptionText = "none"
        undo "MQD Auto Weld" on
        (
            -- An outer undo-off context cannot be overridden by an inner undo-on.
            -- Perform topology changes only while native Restore registration works.
            if theHold.Holding() and not theHold.IsSuspended() then
            (
                try
                (
                    in coordsys world
                    (
                        weldResult = polyOp.weldVerts ownerNode.baseObject movedVertex targetVertex targetWorld node:ownerNode
                    )
                    update ownerNode
                    successValue = (polyOp.getNumVerts ownerNode.baseObject) == beforeVerts - 1
                    if not successValue do theHold.Cancel()
                )
                catch
                (
                    exceptionText = getCurrentException()
                    successValue = false
                    if theHold.Holding() do theHold.Cancel()
                )
            )
            else exceptionText = "native Undo recording unavailable"
        )
        local afterVerts = polyOp.getNumVerts ownerNode.baseObject
        append lastWeldUndoTrace (weldUndoState())
        if successValue do
        (
            autoWeldCommits += 1
            lastWeldTarget = targetVertex
        )
        appendLog ("AutoWeld source=" + (movedVertex as string) + " target=" + (targetVertex as string) +
            " screenDistance=" + (screenDistance as string) + " result=" + (weldResult as string) +
            " deltaV=" + ((afterVerts-beforeVerts) as string) + " exception=" + exceptionText +
            " undo=" + (lastWeldUndoTrace as string))
        #(successValue, targetVertex, screenDistance, weldResult, exceptionText)
    ),

    fn tryAutoWeld movedVertex =
    (
        local targetInfo = findAutoWeldTarget movedVertex
        if targetInfo[1] <= 0 then #(false, 0, targetInfo[2], false, "none")
        else commitAutoWeldTarget movedVertex targetInfo[1] targetInfo[2]
    ),

    fn beginMoveGesture =
    (
        moveGestureActive = true
        moveStartLevel = lastFreeHoverLevel
        moveStartIndex = lastFreeHoverIndex
        moveStartVertex = if moveStartLevel == #vertex then moveStartIndex else 0
        moveAffectedVerts = if moveStartLevel == #vertex then #{} else affectedVertsForMove moveStartLevel moveStartIndex
        moveMoveEvents = 0
        moveBeforeVerts = polyOp.getNumVerts ownerNode.baseObject
        moveBeforeEdges = polyOp.getNumEdges ownerNode.baseObject
        moveBeforeFaces = polyOp.getNumFaces ownerNode.baseObject
        moveStartPosition = if moveStartLevel == #vertex then MayaQuadDrawR1.getWorldVertex ownerNode moveStartVertex else centerOfVerts moveAffectedVerts
        if moveStartPosition == undefined do (moveGestureActive=false; return false)
        movePeakMs = 0
        -- Do not draw a second, stationary highlight at the press origin
        -- while Autodesk Move is already displaying the moving component.
        MayaQuadDrawR1.hoverLevel = #none
        MayaQuadDrawR3.shiftHeld = false
        MayaQuadDrawR3.clearCandidate ((moveLevelName moveStartLevel) + " drag routed to native Move")
        statusText = (moveLevelName moveStartLevel) + " move armed on " + (moveStartIndex as string)
        true
    ),

    fn finishMoveGesture nativeResult exceptionText =
    (
        local preWeldVerts = polyOp.getNumVerts ownerNode.baseObject
        local endPosition = if moveStartLevel == #vertex then MayaQuadDrawR1.getWorldVertex ownerNode moveStartVertex else centerOfVerts moveAffectedVerts
        local moveDistance = if endPosition == undefined then 0.0 else distance moveStartPosition endPosition
        local weldInfo = if moveStartLevel == #vertex and moveDistance > 0.00001 and preWeldVerts == moveBeforeVerts then tryAutoWeld moveStartVertex else #(false, 0, 1.0e20, false, "skipped")
        local welded = weldInfo[1]
        local afterVerts = polyOp.getNumVerts ownerNode.baseObject
        local afterEdges = polyOp.getNumEdges ownerNode.baseObject
        local afterFaces = polyOp.getNumFaces ownerNode.baseObject
        local topologyStable = afterVerts == moveBeforeVerts and afterEdges == moveBeforeEdges and afterFaces == moveBeforeFaces
        local successValue = (topologyStable and moveDistance > 0.00001) or welded
        if successValue do
        (
            moveCommits += 1
            if moveStartLevel == #boundaryEdge or moveStartLevel == #interiorEdge do edgeMoveCommits += 1
            if moveStartLevel == #face do faceMoveCommits += 1
        )

        statusText = if welded then "Vertex move + Auto Weld committed" else if successValue then ("Native " + (moveLevelName moveStartLevel) + " move committed") else ((moveLevelName moveStartLevel) + " drag ended without movement")
        lastMoveTimings = #(moveStartLevel, moveStartIndex, moveMoveEvents, moveBeginMs, movePeakMs)
        local line = statusText + " level=" + (moveStartLevel as string) + " index=" + (moveStartIndex as string)
        line += " moves=" + (moveMoveEvents as string) + " distance=" + (moveDistance as string) + " result=" + (nativeResult as string)
        line += " welded=" + (welded as string) + " target=" + (weldInfo[2] as string) + " screenDistance=" + (weldInfo[3] as string)
        line += " topologyStable=" + (topologyStable as string) + " exception=" + exceptionText
        line += " firstMs=" + moveBeginMs as string + " peakMs=" + movePeakMs as string
        appendLog line
        moveGestureActive = false
        moveStartVertex = 0
        moveStartLevel = #none
        moveStartIndex = 0
        moveAffectedVerts = #{}
        moveMoveEvents = 0
        setNeedsRedraw()
        successValue
    ),

    fn canArmBorder =
    (
        local elapsed = timeStamp()-lastFreeTick
        local p = currentPoint()
        local dx = p.x-lastFreePoint.x
        local dy = p.y-lastFreePoint.y
        local distanceSq = dx*dx+dy*dy
        lastFreeHoverLevel == #boundaryEdge and lastFreeHoverIndex > 0 and
        elapsed >= 0 and elapsed <= 10000 and distanceSq <= 6400.0
    ),

    fn beginBorderGesture loopValue =
    (
        borderGestureActive = true
        borderLoopGesture = loopValue
        borderStartEdge = lastFreeHoverIndex
        borderMoveEvents = 0
        borderBeforeVerts = polyOp.getNumVerts ownerNode.baseObject
        borderBeforeEdges = polyOp.getNumEdges ownerNode.baseObject
        borderBeforeFaces = polyOp.getNumFaces ownerNode.baseObject
        MayaQuadDrawR3.clearCandidate (if borderLoopGesture then "Boundary-loop drag routed to native Border" else "Boundary drag routed to native Border")
        statusText = (if borderLoopGesture then "Boundary-loop extension armed on edge " else "Border extension armed on edge ") + (borderStartEdge as string)
        appendLog (statusText + " before=" + countsText())
        true
    ),

    fn finishBorderGesture nativeResult exceptionText =
    (
        local afterVerts = polyOp.getNumVerts ownerNode.baseObject
        local afterEdges = polyOp.getNumEdges ownerNode.baseObject
        local afterFaces = polyOp.getNumFaces ownerNode.baseObject
        local faceDelta = afterFaces-borderBeforeFaces
        local edgeDelta = afterEdges-borderBeforeEdges
        local vertDelta = afterVerts-borderBeforeVerts
        local successValue = faceDelta >= 1
        if successValue do
        (
            borderCommits += 1
            if borderLoopGesture do loopExtensionCommits += 1
        )

        local extensionName = if borderLoopGesture then "Boundary-loop extension" else "Border extension"
        statusText = if successValue then ("Native " + extensionName + " committed") else ("Native " + extensionName + " ended without a face")
        local line = statusText + " edge=" + (borderStartEdge as string)
        line += " moves=" + (borderMoveEvents as string) + " result=" + (nativeResult as string)
        line += " deltas=V" + (vertDelta as string) + "/E" + (edgeDelta as string) + "/F" + (faceDelta as string)
        line += " after=" + countsText() + " exception=" + exceptionText
        appendLog line

        borderGestureActive = false
        borderLoopGesture = false
        borderStartEdge = 0
        borderMoveEvents = 0
        setNeedsRedraw()
        successValue
    ),

    fn firstLiveFaceFromSet faceBits =
    (
        local result = 0
        local deadFaces = try (polyOp.getDeadFaces ownerNode.baseObject) catch (#{} )
        for faceIndex in faceBits do
        (
            if result == 0 and faceIndex > 0 and not deadFaces[faceIndex] do result = faceIndex
        )
        result
    ),

    fn relaxPointer atPress =
    (
        local fnPointer = globalVars.get #MQDNativeRelaxPointer
        local p = if fnPointer == undefined then undefined else fnPointer atPress
        if p == undefined then (if atPress then lastFreePoint else currentPoint()) else p
    ),

    fn canArmRelax =
    (
        if lastFreeHoverIndex <= 0 do return false
        case lastFreeHoverLevel of
        (
            #face: true
            #interiorEdge: true
            #vertex: (try (MayaQuadDrawR3.vertexKind ownerNode lastFreeHoverIndex == #internalBlocked) catch (false))
            default: false
        )
    ),

    fn fastRelaxHover p =
    (
        local query = globalVars.get #MQDRelaxHover
        local threshold = if distanceType==1 then (amax 6.0 (amin 14.0 weldDistance)) else 10.0
        local hit = try (query ownerNode targetNode p.x p.y threshold PolyToolsUI.PDOffset) catch (undefined)
        if hit == undefined do return false
        lastFreeHoverLevel = #(#vertex,#interiorEdge,#face)[hit.x as integer]
        relaxHoverPoint = p
        lastFreeHoverIndex = hit.y as integer
        lastFreePoint = p
        lastFreeTick = timeStamp()
        -- The full preview is restored immediately on leaving the interior.
        MayaQuadDrawR1.hoverLevel = #none
        MayaQuadDrawR1.lastTick = 0
        MayaQuadDrawR3.shiftHeld = false
        MayaQuadDrawR3.candidateValid = false
        local hint = globalVars.get #MQDNativeV15SetMoveHint
        hint false
        true
    ),

    fn previewShiftAt p =
    (
        if p.x < 0 or p.y < 0 or p.x >= gw.getWinSizeX() or p.y >= gw.getWinSizeY() do return false
        if fastRelaxHover p then setNeedsRedraw()
        else refreshRecognition true false false recordFree:true atPoint:p
        true
    ),

    fn physicalShiftDown =
    (
        local shiftFn = globalVars.get #MQDNativeV15ShiftDown
        shiftFn != undefined and (try (shiftFn()) catch (false))
    ),

    fn feedRelax p =
    (
        if not relaxGestureActive do return false
        if relaxLastPoint != undefined and p == relaxLastPoint do return false
        relaxLastPoint = p
        relaxHoverPoint = p
        relaxMoveEvents += 1
        local stepFn = globalVars.get #MQDRelaxStep
        local changed = false
        try (changed = stepFn p.x p.y) catch
        (
            appendLog ("Relax step exception=" + getCurrentException())
            finishRelaxGesture true "step failure"
        )
        if changed do relaxChangedSteps += 1
        -- Moving the outline also needs a frame when no dab changed geometry.
        -- Let Max coalesce motion and release instead of blocking for a present.
        if relaxGestureActive do setNeedsRedraw()
        changed
    ),

    fn beginRelaxGesture press:undefined =
    (
        if not canArmRelax() do return false
        local beginFn = globalVars.get #MQDRelaxBegin
        local startPoint = if press == undefined then relaxPointer true else press
        local offsetValue = try (PolyToolsUI.PDOffset) catch (0.0)
        local settings = MayaQuadDrawUIState
        local began = try (beginFn ownerNode targetNode settings.relaxRadius settings.relaxFocus settings.relaxStrength offsetValue) catch (false)
        if not began do
        (
            lastRelaxReport = "Relax unavailable or zero strength"
            return false
        )
        relaxGestureActive = true
        relaxReleasePending = true
        relaxLastPoint = undefined
        relaxMoveEvents = 0
        relaxChangedSteps = 0
        MayaQuadDrawR3.shiftHeld = false
        MayaQuadDrawR3.candidateValid = false
        MayaQuadDrawR1.hoverLevel = #none
        feedRelax startPoint
        true
    ),

    fn performRelaxStep =
    (
        if not relaxGestureActive then false
        else if not physicalShiftDown() then finishRelaxGesture false "Shift released"
        else feedRelax (relaxPointer false)
    ),

    fn finishRelaxGesture cancelValue reasonText =
    (
        if not relaxGestureActive do return false
        relaxGestureActive = false
        local endFn = globalVars.get (if cancelValue then #MQDRelaxCancel else #MQDRelaxEnd)
        local nativeResult = try (endFn()) catch (false)
        local committed = not cancelValue and nativeResult
        if committed do relaxStrokeCommits += 1
        local stats = globalVars.get #MQDRelaxStatus
        statusText = if cancelValue then "Relax cancelled" else if committed then "Relax committed" else "Relax unchanged"
        -- Keep diagnostics in memory while brushing. Only write on tool exit.
        try (lastRelaxReport = statusText + " reason=" + reasonText + " " + stats()) catch()
        relaxLastPoint = undefined
        -- Defer the full Shift candidate/hover scan to the next hover. The
        -- next press can still resolve its own hit without an intervening move.
        lastFreeHoverLevel = #none
        lastFreeHoverIndex = 0
        lastFreeTick = 0
        MayaQuadDrawR1.lastTick = 0
        if cancelValue or not physicalShiftDown() do relaxHoverPoint = undefined
        setNeedsRedraw()
        committed
    ),

    fn tryEarlyRelax press p =
    (
        if press == undefined or p == undefined or distance press p < 1.0 do return false
        if MayaQuadDrawR3.candidateValid or borderGestureActive or relaxReleasePending do return false
        if not (fastRelaxHover press) or not (canArmRelax()) do return false
        relaxReleasePending = true
        if beginRelaxGesture press:press do feedRelax p
        true
    ),

    fn releaseRelax =
    (
        if relaxGestureActive do
        (
            if physicalShiftDown() do feedRelax (relaxPointer false)
            finishRelaxGesture false "mouse release"
        )
        -- Shift-up may already have ended the stroke. Consume LMB-up as well,
        -- including when the pointer never crossed the regular drag threshold.
        relaxReleasePending = false
        #continue
    ),

    fn handleBuild eventValue shiftValue ctrlValue altValue =
    (
        if not (canDispatch eventValue) do return #continue
        if eventValue == #mousePoint and relaxReleasePending do return releaseRelax()
        if eventValue == #mouseMove do
        (
            if relaxGestureActive then performRelaxStep()
            else if not relaxReleasePending and shiftValue and not ctrlValue and not altValue and physicalShiftDown() do
            (
                -- The input bridge sends pre-threshold motion here. Only a
                -- captured Shift press can start early, never a stale hover.
                local pointer = globalVars.get #MQDNativeRelaxPointer
                if pointer != undefined do tryEarlyRelax (pointer true) (pointer false)
            )
            return #continue
        )
        if swiftLoopPreviewActive and not (isSwiftLoopChord shiftValue ctrlValue altValue) do
            gentleSwiftLoopHandoff ("Build route shift=" + (shiftValue as string) + " ctrl=" + (ctrlValue as string) + " alt=" + (altValue as string))
        if not (isSwiftLoopChord shiftValue ctrlValue altValue) do swiftLoopSessionArmed = false

        if eventValue == #mouseAbort then
        (
            abortSession eventValue shiftValue ctrlValue altValue
            false
        )
        else if isSwiftLoopChord shiftValue ctrlValue altValue then
        (
            routePureCtrlToSwiftLoop eventValue shiftValue ctrlValue altValue
        )
        else if eventValue == #freeMove then
        (
            refreshRecognition shiftValue ctrlValue altValue recordFree:true
            #continue
        )
        else if eventValue == #mousePoint then
        (
            local modifiersClear = not ctrlValue and not altValue
            if shiftValue and modifiersClear do
            (
                local pressFn = globalVars.get #MQDNativeV16PressPoint
                local pointValue = pressFn true
                if pointValue == undefined do pointValue = currentPoint()
                directFaceCommit clickPoint:pointValue resolveAtPress:true
                return #continue
            )
            refreshRecognition shiftValue ctrlValue altValue
            local canContextDelete = not shiftValue and ctrlValue and altValue
            canContextDelete = canContextDelete and (MayaQuadDrawR1.hoverLevel == #vertex or MayaQuadDrawR1.hoverLevel == #boundaryEdge or MayaQuadDrawR1.hoverLevel == #interiorEdge or MayaQuadDrawR1.hoverLevel == #face)
            local canCreatePoint = not shiftValue and modifiersClear and (hoverAllowsNativePointBuild MayaQuadDrawR1.hoverLevel)
            local delegateResult = #continue

            if canContextDelete then contextDeleteHovered()
            else if canCreatePoint then delegateResult = nativePointCommit eventValue shiftValue ctrlValue altValue
            else
            (
                statusText = "Click blocked: " + (MayaQuadDrawR1.hoverLevel as string)
                appendLog (statusText + " shift=" + (shiftValue as string) + " candidate=" + (MayaQuadDrawR3.candidateValid as string))
            )
            delegateResult
        )
        else #continue
    ),

    fn handleMove eventValue shiftValue ctrlValue altValue =
    (
        if not (canDispatch eventValue) do return #continue
        if swiftLoopPreviewActive and not (isSwiftLoopChord shiftValue ctrlValue altValue) do
            gentleSwiftLoopHandoff ("Move route shift=" + (shiftValue as string) + " ctrl=" + (ctrlValue as string) + " alt=" + (altValue as string))
        if not (isSwiftLoopChord shiftValue ctrlValue altValue) do swiftLoopSessionArmed = false

        if eventValue == #mouseAbort then
        (
            local nativeResult = #continue
            if moveGestureActive do try (nativeResult = PolyBPolyDrawMove eventValue (moveNativeShift moveStartLevel) (moveNativeCtrl moveStartLevel) altValue) catch()
            abortSession eventValue shiftValue ctrlValue altValue
            nativeResult
        )
        else if isSwiftLoopChord shiftValue ctrlValue altValue then
        (
            routePureCtrlToSwiftLoop eventValue shiftValue ctrlValue altValue
        )
        else if eventValue == #freeMove then
        (
            refreshRecognition shiftValue ctrlValue altValue recordFree:true
            if not ctrlValue and not altValue and moveLevelIsSupported MayaQuadDrawR1.hoverLevel then
                try (PolyBPolyDrawMove eventValue (moveNativeShift MayaQuadDrawR1.hoverLevel) (moveNativeCtrl MayaQuadDrawR1.hoverLevel) altValue) catch (#continue)
            else #continue
        )
        else if eventValue == #mouseMove then
        (
            local moveTick = timeStamp()
            if not moveGestureActive and not shiftValue and not ctrlValue and not altValue and canArmMove() do beginMoveGesture()
            if moveGestureActive then
            (
                moveMoveEvents += 1
                local nativeResult = #continue
                try (nativeResult = PolyBPolyDrawMove eventValue (moveNativeShift moveStartLevel) (moveNativeCtrl moveStartLevel) altValue)
                catch
                (
                    appendLog ("Move mouseMove exception=" + getCurrentException())
                    nativeResult = #continue
                )
                local elapsed = timeStamp()-moveTick
                if moveMoveEvents == 1 do moveBeginMs = elapsed
                if elapsed > movePeakMs do movePeakMs = elapsed
                nativeResult
            )
            else
            (
                statusText = "Drag blocked: press did not begin on a vertex, edge, or face"
                #continue
            )
        )
        else if eventValue == #mousePoint then
        (
            if moveGestureActive then
            (
                local nativeResult = #continue
                local exceptionText = "none"
                local releasedMoveLevel = moveStartLevel
                local releasedMoveIndex = moveStartIndex
                try (nativeResult = PolyBPolyDrawMove eventValue (moveNativeShift moveStartLevel) (moveNativeCtrl moveStartLevel) altValue)
                catch (exceptionText = getCurrentException())
                local moveSucceeded = finishMoveGesture nativeResult exceptionText
                refreshRecognition shiftValue ctrlValue altValue recordFree:true
                if not moveSucceeded and not shiftValue and not ctrlValue and not altValue then
                (
                    appendLog ("Zero-distance component click offered to native Build level=" + (releasedMoveLevel as string) + " index=" + (releasedMoveIndex as string))
                    local beforePointCommits = pointCommits
                    local recoveredResult = nativePointCommit eventValue false false false
                    if pointCommits > beforePointCommits do recoveredPointClicks += 1
                    recoveredResult
                )
                else nativeResult
            )
            else
            (
                local recoverAsPoint = not shiftValue and not ctrlValue and not altValue
                recoverAsPoint = recoverAsPoint and (canRecoverClick())
                if recoverAsPoint then
                (
                    appendLog ("Move-route mousePoint offered to point click " + (clickRecoveryDebug()))
                    local beforePointCommits = pointCommits
                    local recoveredResult = handleBuild eventValue shiftValue ctrlValue altValue
                    if pointCommits > beforePointCommits do recoveredPointClicks += 1
                    recoveredResult
                )
                else
                (
                    refreshRecognition shiftValue ctrlValue altValue
                    appendLog ("Move-route mousePoint blocked: no armed vertex drag; " + (clickRecoveryDebug()))
                    #continue
                )
            )
        )
        else #continue
    ),

    fn handleBorder eventValue shiftValue ctrlValue altValue =
    (
        if not (canDispatch eventValue) do return #continue
        if swiftLoopPreviewActive do
            gentleSwiftLoopHandoff ("Border route shift=" + (shiftValue as string) + " ctrl=" + (ctrlValue as string) + " alt=" + (altValue as string))
        swiftLoopSessionArmed = false

        if eventValue == #mouseAbort then
        (
            local nativeResult = #continue
            if borderGestureActive do try (nativeResult = PolyBPolyDrawBorder eventValue shiftValue ctrlValue altValue) catch()
            if relaxGestureActive do finishRelaxGesture true "mouseAbort"
            abortSession eventValue shiftValue ctrlValue altValue
            nativeResult
        )
        else if eventValue == #freeMove then
        (
            if shiftValue and not ctrlValue and not altValue then previewShiftAt (currentPoint())
            else refreshRecognition shiftValue ctrlValue altValue recordFree:true
            if MayaQuadDrawR1.hoverLevel == #boundaryEdge then
                try (PolyBPolyDrawBorder eventValue shiftValue ctrlValue altValue) catch (#continue)
            else #continue
        )
        else if eventValue == #mouseMove then
        (
            if relaxGestureActive then
            (
                performRelaxStep()
                #continue
            )
            else
            (
            if not borderGestureActive and not relaxReleasePending and shiftValue and not altValue and physicalShiftDown() do
            (
                local press = relaxPointer true
                if ctrlValue or not (fastRelaxHover press) do
                (
                    relaxHoverPoint = undefined
                    MayaQuadDrawR1.updateHover press true ctrlValue false false force:true
                    lastFreeHoverLevel = MayaQuadDrawR1.hoverLevel
                    lastFreeHoverIndex = MayaQuadDrawR1.hoverIndex
                    lastFreePoint = press
                    lastFreeTick = timeStamp()
                )
                if canArmBorder() then beginBorderGesture ctrlValue
                else if not ctrlValue and canArmRelax() do
                (
                    relaxReleasePending = true
                    if beginRelaxGesture() do performRelaxStep()
                    return #continue
                )
            )
            if borderGestureActive then
            (
                borderMoveEvents += 1
                local nativeResult = #continue
                try (nativeResult = PolyBPolyDrawBorder eventValue shiftValue ctrlValue altValue)
                catch
                (
                    appendLog ("Border mouseMove exception=" + getCurrentException())
                    nativeResult = #continue
                )
                nativeResult
            )
            else
            (
                statusText = "Shift drag blocked: start on an internal face for Relax or a boundary edge for Extend"
                #continue
            )
            )
        )
        else if eventValue == #mousePoint then
        (
            if relaxReleasePending then releaseRelax()
            else if borderGestureActive then
            (
                local nativeResult = #continue
                local exceptionText = "none"
                try (nativeResult = PolyBPolyDrawBorder eventValue shiftValue ctrlValue altValue)
                catch
                (
                    exceptionText = getCurrentException()
                )
                finishBorderGesture nativeResult exceptionText
                refreshRecognition shiftValue ctrlValue altValue recordFree:true
                nativeResult
            )
            else
            (
                local recoverAsFace = shiftValue and not ctrlValue and not altValue
                recoverAsFace = recoverAsFace and (canRecoverClick())
                if recoverAsFace then
                (
                    appendLog ("Border-route mousePoint offered to face click " + (clickRecoveryDebug()))
                    local beforeFaceCommits = directFaceCommits
                    local recoveredResult = handleBuild eventValue shiftValue ctrlValue altValue
                    if directFaceCommits > beforeFaceCommits do recoveredFaceClicks += 1
                    recoveredResult
                )
                else
                (
                    refreshRecognition shiftValue ctrlValue altValue preservePreview:true
                    MayaQuadDrawR3.clearCandidate "No valid face click or boundary drag"
                    appendLog ("Border-route mousePoint blocked: no armed boundary drag; " + (clickRecoveryDebug()))
                    #continue
                )
            )
        )
        else #continue
    ),

    fn captureLaunchState =
    (
        savedSelection = for currentNode in selection collect currentNode
        savedCommandPanelMode = try (getCommandPanelTaskMode()) catch (undefined)
        savedSubObjectLevel = try (subObjectLevel) catch (undefined)
        savedStackObject = if savedCommandPanelMode == #modify then (try (modPanel.getCurrentObject()) catch (undefined)) else undefined
        savedShowEndResult = try (showEndResult) catch (undefined)
        savedOwnerVertexTicks = try (ownerNode.vertexTicks) catch (undefined)
        savedPDDrawtype = try (PolyToolsUI.PDDrawtype) catch (undefined)
        savedPDAutoWeld = try (PolyToolsUI.PDAutoWeld) catch (undefined)
        savedPickObject = try (PBo_Pickobject) catch (undefined)
        savedPDTool = try (PolyToolsUI.PDTool) catch (0)
        launchStateCaptured = true
        appendLog ("launchState captured panel=" + (savedCommandPanelMode as string) +
            " subObject=" + (savedSubObjectLevel as string) + " vertexTicks=" + (savedOwnerVertexTicks as string) +
            " pdTool=" + (savedPDTool as string) + " drawType=" + (savedPDDrawtype as string))
        true
    ),

    fn restoreLaunchState reasonText restoreContext:true =
    (
        if not launchStateCaptured then false
        else
        (
            if restoreContext do
            (
                if savedPDDrawtype != undefined do try (PolyToolsUI.PDDrawtype = savedPDDrawtype) catch()
                if savedPDAutoWeld != undefined do try (PolyToolsUI.PDAutoWeld = savedPDAutoWeld) catch()
                try (PBo_Pickobject = savedPickObject) catch()
            )
            if isValidNode ownerNode and savedOwnerVertexTicks != undefined do try (ownerNode.vertexTicks = savedOwnerVertexTicks) catch()

            if restoreContext do
            (
            local validSavedSelection = #()
            for savedNode in savedSelection where isValidNode savedNode do append validSavedSelection savedNode
            try
            (
                local sameSelection = selection.count == validSavedSelection.count
                if sameSelection do for i=1 to validSavedSelection.count where selection[i] != validSavedSelection[i] do sameSelection=false
                if not sameSelection do
                    (if validSavedSelection.count > 0 then select validSavedSelection else clearSelection())
            )
            catch()

            if savedCommandPanelMode != undefined and getCommandPanelTaskMode() != savedCommandPanelMode do try (setCommandPanelTaskMode mode:savedCommandPanelMode) catch()
            if savedCommandPanelMode == #modify and savedStackObject != undefined and isValidNode ownerNode do
                try (if modPanel.getCurrentObject() != savedStackObject do modPanel.setCurrentObject savedStackObject node:ownerNode) catch()
            if savedCommandPanelMode == #modify and savedSubObjectLevel != undefined do try (if subObjectLevel != savedSubObjectLevel do subObjectLevel = savedSubObjectLevel) catch()
            if savedShowEndResult != undefined do try (if showEndResult != savedShowEndResult do showEndResult = savedShowEndResult) catch()
            )

            appendLog ("launchState restored reason=" + reasonText + " panel=" + (savedCommandPanelMode as string) +
                " subObject=" + (savedSubObjectLevel as string) + " vertexTicks=" + (savedOwnerVertexTicks as string))
            launchStateCaptured = false
            savedSelection = #()
            true
        )
    ),

    fn completeExit reasonText endNativeTrack:true restoreContext:true =
    (
        if exitInProgress do return false
        local ownedSession = active or trackerExpected or launchStateCaptured
        if not ownedSession do return lastExitSucceeded
        exitInProgress = true
        lastExitErrors = #()
        lastExitReason = reasonText
        local wasActive = active
        local commandOwned = ownsNativeCommand()
        -- Explicit stop restores launch UI only while we still own that edit
        -- context. Passive cleanup preserves the user's new stack/selection.
        local restoreOwnedContext = restoreContext and (sessionToken == 0 or (commandOwned and hasSessionContext()))
        local shouldEndNative = endNativeTrack and (sessionToken == 0 or commandOwned)
        -- Detach our session before invoking anything that can send host
        -- notifications. Mesh statistics and logging are optional diagnostics.
        active = false
        trackerExpected = false
        try (removeSessionCallbacks()) catch (recordExitError "session callbacks" (getCurrentException()))
        if relaxGestureActive do try (finishRelaxGesture true reasonText) catch (recordExitError "finishRelaxGesture" (getCurrentException()))
        if lastRelaxReport != "" do appendLog lastRelaxReport
        local beforeExitCounts = countsText()
        borderGestureActive = false
        borderLoopGesture = false
        borderStartEdge = 0
        moveGestureActive = false
        moveStartVertex = 0
        moveStartLevel = #none
        moveStartIndex = 0
        moveAffectedVerts = #{}
        swiftLoopSessionArmed = false
        swiftLoopPreviewActive = false
        relaxGestureActive = false
        relaxReleasePending = false
        relaxLastPoint = undefined

        try (unregisterRedrawViewsCallback MayaQuadDrawR6_DrawCallback) catch (recordExitError "redraw callback" (getCurrentException()))
        try (MayaQuadDrawR3.onToolStop refresh:false) catch (recordExitError "candidate stop" (getCurrentException()))
        try (MayaQuadDrawR1.onToolStop refresh:false) catch (recordExitError "recognizer stop" (getCurrentException()))

        local cancelRelaxFn = globalVars.get #MQDRelaxCancel
        if cancelRelaxFn != undefined do try (cancelRelaxFn()) catch (recordExitError "native Relax stop" (getCurrentException()))

        if shouldEndNative do
        (
            try
            (
                -- MQD owns the one PBStartTrack below. Do not run a second
                -- tool's shutdown (or restore another tool's vertex ticks).
                PBEndTrack()
            )
            catch
            (
                recordExitError "native tool stop" (getCurrentException())
                try (PBEndTrack()) catch (recordExitError "native tracker fallback" (getCurrentException()))
                try (PolyToolsUI.PDTool = 0) catch()
            )
        )

        -- Clear the owned PolyDraw button state without issuing another Max
        -- command. A replacement PolyDraw session retains its own UI state.
        if commandOwned or not (try (PBTrackGetToolActive()) catch (false)) do try
        (
            if PolyToolsUI.PDTool == 1 do
            (
                PolyToolsUI.PDTool = 0
                for i=1 to 12 do PolyToolsUI.PDButtons[i] = false
            )
        ) catch (recordExitError "PolyDraw button state" (getCurrentException()))

        local removeHookFn = globalVars.get #MQDNativeV15InputHookRemove
        if removeHookFn != undefined do try
        (
            if not removeHookFn() do recordExitError "input hook" "Removal returned false"
        )
        catch (recordExitError "input hook" (getCurrentException()))
        local invalidateVisibilityFn = globalVars.get #MQDNativeV16InvalidateVisibilityCache
        if invalidateVisibilityFn != undefined do try (invalidateVisibilityFn()) catch (recordExitError "visibility cache" (getCurrentException()))
        -- The explicitly opened settings window has its own lifetime. Ending
        -- a drawing session keeps its handle/position/parameters ready to use.
        try (restoreLaunchState reasonText restoreContext:restoreOwnedContext) catch (recordExitError "launch state" (getCurrentException()))

        statusText = "Exited"
        appendLog ("exit.complete reason=" + reasonText + " wasActive=" + (wasActive as string) +
            " nativeTrack=" + (if endNativeTrack then "ended" else "native-deferred") + " " + beforeExitCounts)
        ownerNode = undefined
        targetNode = undefined
        sessionBaseObject = undefined
        sessionToken = 0
        historyPending = false
        contextPending = false
        launchStateCaptured = false
        savedSelection = #()
        local localStateStopped = (try (not MayaQuadDrawR1.active and not MayaQuadDrawR3.active) catch (false))
        local nativeStopped = if shouldEndNative then (try (not PBTrackGetToolActive()) catch (false)) else true
        lastExitSucceeded = localStateStopped and nativeStopped and lastExitErrors.count == 0
        exitInProgress = false
        appendLog ("exit.result=" + (lastExitSucceeded as string) + " errors=" + (lastExitErrors.count as string))
        try (setNeedsRedraw()) catch()
        flushSessionNotes()
        lastExitSucceeded
    ),

    fn abortSession eventValue shiftValue ctrlValue altValue =
    (
        if not active then false
        else
        (
            appendLog ("abort points=" + (pointCommits as string) + " moves=" + (moveCommits as string) + " relax=" + (relaxStrokeCommits as string) + " directFaces=" + (directFaceCommits as string) + " triangleFills=" + (triangleFillCommits as string) + " extensions=" + (borderCommits as string) + " loopExtensions=" + (loopExtensionCommits as string) + " swiftLoops=" + (swiftLoopCommits as string) + " deletesV/E/F=" + (vertexDeleteCommits as string) + "/" + (edgeDeleteCommits as string) + "/" + (faceDeleteCommits as string) + " " + countsText())
            -- The native bridge ends PBStartTrack just after this delegate
            -- returns, avoiding re-entry into Max's current mouse dispatch.
            completeExit "mouseAbort" endNativeTrack:false
        )
    ),

    fn drawHud =
    (
        if active and relaxHoverPoint != undefined and physicalShiftDown() do
        (
            local p = [relaxHoverPoint.x,relaxHoverPoint.y,0]
            local r = MayaQuadDrawUIState.relaxRadius
            gw.setColor #line (color 100 235 214)
            gw.wPolyline (for unitPoint in relaxRing collect (p+unitPoint*r)) true
            gw.enlargeUpdateRect #whole
        )
        -- This callback is intentionally text-free.  It also closes the
        -- wrapper when another Max command has already ended PBStartTrack
        -- without sending a mouseAbort delegate back to Core.
        if active and trackerExpected do
        (
            -- Reattach while idle after Max changes the active viewport HWND.
            local viewId = viewport.activeViewport
            if viewId != lastInputView and not (moveGestureActive or borderGestureActive or relaxGestureActive or relaxReleasePending) do
            (
                local ready = globalVars.get #MQDNativeV16ViewportReady
                if (try (ready()) catch (false)) do
                (
                    lastInputView = viewId
                    lastFreeHoverLevel = #none
                    lastFreeHoverIndex = 0
                    lastFreeTick = 0
                    relaxHoverPoint = undefined
                    MayaQuadDrawR1.resetHover #none false
                    MayaQuadDrawR3.invalidateCaches "Drawing viewport changed"
                    MayaQuadDrawR3.shiftHeld = false
                )
            )
            local trackerStillActive = try (PBTrackGetToolActive()) catch (true)
            if not trackerStillActive do
            (
                appendLog "Tracker ended externally; completing MQD exit"
                onHostEvent sessionToken #context
            )
        )
        true
    ),

    fn prepare =
    (
        ownerNode = if selection.count == 1 then selection[1] else undefined
        targetNode = try (PBo_Pickobject) catch (undefined)
        isValidNode ownerNode and isValidNode targetNode and ownerNode != targetNode and
        (try (classOf ownerNode.baseObject == Editable_Poly) catch (false))
    ),

    fn start =
    (
        if not prepare() then
        (
            messageBox "Select one Editable Poly work mesh and keep a valid PolyDraw target surface picked." title:"MQD"
            false
        )
        else if not doesFileExist pluginPath then
        (
            messageBox "The MQD input bridge is missing. Reinstall the package." title:"MQD"
            false
        )
        else
        (
            initializeLog()
            local v16AlreadyRegistered = try ((globalVars.get #MQDNativeV16BridgeVersion) != undefined) catch (false)
            local legacyV15Registered = try ((globalVars.get #MQDNativeV15BridgeVersion) != undefined) catch (false)
            local loadResult = if v16AlreadyRegistered then true else if legacyV15Registered then false else (loadDllsFromDir (getFilenamePath pluginPath) (filenameFromPath pluginPath) forceLoad:true)
            local v16VersionFn = try (globalVars.get #MQDNativeV16BridgeVersion) catch (undefined)
            local surfaceHitFn = try (globalVars.get #MQDNativeV16SurfaceHit) catch (undefined)
            local visibilityFilterFn = try (globalVars.get #MQDNativeV16FilterVisibleCandidateIds) catch (undefined)
            local surfaceIdsFn = try (globalVars.get #MQDNativeV16FilterSurfaceIds) catch (undefined)
            local stepBuildIdsFn = try (globalVars.get #MQDNativeV16FilterStepBuildIds) catch (undefined)
            local prepareFaceFn = try (globalVars.get #MQDNativeV16PrepareStepBuildFace) catch (undefined)
            local strictCommitFn = try (globalVars.get #MQDNativeV16CommitStepBuildFace) catch (undefined)
            local stepBuildSourceFn = try (globalVars.get #MQDNativeV16FilterStepBuildSourceIds) catch (undefined)
            local safeCreateFn = try (globalVars.get #MQDNativeV16CreateFaceSafe) catch (undefined)
            local invalidateVisibilityFn = try (globalVars.get #MQDNativeV16InvalidateVisibilityCache) catch (undefined)
            local versionFn = try (globalVars.get #MQDNativeV15BridgeVersion) catch (undefined)
            local setDelegatesFn = try (globalVars.get #MQDNativeV15SetDelegates) catch (undefined)
            local trackFn = try (globalVars.get #MQDNativeV15TrackPrimitive) catch (undefined)
            local countFn = try (globalVars.get #MQDNativeV15TrackCount) catch (undefined)
            local resetFn = try (globalVars.get #MQDNativeV15TrackReset) catch (undefined)
            local removeHookFn = try (globalVars.get #MQDNativeV15InputHookRemove) catch (undefined)
            local setMoveHintFn = try (globalVars.get #MQDNativeV15SetMoveHint) catch (undefined)
            local shiftDownFn = try (globalVars.get #MQDNativeV15ShiftDown) catch (undefined)
            local relaxPointerFn = try (globalVars.get #MQDNativeRelaxPointer) catch (undefined)
            local relaxBeginFn = try (globalVars.get #MQDRelaxBegin) catch (undefined)
            local relaxStepFn = try (globalVars.get #MQDRelaxStep) catch (undefined)
            local relaxEndFn = try (globalVars.get #MQDRelaxEnd) catch (undefined)
            local relaxCancelFn = try (globalVars.get #MQDRelaxCancel) catch (undefined)
            local relaxStatusFn = try (globalVars.get #MQDRelaxStatus) catch (undefined)
            local registrationReady = v16VersionFn != undefined and surfaceHitFn != undefined and visibilityFilterFn != undefined and invalidateVisibilityFn != undefined
            registrationReady = registrationReady and surfaceIdsFn != undefined and safeCreateFn != undefined and stepBuildIdsFn != undefined and prepareFaceFn != undefined
            registrationReady = registrationReady and strictCommitFn != undefined and stepBuildSourceFn != undefined
            registrationReady = registrationReady and versionFn != undefined and setDelegatesFn != undefined and trackFn != undefined and countFn != undefined and resetFn != undefined and removeHookFn != undefined and setMoveHintFn != undefined and shiftDownFn != undefined
            registrationReady = registrationReady and relaxPointerFn != undefined and relaxBeginFn != undefined and relaxStepFn != undefined and relaxEndFn != undefined and relaxCancelFn != undefined and relaxStatusFn != undefined
            -- A session with old loaded DLLs must not mix evaluated-mesh and
            -- base-object adapters. Restart is required to activate new DLLs.
            registrationReady = registrationReady and (try (v16VersionFn() == "0.17.15-max2024-v16-interaction" and (globalVars.get #MQDRelaxHover) != undefined) catch (false))
            for entry in #(#MQDNativeV16Pick,#MQDNativeV16PreviewData,#MQDNativeV16HoleTriples,#MQDNativeV16QuadHole,#MQDNativeV16CheckSides,#MQDNativeV16DrawPreviewPoints,#MQDNativeV16ViewportReady,#MQDNativeV16PressPoint,#MQDNativeV16ClaimMove) do
                registrationReady = registrationReady and (try ((globalVars.get entry) != undefined) catch (false))

            appendLog ("plugin.load=" + (loadResult as string))
            appendLog ("bridge.reused=" + (v16AlreadyRegistered as string))
            appendLog ("registry.v16 version=" + (v16VersionFn as string) + " surface=" + (surfaceHitFn as string) + " visibility=" + (visibilityFilterFn as string) + " invalidate=" + (invalidateVisibilityFn as string))
            appendLog ("registry.v15.compat version=" + (versionFn as string) + " set=" + (setDelegatesFn as string) + " track=" + (trackFn as string) + " count=" + (countFn as string) + " reset=" + (resetFn as string) + " remove=" + (removeHookFn as string) + " moveHint=" + (setMoveHintFn as string))
            appendLog ("registry.v21 nativeStrokeRelax=" + (relaxStepFn as string) + " status=" + (relaxStatusFn as string))

            if not registrationReady then
            (
                local registrationMessage = if legacyV15Registered and not v16AlreadyRegistered then
                    "NativeBridge V15 is already loaded in this Max session.\n\nRestart this same Max installation once so V16 can replace it safely. No viewport action was started."
                else
                    "The MQD native modules could not be registered.\n\nNo viewport action was started.\nReinstall the package or inspect the MQD log."
                messageBox registrationMessage title:"MQD registration"
                false
            )
            else
            (
            captureLaunchState()
            local versionText = v16VersionFn()
            appendLog ("plugin.version=" + versionText)
            try (invalidateVisibilityFn()) catch (appendLog ("visibility.cache.invalidate.exception=" + getCurrentException()))

            try (if PBTrackGetToolActive() do PBEndTrack()) catch()
            try (PolyToolsUI.PolyDrawSettings()) catch()
            if PolyToolsUI.PDTool != 0 do try (PolyBoost.ToolToggle 1 PolyToolsUI.PDTool false) catch (try (PBEndTrack()) catch())

            try (PolyToolsUI.PDDrawtype = 2) catch()
            try (PolyToolsUI.PDAutoWeld = true) catch()
            try (PBo_Pickobject = targetNode) catch()
            -- prepare() already binds the sole selected object. Avoid a
            -- redundant select/rebuild of the same modifier-panel UI.
            if getCommandPanelTaskMode() != #modify do max modify mode
            if modPanel.getCurrentObject() != ownerNode.baseObject do modPanel.setCurrentObject ownerNode.baseObject node:ownerNode
            -- An ordinary Editable Poly entered at object level can stay
            -- there. A stack needs Max's vertex-level control cage. Preserve
            -- an existing vertex-level edit without toggling through level 0.
            drawingLevel = if ownerNode.modifiers.count == 0 and subObjectLevel == 0 then 0 else 1
            if ownerNode.modifiers.count > 0 and not showEndResult do showEndResult = true
            -- PolyDrawStart 1 would start Autodesk Build and initialize the
            -- same surface twice. Bind it once for the shared input tracker.
            local readySurface = try (PolyBDrawNodeInit targetNode; true) catch (false)
            if subObjectLevel != drawingLevel do try (subObjectLevel = drawingLevel) catch()
            if not readySurface or subObjectLevel != drawingLevel do
            (
                completeExit "Drawing context unavailable" endNativeTrack:false
                return false
            )
            -- At vertex level Max draws the editable control cage itself.
            -- Node-level ticks would additionally mark the subdivided output.
            try (ownerNode.vertexTicks = (ownerNode.modifiers.count == 0)) catch()
            try (PolyToolsUI.PDTool = 1) catch()

            if not MayaQuadDrawR1.prepare() then
            (
                appendLog "R1.prepare=false"
                completeExit "recognizer prepare failed" endNativeTrack:true
                false
            )
            else
            (
                pointCommits = 0
                moveCommits = 0
                edgeMoveCommits = 0
                faceMoveCommits = 0
                autoWeldCommits = 0
                lastWeldTarget = 0
                lastMoveTimings = #()
                syncAutoWeldSettings()
                recoveredPointClicks = 0
                recoveredFaceClicks = 0
                directFaceCommits = 0
                triangleFillCommits = 0
                borderCommits = 0
                loopExtensionCommits = 0
                swiftLoopCommits = 0
                swiftLoopSessionArmed = false
                swiftLoopPreviewActive = false
                swiftLoopHandoffs = 0
                vertexDeleteCommits = 0
                edgeDeleteCommits = 0
                faceDeleteCommits = 0
                relaxGestureActive = false
                relaxReleasePending = false
                relaxLastPoint = undefined
                relaxMoveEvents = 0
                relaxChangedSteps = 0
                relaxStrokeCommits = 0
                lastRelaxReport = ""
                relaxHoverPoint = undefined
                moveGestureActive = false
                moveStartVertex = 0
                moveStartLevel = #none
                moveStartIndex = 0
                moveAffectedVerts = #{}
                borderGestureActive = false
                borderLoopGesture = false
                borderStartEdge = 0
                trackerExpected = false
                lastFreeHoverLevel = #none
                lastFreeHoverIndex = 0
                lastInputView = viewport.activeViewport
                statusText = "Ready"
                MayaQuadDrawR1.onToolStart refresh:false
                MayaQuadDrawR3.onToolStart refresh:false
                try (unregisterRedrawViewsCallback MayaQuadDrawR6_DrawCallback) catch()
                registerRedrawViewsCallback MayaQuadDrawR6_DrawCallback

                local delegatesReady = setDelegatesFn MayaQuadDrawR6_BuildDelegate MayaQuadDrawR6_MoveDelegate MayaQuadDrawR6_BorderDelegate MayaQuadDrawR6_OptimizerDelegate
                local hookReady = resetFn()
                appendLog ("v15.inputHook.ready=" + (hookReady as string))
                if not hookReady then
                (
                    completeExit "input hook unavailable" endNativeTrack:true
                    messageBox "MQD could not attach its input listener to the active viewport. No modeling tool was started." title:"MQD"
                    return false
                )
                active = true
                appendLog ("started delegates=" + (delegatesReady as string) + " " + countsText())
                local started = try (PBStartTrack trackFn; PBTrackGetToolActive()) catch (false)
                if not started do
                (
                    completeExit "Tracking unavailable" endNativeTrack:true
                    return false
                )
                trackerExpected = true
                sessionBaseObject = ownerNode.baseObject
                local beginSessionFn = globalVars.get #MQDNativeV16SessionBegin
                sessionToken = beginSessionFn()
                historyPending = false
                contextPending = false
                if sessionToken == 0 do
                (
                    completeExit "session observer unavailable" endNativeTrack:true
                    return false
                )
                try (installSessionCallbacks()) catch
                (
                    recordExitError "session observer install" (getCurrentException())
                    completeExit "session observer install failed" endNativeTrack:true
                    return false
                )
                appendLog ("tracker.active=" + (PBTrackGetToolActive() as string))
                -- Settings are opened explicitly through the MQD Settings action.
                setNeedsRedraw()
                true
            )
            )
        )
    ),

    fn stopManual =
    (
        completeExit "manualStop" endNativeTrack:true
    )
)

MayaQuadDrawR6 = MayaQuadDrawR6State()

fn MayaQuadDrawR6_DrawCallback =
(
    global MayaQuadDrawR6
    if MayaQuadDrawR6 != undefined do MayaQuadDrawR6.drawHud()
)

fn MayaQuadDrawR6_BuildDelegate eventValue shiftValue ctrlValue altValue =
(
    global MayaQuadDrawR6
    MayaQuadDrawR6.handleBuild eventValue shiftValue ctrlValue altValue
)

fn MayaQuadDrawR6_MoveDelegate eventValue shiftValue ctrlValue altValue =
(
    global MayaQuadDrawR6
    MayaQuadDrawR6.handleMove eventValue shiftValue ctrlValue altValue
)

fn MayaQuadDrawR6_BorderDelegate eventValue shiftValue ctrlValue altValue =
(
    global MayaQuadDrawR6
    MayaQuadDrawR6.handleBorder eventValue shiftValue ctrlValue altValue
)

fn MayaQuadDrawR6_OptimizerDelegate eventValue shiftValue ctrlValue altValue =
(
    global MayaQuadDrawR6
    if eventValue == #mouseAbort then
    (
        MayaQuadDrawR6.abortSession eventValue shiftValue ctrlValue altValue
        false
    )
    else #continue
)

fn MayaQuadDrawR6_Start =
(
    global MayaQuadDrawR6
    if MayaQuadDrawR6.active then true else MayaQuadDrawR6.start()
)

fn MayaQuadDrawR6_Stop =
(
    global MayaQuadDrawR6
    if MayaQuadDrawR6 != undefined then MayaQuadDrawR6.stopManual() else true
)

format "MQD 1.2.0 runtime loaded. Run MayaQuadDrawR6_Start().\n"


