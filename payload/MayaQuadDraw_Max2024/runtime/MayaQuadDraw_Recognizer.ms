/*
    Maya Quad Draw - Round 1 read-only recognition lab for 3ds Max 2024.

    Positive contract:
    - Classify work-mesh vertex, boundary edge, interior edge, face,
      blank picked-surface area, and outside-surface area.
    - Draw a viewport-only preview and write compact state-change logs.
    - Preserve geometry and component selections exactly as they are.
*/

global MayaQuadDrawR1
global MayaQuadDrawR1Tool
global MayaQuadDrawR1_DrawCallback
global MayaQuadDrawR1_Start
global MayaQuadDrawR1_Stop
global MayaQuadDrawR1_Toggle
global PolyToolsUI
global PBo_Pickobject
global MayaQuadDrawRootPath

try
(
    if MayaQuadDrawR1 != undefined and MayaQuadDrawR1.active do stopTool MayaQuadDrawR1Tool
)
catch()

try (unregisterRedrawViewsCallback MayaQuadDrawR1_DrawCallback) catch()

struct MayaQuadDrawR1State
(
    active = false,
    ownerNode = undefined,
    targetNode = undefined,

    drawType = 2,
    offset = 0.0,
    distanceType = 1,
    weldDistance = 10.0,

    hoverLevel = #none,
    hoverIndex = 0,
    hoverWorld = [0,0,0],
    hoverWorldPoints = #(),
    hoverViewPoint = [0,0],
    shiftDown = false,

    lastTick = 0,
    traceHover = false,
    lastStateKey = "",
    statusText = "Not started",
    logPath = MayaQuadDrawRootPath + "logs\\MayaQuadDraw_Recognizer.log",

    fn isSupportedNode n =
    (
        isValidNode n and (try (classOf n.baseObject == Editable_Poly) catch (false))
    ),

    fn stateName level =
    (
        case level of
        (
            #vertex: "VERTEX"
            #boundaryEdge: "BOUNDARY EDGE"
            #interiorEdge: "INTERIOR EDGE"
            #face: "FACE"
            #surfaceBlank: "SURFACE BLANK"
            #outsideSurface: "OUTSIDE SURFACE"
            default: "NONE"
        )
    ),

    fn initializeLog =
    (
        local stream = undefined
        try (stream = createFile logPath) catch (stream = undefined)
        if stream != undefined do
        (
            format "MQD R1 READ-ONLY RECOGNITION\r\n" to:stream
            format "State changes only. Geometry commands are disabled.\r\n" to:stream
            close stream
        )
        true
    ),

    fn appendLog textValue =
    (
        local stream = undefined
        local written = false
        try
        (
            stream = openFile logPath mode:"a"
            if stream != undefined do
            (
                format "%\r\n" textValue to:stream
                written = true
            )
        )
        catch()
        if stream != undefined do try (close stream) catch()
        written
    ),

    fn recordStateIfChanged =
    (
        if not traceHover do return true
        local key = (hoverLevel as string) + ":" + (hoverIndex as string) + ":shift=" + (shiftDown as string)
        if key != lastStateKey do (lastStateKey = key; appendLog key)
        true
    ),

    fn resetHover levelValue shiftValue =
    (
        hoverLevel = levelValue
        hoverIndex = 0
        hoverWorld = [0,0,0]
        hoverWorldPoints = #()
        shiftDown = shiftValue
        statusText = stateName levelValue
        recordStateIfChanged()
        true
    ),

    fn setHover levelValue indexValue worldPoint worldPoints shiftValue =
    (
        hoverLevel = levelValue
        hoverIndex = indexValue
        hoverWorld = worldPoint
        hoverWorldPoints = worldPoints
        shiftDown = shiftValue
        statusText = (stateName levelValue) + (if indexValue > 0 then (" " + indexValue as string) else "")
        recordStateIfChanged()
        true
    ),

    fn syncSharedState =
    (
        try (drawType = PolyToolsUI.PDDrawtype) catch (drawType = 2)
        try (offset = PolyToolsUI.PDOffset) catch (offset = 0.0)
        try (distanceType = PolyToolsUI.PDDistanceType) catch (distanceType = 1)
        try (weldDistance = PolyToolsUI.PDDistance) catch (weldDistance = 10.0)
        try
        (
            targetNode = if isValidNode PBo_Pickobject then PBo_Pickobject else undefined
        )
        catch (targetNode = undefined)
        true
    ),

    fn prepare =
    (
        lastStateKey = ""
        syncSharedState()

        if selection.count != 1 then
        (
            ownerNode = undefined
            statusText = "Select exactly one Editable Poly work mesh"
            format "MQD R1: %\n" statusText
            false
        )
        else
        (
            ownerNode = selection[1]
            if not isSupportedNode ownerNode then
            (
                ownerNode = undefined
                statusText = "Selected work object must be Editable Poly"
                format "MQD R1: %\n" statusText
                false
            )
            else if not isValidNode targetNode then
            (
                statusText = "The picked PolyDraw surface is missing"
                format "MQD R1: %\n" statusText
                false
            )
            else if targetNode == ownerNode then
            (
                statusText = "Work mesh and picked surface must be separate nodes"
                format "MQD R1: %\n" statusText
                false
            )
            else
            (
                statusText = "Ready"
                true
            )
        )
    ),

    fn getWorldVertex nodeValue vertexIndex =
    (
        local result = undefined
        try (in coordsys world (result = polyOp.getVert nodeValue.baseObject vertexIndex node:nodeValue)) catch (result = undefined)
        result
    ),

    fn surfaceHitAt p =
    (
        if not isValidNode targetNode then undefined
        else
        (
            local hitFn = try (globalVars.get #MQDNativeV16SurfaceHit) catch (undefined)
            local hit = if hitFn == undefined then undefined else (try (hitFn targetNode p.x p.y offset) catch (undefined))
            if hit == undefined then undefined else ray hit[1] hit[2]
        )
    ),

    fn surfaceLayerIds ids =
    (
        local filterFn = try (globalVars.get #MQDNativeV16FilterSurfaceIds) catch (undefined)
        if filterFn == undefined or not isValidNode ownerNode or not isValidNode targetNode then #{}
        else
        (
            local layerTolerance = amax 0.001 ((abs offset) * 1.5)
            local result = try (filterFn ownerNode targetNode ids layerTolerance) catch (undefined)
            if result == undefined then #{} else result as bitarray
        )
    ),

    -- The native query uses Max's rounded viewport coordinates. No timed
    -- hover throttle: the component ID and pointer always belong to one sample.
    fn updateHover p shiftValue ctrlDown altDown middleDown force:false =
    (
        if not active do return false
        if middleDown or altDown do return true
        lastTick = timeStamp()
        hoverViewPoint = p
        syncSharedState()
        if not (isSupportedNode ownerNode) or not (isValidNode targetNode) do
        (
            resetHover #none shiftValue
            setNeedsRedraw()
            return false
        )
        local pick = try (globalVars.get #MQDNativeV16Pick) catch (undefined)
        local threshold = if distanceType == 1 then amax 6.0 (amin 14.0 weldDistance) else 10.0
        local hit = try (pick ownerNode targetNode p.x p.y threshold offset 0) catch (undefined)
        if hit == undefined do
        (
            resetHover #none shiftValue
            setNeedsRedraw()
            return false
        )
        if hit[1] > 0 then
        (
            local levelValue = #(#vertex,#boundaryEdge,#interiorEdge,#face)[hit[1]]
            local center = [0,0,0]
            for pointValue in hit[3] do center += pointValue
            setHover levelValue hit[2] (center/hit[3].count) hit[3] shiftValue
        )
        else
        (
            local surfaceHit = surfaceHitAt p
            if surfaceHit != undefined then setHover #surfaceBlank 0 surfaceHit.pos #(surfaceHit.pos) shiftValue
            else resetHover #outsideSurface shiftValue
        )
        setNeedsRedraw()
        true
    ),

    fn recordMousePoint clickNo p shiftValue ctrlDown altDown =
    (
        hoverViewPoint = p
        local line = "mousePoint=" + (clickNo as string) + " shift=" + (shiftValue as string) + " readOnly=true"
        appendLog line
        format "MQD R1: %\n" line
        redrawViews()
        true
    ),

    fn drawViewport =
    (
        if active and hoverLevel != #none and hoverLevel != #outsideSurface do
        (
            gw.setTransform (matrix3 1)

            case hoverLevel of
            (
                #vertex:
                (
                    gw.marker hoverWorld #bigBox color:(color 40 220 255)
                )
                #boundaryEdge:
                (
                    if hoverWorldPoints.count == 2 do
                    (
                        gw.setColor #line (color 255 155 35)
                        gw.polyline hoverWorldPoints false
                        gw.marker hoverWorldPoints[1] #bigBox color:(color 255 155 35)
                        gw.marker hoverWorldPoints[2] #bigBox color:(color 255 155 35)
                    )
                )
                #interiorEdge:
                (
                    if hoverWorldPoints.count == 2 do
                    (
                        gw.setColor #line (color 220 80 255)
                        gw.polyline hoverWorldPoints false
                        gw.marker hoverWorldPoints[1] #bigBox color:(color 220 80 255)
                        gw.marker hoverWorldPoints[2] #bigBox color:(color 220 80 255)
                    )
                )
                #face:
                (
                    if hoverWorldPoints.count >= 3 do
                    (
                        gw.setColor #line (color 60 130 255)
                        gw.polyline hoverWorldPoints true
                    )
                )
                #surfaceBlank:
                (
                    gw.marker hoverWorld #circle color:(color 80 255 120)
                )
            )

            gw.enlargeUpdateRect #whole
        )
        true
    ),

    fn onToolStart refresh:true =
    (
        active = true
        lastTick = 0
        lastStateKey = ""
        if traceHover do initializeLog()
        resetHover #none false
        statusText = "Active - read-only recognition"
        try (unregisterRedrawViewsCallback MayaQuadDrawR1_DrawCallback) catch()
        registerRedrawViewsCallback MayaQuadDrawR1_DrawCallback
        if refresh do completeRedraw()
        if traceHover do appendLog ("started work=" + ownerNode.name + " target=" + targetNode.name)
        true
    ),

    fn onToolStop refresh:true =
    (
        active = false
        try (unregisterRedrawViewsCallback MayaQuadDrawR1_DrawCallback) catch()
        hoverLevel = #none
        hoverIndex = 0
        hoverWorldPoints = #()
        hoverWorld = [0,0,0]
        hoverViewPoint = [0,0]
        lastTick = 0
        lastStateKey = ""
        ownerNode = undefined
        targetNode = undefined
        statusText = "Stopped"
        if traceHover do appendLog "stopped=true"
        if refresh do setNeedsRedraw()
        true
    )
)

MayaQuadDrawR1 = MayaQuadDrawR1State()

fn MayaQuadDrawR1_DrawCallback =
(
    if MayaQuadDrawR1 != undefined do MayaQuadDrawR1.drawViewport()
)

tool MayaQuadDrawR1Tool prompt:"MQD R1 read-only recognition; RMB or Esc exits"
(
    on start do
    (
        global MayaQuadDrawR1
        MayaQuadDrawR1.onToolStart()
    )

    on freeMove do
    (
        global MayaQuadDrawR1
        MayaQuadDrawR1.updateHover viewPoint shiftKey ctrlKey altKey mButton
    )

    on mouseMove clickNo do
    (
        global MayaQuadDrawR1
        MayaQuadDrawR1.updateHover viewPoint shiftKey ctrlKey altKey mButton
    )

    on mousePoint clickNo do
    (
        global MayaQuadDrawR1
        MayaQuadDrawR1.recordMousePoint clickNo viewPoint shiftKey ctrlKey altKey
    )

    on mouseAbort clickNo do
    (
        #stop
    )

    on stop do
    (
        global MayaQuadDrawR1
        MayaQuadDrawR1.onToolStop()
    )
)

fn MayaQuadDrawR1_Start =
(
    if MayaQuadDrawR1.active then true
    else if MayaQuadDrawR1.prepare() then
    (
        startTool MayaQuadDrawR1Tool prompt:"MQD R1 read-only recognition; RMB or Esc exits"
        true
    )
    else false
)

fn MayaQuadDrawR1_Stop =
(
    if MayaQuadDrawR1 != undefined and MayaQuadDrawR1.active do
    (
        try (stopTool MayaQuadDrawR1Tool) catch (MayaQuadDrawR1.onToolStop())
    )
    true
)

fn MayaQuadDrawR1_Toggle =
(
    if MayaQuadDrawR1.active then MayaQuadDrawR1_Stop() else MayaQuadDrawR1_Start()
)

format "MQD R1 read-only recognizer loaded. Run MayaQuadDrawR1_Start().\n"
