/*
    Maya Quad Draw - Round 16 candidate preview with native Painter handoff.

    Native Step Build rules plus MQD's read-only preview/occlusion adapter:
    - Prefer a unique enclosed rim, then the nearest four Step Build sources.
    - Validate boundary eligibility after selection. Invalid means no preview.
    - Shift candidates use Max Step Build's facing boundary-face domain plus
      loose points. Basic picking and obstacle geometry remain independent.
    - Existing faces and candidate cycles using an already two-sided edge are rejected.
    - Candidate geometry remains viewport-only; no face command is called.
    - Shift-hover on a dot, open edge, or blank area selects a possible face.
    - Preview prepares the exact final cycle; click revalidates that same cycle.
    - The quad path has no combination scoring, sticky override or substitution.
    - A closed three-edge boundary hole previews as a purple triangle.
    - General loose three-point triangle creation remains disabled.
    - A possible quad remains simple, convex and locally coherent.
    - Folded, lamina-like, diagonal-spanning, edge-crossing and inconsistent
      winding candidates are rejected before preview and again before commit.
*/

global MayaQuadDrawR1
global MayaQuadDrawR1Tool
global MayaQuadDrawR1_DrawCallback
global MayaQuadDrawR3
global MayaQuadDrawR3Tool
global MayaQuadDrawR3_DrawCallback
global MayaQuadDrawR3_Start
global MayaQuadDrawR3_Stop

try
(
    if MayaQuadDrawR3 != undefined and MayaQuadDrawR3.active do stopTool MayaQuadDrawR3Tool
)
catch()
try (unregisterRedrawViewsCallback MayaQuadDrawR3_DrawCallback) catch()

global MayaQuadDrawRootPath

fileIn (MayaQuadDrawRootPath + "runtime\\MayaQuadDraw_Recognizer.ms")

struct MayaQuadDrawR3State
(
    active = false,
    shiftHeld = false,
    candidateValid = false,
    candidateKind = #none,
    candidateVerts = #(),
    candidateWorld = #(),
    candidateScreen = #(),
    candidateOwner = undefined,
    candidateTarget = undefined,
    candidateViewTM = undefined,
    candidateViewSize = undefined,
    candidateTime = undefined,
    candidateViewId = 0,
    candidateIsHole = false,
    quadSourceIds = #(),
    quadSourceScreen = #(),
    visibleIds = #(),
    visibleWorld = #(),
    visibleScreen = #(),
    eligibleIds = #(),
    eligibleWorld = #(),
    eligibleScreen = #(),
    eligibleKinds = #(),
    blockedIds = #(),
    blockedWorld = #(),
    previewStatus = "Shift is up",
    lastPreviewKey = "",
    tracePreview = false,
    candidateRadiusFactor = 0.20,
    candidatePoolLimit = 10,
    candidateOutlineTolerance = 42.0,
    lastValidationReason = "Not checked",
    logPath = MayaQuadDrawRootPath + "logs\\MayaQuadDraw_Current.log",

    fn initializeLog =
    (
        local stream = createFile logPath
        format "MQD R16 NATIVE PAINTER\r\n" to:stream
        format "Shift hover accepts loose/boundary vertices, open edges, and blank surface.\r\n" to:stream
        format "Quad policy: one nearest-four set; invalid means no candidate, with no fallback substitution.\r\n" to:stream
        format "Preview owns the prepared cycle; click revalidates without replacing it.\r\n" to:stream
        format "Purple triangle requires one closed three-edge boundary hole; arbitrary three-dot triangles stay disabled.\r\n" to:stream
        format "Guard: valid local face, no swallowed vertex, no crossing edge, no occupied diagonal, consistent winding.\r\n" to:stream
        close stream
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

    fn idArrayText values =
    (
        local result = ""
        for arrayIndex = 1 to values.count do
        (
            if arrayIndex > 1 do result += ","
            result += values[arrayIndex] as string
        )
        result
    ),

    fn candidateIdText = idArrayText candidateVerts,

    fn recordPreviewIfChanged =
    (
        if not tracePreview do return true
        local key = if candidateValid then ("candidate=" + (candidateKind as string) + ":" + candidateIdText()) else ("clear=" + previewStatus)
        key += " blockedCount=" + (blockedIds.count as string)
        if key != lastPreviewKey do (lastPreviewKey = key; appendLog key)
        true
    ),

    fn clearCandidate reasonValue =
    (
        candidateValid = false
        candidateKind = #none
        candidateVerts = #()
        candidateWorld = #()
        candidateScreen = #()
        candidateOwner = undefined
        candidateTarget = undefined
        candidateViewTM = undefined
        candidateViewSize = undefined
        candidateTime = undefined
        candidateViewId = 0
        candidateIsHole = false
        previewStatus = reasonValue
        recordPreviewIfChanged()
        true
    ),

    fn invalidateCaches reasonValue =
    (
        clearCandidate reasonValue
        quadSourceIds = #()
        quadSourceScreen = #()
        visibleIds = #()
        visibleWorld = #()
        visibleScreen = #()
        eligibleIds = #()
        eligibleWorld = #()
        eligibleScreen = #()
        eligibleKinds = #()
        blockedIds = #()
        blockedWorld = #()
        true
    ),

    fn getWorldVertex nodeValue vertexIndex =
    (
        local result = undefined
        try (in coordsys world (result = polyOp.getVert nodeValue.baseObject vertexIndex node:nodeValue)) catch (result = undefined)
        result
    ),

    fn rememberCandidate hole:false =
    (
        candidateOwner = MayaQuadDrawR1.ownerNode
        candidateTarget = MayaQuadDrawR1.targetNode
        candidateViewTM = copy (viewport.getTM())
        candidateViewSize = getViewSize()
        candidateTime = currentTime
        candidateViewId = viewport.activeViewport
        candidateIsHole = hole
        true
    ),

    fn sameViewTransform snapshotValue =
    (
        if snapshotValue == undefined then false
        else
        (
            local currentValue = viewport.getTM()
            snapshotValue.row1 == currentValue.row1 and snapshotValue.row2 == currentValue.row2 and
                snapshotValue.row3 == currentValue.row3 and snapshotValue.row4 == currentValue.row4
        )
    ),

    fn distanceSq2D a b =
    (
        local dx = a.x-b.x
        local dy = a.y-b.y
        dx*dx + dy*dy
    ),

    fn segmentDistanceSq2D p a b =
    (
        local abx = b.x-a.x
        local aby = b.y-a.y
        local lengthSq = abx*abx + aby*aby
        if lengthSq < 0.000001 then distanceSq2D p a
        else
        (
            local t = ((p.x-a.x)*abx + (p.y-a.y)*aby)/lengthSq
            if t < 0.0 then t = 0.0
            if t > 1.0 then t = 1.0
            local q = [a.x+abx*t,a.y+aby*t]
            distanceSq2D p q
        )
    ),

    fn pointInPolygon2D p points =
    (
        if points.count < 3 then false
        else
        (
            local inside = false
            local previousIndex = points.count
            for currentIndex = 1 to points.count do
            (
                local currentPoint = points[currentIndex]
                local previousPoint = points[previousIndex]
                if ((currentPoint.y > p.y) != (previousPoint.y > p.y)) do
                (
                    local denominator = previousPoint.y-currentPoint.y
                    if abs denominator < 0.000001 then denominator = 0.000001
                    local crossingX = (previousPoint.x-currentPoint.x)*(p.y-currentPoint.y)/denominator + currentPoint.x
                    if p.x < crossingX do inside = not inside
                )
                previousIndex = currentIndex
            )
            inside
        )
    ),

    fn cross2D a b c =
    (
        (b.x-a.x)*(c.y-a.y) - (b.y-a.y)*(c.x-a.x)
    ),

    fn pointInTriangleStrict2D p a b c epsilonValue =
    (
        local c1 = cross2D a b p
        local c2 = cross2D b c p
        local c3 = cross2D c a p
        local allPositive = c1 > epsilonValue and c2 > epsilonValue and c3 > epsilonValue
        local allNegative = c1 < -epsilonValue and c2 < -epsilonValue and c3 < -epsilonValue
        allPositive or allNegative
    ),

    fn quadHasInteriorVertex2D points =
    (
        if points.count != 4 then true
        else
        (
            local inside = false
            for pointIndex = 1 to 4 while not inside do
            (
                local otherPoints = #()
                for otherIndex = 1 to 4 where otherIndex != pointIndex do append otherPoints points[otherIndex]
                if pointInTriangleStrict2D points[pointIndex] otherPoints[1] otherPoints[2] otherPoints[3] 0.01 do inside = true
            )
            inside
        )
    ),

    fn strictConvexQuad2D points =
    (
        if points.count != 4 then false
        else
        (
            local valid = true
            local windingSign = 0
            for pointIndex = 1 to 4 while valid do
            (
                local nextIndex = if pointIndex == 4 then 1 else pointIndex+1
                local nextNextIndex = if nextIndex == 4 then 1 else nextIndex+1
                local turnValue = cross2D points[pointIndex] points[nextIndex] points[nextNextIndex]
                if abs turnValue < 10.0 then valid = false
                else
                (
                    local currentSign = if turnValue > 0.0 then 1 else -1
                    if windingSign == 0 then windingSign = currentSign
                    else if currentSign != windingSign do valid = false
                )
            )
            valid
        )
    ),

    fn coherentQuad3D points =
    (
        if points.count != 4 then false
        else
        (
            local normalA = cross (points[2]-points[1]) (points[3]-points[1])
            local normalB = cross (points[3]-points[1]) (points[4]-points[1])
            local lengthA = length normalA
            local lengthB = length normalB
            if lengthA < 0.000001 or lengthB < 0.000001 then false
            else (dot (normalA/lengthA) (normalB/lengthB)) > 0.05
        )
    ),

    fn vertexKind ownerNode vertexIndex =
    (
        local vertexBits = #{}
        vertexBits[vertexIndex] = true
        local usingFaces = try (polyOp.getFacesUsingVert ownerNode.baseObject vertexBits) catch (#{} )
        if usingFaces.numberSet == 0 then #loose
        else
        (
            local usingEdges = try (polyOp.getEdgesUsingVert ownerNode.baseObject vertexBits) catch (#{} )
            local boundaryCount = 0
            for edgeIndex in usingEdges do
            (
                local edgeBits = #{}
                edgeBits[edgeIndex] = true
                local edgeFaces = try (polyOp.getFacesUsingEdge ownerNode.baseObject edgeBits) catch (#{} )
                if edgeFaces.numberSet == 1 do boundaryCount += 1
            )
            if boundaryCount > 0 then #boundary else #internalBlocked
        )
    ),

    fn stepBuildCandidateIds ownerNode ids sourceOnly:false =
    (
        local filterName = if sourceOnly then #MQDNativeV16FilterStepBuildSourceIds else #MQDNativeV16FilterStepBuildIds
        local filterFn = try (globalVars.get filterName) catch (undefined)
        local filtered = if filterFn == undefined then undefined else (try (filterFn ownerNode ids) catch (undefined))
        if filtered == undefined then #{} else (filtered as bitArray)
    ),

    fn refreshVisibleCaches =
    (
        local ownerNode = MayaQuadDrawR1.ownerNode
        local targetNode = MayaQuadDrawR1.targetNode
        local makeData = try (globalVars.get #MQDNativeV16PreviewData) catch (undefined)
        local data = if isValidNode ownerNode and isValidNode targetNode then
            try (makeData ownerNode targetNode MayaQuadDrawR1.offset) catch (undefined)
            else undefined
        if data == undefined do
        (
            invalidateCaches "Preview input unavailable"
            return false
        )
        visibleIds = data[1]
        visibleWorld = data[2]
        visibleScreen = data[3]
        quadSourceIds = data[4]
        quadSourceScreen = data[5]
        blockedIds = data[6]
        blockedWorld = data[7]
        eligibleIds = data[8]
        eligibleWorld = data[9]
        eligibleScreen = data[10]
        eligibleKinds = data[11]
        true
    ),

    fn faceAlreadyExists ownerNode candidateBits =
    (
        local found = false
        local deadFaces = try (polyOp.getDeadFaces ownerNode.baseObject) catch (#{} )
        local incident = polyOp.getFacesUsingVert ownerNode.baseObject candidateBits
        for faceIndex in incident while not found do
        (
            if not deadFaces[faceIndex] do
            (
                local faceBits = #{}
                local faceVerts = try (polyOp.getFaceVerts ownerNode.baseObject faceIndex) catch (#())
                for vertexIndex in faceVerts do faceBits[vertexIndex] = true
                if faceBits == candidateBits do found = true
            )
        )
        found
    ),


    fn candidateReusesFaceTriple ownerNode candidateBits =
    (
        -- Native Step Build rejects three or more proposed vertices on one
        -- existing face, even when the two shared sides are boundary edges.
        local adjacentFaces = try (polyOp.getFacesUsingVert ownerNode.baseObject candidateBits) catch (#{} )
        local deadFaces = try (polyOp.getDeadFaces ownerNode.baseObject) catch (#{} )
        local found = false
        for faceIndex in adjacentFaces while not found where not deadFaces[faceIndex] do
        (
            local faceBits = #{}
            for vertexIndex in (polyOp.getFaceVerts ownerNode.baseObject faceIndex) do faceBits[vertexIndex] = true
            if (faceBits*candidateBits).numberSet >= 3 do found = true
        )
        found
    ),

    fn edgeIndexBetween ownerNode vertexA vertexB =
    (
        local bitsA = #{}
        local bitsB = #{}
        bitsA[vertexA] = true
        bitsB[vertexB] = true
        local edgesA = try (polyOp.getEdgesUsingVert ownerNode.baseObject bitsA) catch (#{} )
        local edgesB = try (polyOp.getEdgesUsingVert ownerNode.baseObject bitsB) catch (#{} )
        local sharedEdges = edgesA*edgesB
        local result = 0
        for edgeIndex in sharedEdges while result == 0 do result = edgeIndex
        result
    ),

    fn edgeExists ownerNode vertexA vertexB =
    (
        (edgeIndexBetween ownerNode vertexA vertexB) > 0
    ),

    fn faceDirectedEdgeSign ownerNode faceIndex vertexA vertexB =
    (
        local faceVerts = try (polyOp.getFaceVerts ownerNode.baseObject faceIndex) catch (#())
        local result = 0
        for vertexPosition = 1 to faceVerts.count while result == 0 do
        (
            local nextPosition = if vertexPosition == faceVerts.count then 1 else vertexPosition+1
            if faceVerts[vertexPosition] == vertexA and faceVerts[nextPosition] == vertexB then result = 1
            else if faceVerts[vertexPosition] == vertexB and faceVerts[nextPosition] == vertexA then result = -1
        )
        result
    ),

    fn sideCutsExistingFace ownerNode vertexA vertexB knownMissing:false =
    (
        -- A proposed boundary side must not use two non-neighboring vertices
        -- of an existing polygon.  Such a side is that face's internal
        -- diagonal and would lay the new face through/over the old one.
        if not knownMissing and (edgeExists ownerNode vertexA vertexB) then false
        else
        (
            local bitsA = #{}
            local bitsB = #{}
            bitsA[vertexA] = true
            bitsB[vertexB] = true
            local facesA = try (polyOp.getFacesUsingVert ownerNode.baseObject bitsA) catch (#{} )
            local facesB = try (polyOp.getFacesUsingVert ownerNode.baseObject bitsB) catch (#{} )
            local sharedFaces = facesA*facesB
            local cutsFace = false

            for faceIndex in sharedFaces while not cutsFace do
            (
                if (faceDirectedEdgeSign ownerNode faceIndex vertexA vertexB) == 0 do cutsFace = true
            )
            cutsFace
        )
    ),

    -- Gather the incident edges once per corner. The same four masks serve
    -- diagonal, face-use, winding and intersection checks for this query only.
    fn inspectSides ownerNode ids =
    (
        local n = ids.count
        local mesh = ownerNode.baseObject
        local edges = #()
        local sideExists = #()
        local borderCount = 0
        local direction = 0
        for id in ids do
        (
            local bits = #{}
            bits[id] = true
            append edges (polyOp.getEdgesUsingVert mesh bits)
        )
        if n == 4 and ((edges[1]*edges[3]).numberSet != 0 or (edges[2]*edges[4]).numberSet != 0) do
            return "Existing diagonal already divides this region"
        for i = 1 to n do
        (
            local j = (mod i n)+1
            local shared = edges[i]*edges[j]
            if shared.numberSet > 1 do return "Duplicate side edges"
            local exists = shared.numberSet == 1
            append sideExists exists
            if not exists and (sideCutsExistingFace ownerNode ids[i] ids[j] knownMissing:true) do
                return "A new side would cut across an existing face"
            local faces = if exists then (polyOp.getFacesUsingEdge mesh shared) else #{}
            if n == 3 and faces.numberSet != 1 do return "Triangle is not one closed three-edge boundary hole"
            if faces.numberSet >= 2 do return "A side is already used by two faces"
            if faces.numberSet == 1 do
            (
                borderCount += 1
                local faceId = (faces as array)[1]
                local sign = faceDirectedEdgeSign ownerNode faceId ids[i] ids[j]
                if sign == 0 or (direction != 0 and direction != sign) do
                    return "Neighboring boundary winding is inconsistent"
                direction = sign
            )
        )
        #(borderCount,sideExists)
    ),

    fn localCandidateFrame orderedWorld =
    (
        if orderedWorld.count < 3 then undefined
        else
        (
        local edgeU = orderedWorld[2]-orderedWorld[1]
        local normalValue = cross (orderedWorld[2]-orderedWorld[1]) (orderedWorld[3]-orderedWorld[1])
        if orderedWorld.count == 4 do normalValue += cross (orderedWorld[3]-orderedWorld[1]) (orderedWorld[4]-orderedWorld[1])
        if length edgeU < 0.000001 or length normalValue < 0.000001 then undefined
        else
        (
            edgeU = normalize edgeU
            normalValue = normalize normalValue
            local edgeV = normalize (cross normalValue edgeU)
            #(orderedWorld[1],edgeU,edgeV,normalValue)
        )
        )
    ),

    fn candidateAverageEdgeLength orderedWorld =
    (
        local pointCount = orderedWorld.count
        if pointCount < 3 then 0.0
        else
        (
        local result = 0.0
        for pointIndex = 1 to pointCount do
        (
            local nextIndex = if pointIndex == pointCount then 1 else pointIndex+1
            result += distance orderedWorld[pointIndex] orderedWorld[nextIndex]
        )
        result/(pointCount as float)
        )
    ),

    fn checkLocalSides ownerNode orderedIds orderedWorld orderedScreen exists =
    (
        local frameValue = localCandidateFrame orderedWorld
        if frameValue == undefined do return 1
        local checkFn = globalVars.get #MQDNativeV16CheckSides
        local scaleValue = candidateAverageEdgeLength orderedWorld
        try (checkFn ownerNode orderedIds orderedWorld orderedScreen visibleIds visibleScreen frameValue exists scaleValue) catch (undefined)
    ),

    fn orderSourcesByAngle sourceIndices =
    (
        local center = [0.0,0.0]
        for sourceIndex in sourceIndices do center += eligibleScreen[sourceIndex]
        center /= (sourceIndices.count as float)

        local angles = for sourceIndex in sourceIndices collect
        (
            local pointValue = eligibleScreen[sourceIndex]
            atan2 (pointValue.y-center.y) (pointValue.x-center.x)
        )

        local used = #{}
        local ordered = #()
        for orderIndex = 1 to sourceIndices.count do
        (
            local bestPosition = 0
            local bestAngle = 1.0e20
            for positionIndex = 1 to sourceIndices.count where not used[positionIndex] do
            (
                if angles[positionIndex] < bestAngle do
                (
                    bestAngle = angles[positionIndex]
                    bestPosition = positionIndex
                )
            )
            used[bestPosition] = true
            append ordered sourceIndices[bestPosition]
        )
        ordered
    ),

    fn nearestQuadIds p =
    (
        local radius = amax 120.0 (amin 640.0 ((gw.getWinSizeX() as float)*candidateRadiusFactor))
        local ids = #()
        local distances = #()
        for i = 1 to quadSourceIds.count do
        (
            local d2 = distanceSq2D p quadSourceScreen[i]
            if d2 <= radius*radius do
            (
                local slot = 1
                while slot <= ids.count and (distances[slot] < d2 or (distances[slot] == d2 and ids[slot] < quadSourceIds[i])) do slot += 1
                insertItem quadSourceIds[i] ids slot
                insertItem d2 distances slot
                if ids.count > 4 do (ids.count = 4; distances.count = 4)
            )
        )
        ids
    ),

    fn validateCandidateGeometry ownerNode orderedIds orderedWorld orderedScreen runLocalChecks:true =
    (
        lastValidationReason = "Valid Step Build candidate with MQD geometry guards"
        local pointCount = orderedIds.count
        local isTriangle = pointCount == 3
        local isQuad = pointCount == 4
        local valid = (isTriangle or isQuad) and orderedWorld.count == pointCount and orderedScreen.count == pointCount
        local existingBoundaryEdges = 0
        local candidateBits = #{}
        if valid do for vertexIndex in orderedIds do candidateBits[vertexIndex] = true

        if valid and candidateBits.numberSet != pointCount do
        (
            valid = false
            lastValidationReason = "Repeated vertex"
        )

        if valid and faceAlreadyExists ownerNode candidateBits do
        (
            valid = false
            lastValidationReason = "Face already exists"
        )

        if valid and candidateReusesFaceTriple ownerNode candidateBits do
        (
            valid = false
            lastValidationReason = "Step Build rejects three candidate vertices belonging to one existing face"
        )

        local twiceArea = 0.0
        if valid do
        (
            for pointIndex = 1 to pointCount do
            (
                local nextIndex = if pointIndex == pointCount then 1 else pointIndex+1
                twiceArea += orderedScreen[pointIndex].x*orderedScreen[nextIndex].y - orderedScreen[nextIndex].x*orderedScreen[pointIndex].y
            )
            if abs twiceArea < (if isTriangle then 200.0 else 400.0) do
            (
                valid = false
                lastValidationReason = "Projected face is too small or degenerate"
            )
        )

        if valid and isQuad and quadHasInteriorVertex2D orderedScreen do
        (
            valid = false
            lastValidationReason = "One candidate point lies inside the other three"
        )

        if valid and isQuad and not (strictConvexQuad2D orderedScreen) do
        (
            valid = false
            lastValidationReason = "Concave or self-folded projected quad"
        )

        if valid and isQuad and not (coherentQuad3D orderedWorld) do
        (
            valid = false
            lastValidationReason = "Quad triangles fold through each other in 3D"
        )

        local sides = undefined
        if valid do
        (
            sides = try (inspectSides ownerNode orderedIds) catch ("Side topology unavailable")
            if classOf sides == Array then existingBoundaryEdges = sides[1]
            else
            (
                valid = false
                lastValidationReason = sides
            )
        )

        if valid and runLocalChecks do
        (
            local rejected = checkLocalSides ownerNode orderedIds orderedWorld orderedScreen sides[2]
            if rejected != 0 do
            (
                valid = false
                lastValidationReason = case rejected of
                (
                    1: "Candidate would cover an existing local vertex"
                    2: "A new side would cross an existing local edge"
                    3: "A new side passes through an existing vertex"
                    default: "Local obstruction check unavailable"
                )
            )
        )

        #(valid,existingBoundaryEdges)
    ),

    fn validateCandidateIds ownerNode orderedIds =
    (
        local orderedWorld = #()
        local orderedScreen = #()
        if orderedIds.count == 3 or orderedIds.count == 4 do
        (
            gw.setTransform (matrix3 1)
            for vertexIndex in orderedIds do
            (
                local worldPoint = getWorldVertex ownerNode vertexIndex
                if worldPoint != undefined do
                (
                    local screenPoint3 = gw.wTransPoint worldPoint
                    if screenPoint3 != undefined do
                    (
                        append orderedWorld worldPoint
                        append orderedScreen [screenPoint3.x as float,screenPoint3.y as float]
                    )
                )
            )
        )
        validateCandidateGeometry ownerNode orderedIds orderedWorld orderedScreen runLocalChecks:true
    ),

    fn candidatePassesGeometry ownerNode orderedSources =
    (
        local orderedIds = for sourceIndex in orderedSources collect eligibleIds[sourceIndex]
        local orderedWorld = for sourceIndex in orderedSources collect eligibleWorld[sourceIndex]
        local orderedScreen = for sourceIndex in orderedSources collect eligibleScreen[sourceIndex]
        validateCandidateGeometry ownerNode orderedIds orderedWorld orderedScreen runLocalChecks:false
    ),

    fn candidatePassesVisibleSurface ownerNode orderedIds p =
    (
        -- Preview shortlist and commit use the same Step Build domain. Keep
        -- layer visibility separate so ordinary hover and obstacle geometry
        -- retain their tested semantics at folds and front-layer holes.
        local visibleBits = MayaQuadDrawR1.surfaceLayerIds orderedIds
        local facingBits = stepBuildCandidateIds ownerNode orderedIds
        visibleBits = visibleBits * facingBits
        local allVisible = visibleBits.numberSet == orderedIds.count
        for vertexIndex in orderedIds while allVisible where not visibleBits[vertexIndex] do allVisible = false
        allVisible
    ),

    fn prepareCandidateCycle ownerNode orderedIds =
    (
        local prepareFn = try (globalVars.get #MQDNativeV16PrepareStepBuildFace) catch (undefined)
        local prepared = if prepareFn == undefined then undefined else (try (prepareFn ownerNode orderedIds) catch (undefined))
        if prepared == undefined do lastValidationReason = "Native Step Build rejects overlapping or reverse-facing result"
        prepared
    ),

    fn prepareCandidateSources ownerNode orderedSources =
    (
        local ids = for sourceIndex in orderedSources collect eligibleIds[sourceIndex]
        local prepared = prepareCandidateCycle ownerNode ids
        if prepared == undefined then #() else (for vertexIndex in prepared collect (findItem eligibleIds vertexIndex))
    ),

    fn candidateContainsEdge ownerNode orderedIds edgeIndex =
    (
        local edgeVerts = try (polyOp.getEdgeVerts ownerNode.baseObject edgeIndex) catch (#())
        if edgeVerts.count != 2 then false
        else
        (
            local found = false
            local pointCount = orderedIds.count
            for pointIndex = 1 to pointCount while not found do
            (
                local nextIndex = if pointIndex == pointCount then 1 else pointIndex+1
                if (orderedIds[pointIndex] == edgeVerts[1] and orderedIds[nextIndex] == edgeVerts[2]) or
                   (orderedIds[pointIndex] == edgeVerts[2] and orderedIds[nextIndex] == edgeVerts[1]) do found = true
            )
            found
        )
    ),

    fn polygonOutlineDistanceSq p polygonPoints =
    (
        if pointInPolygon2D p polygonPoints then 0.0
        else
        (
            local best = 1.0e20
            local pointCount = polygonPoints.count
            for pointIndex = 1 to pointCount do
            (
                local nextIndex = if pointIndex == pointCount then 1 else pointIndex+1
                local value = segmentDistanceSq2D p polygonPoints[pointIndex] polygonPoints[nextIndex]
                if value < best do best = value
            )
            best
        )
    ),

    -- Picking the rim changes the hover type before the pointer leaves the
    -- hole. The hit must belong to this exact cycle, even inside the contour.
    fn hoverOwnsCycle ownerNode orderedIds =
    (
        case MayaQuadDrawR1.hoverLevel of
        (
            #vertex: (findItem orderedIds MayaQuadDrawR1.hoverIndex) != 0
            #boundaryEdge: candidateContainsEdge ownerNode orderedIds MayaQuadDrawR1.hoverIndex
            #surfaceBlank: true
            default: false
        )
    ),

    fn quadCursorMatches ownerNode orderedIds orderedScreen p =
    (
        if not (hoverOwnsCycle ownerNode orderedIds) then false
        else
        (
            local farthest = 400.0
            local minSide = 1.0e20
            for i = 1 to 4 do
            (
                farthest = amax farthest (distanceSq2D p orderedScreen[i])
                minSide = amin minSide (distanceSq2D orderedScreen[i] orderedScreen[(mod i 4)+1])
            )
            local tolerance = amax 14.0 (amin candidateOutlineTolerance ((sqrt farthest)*0.55))
            minSide >= 25.0 and (MayaQuadDrawR1.hoverLevel != #surfaceBlank or
                pointInPolygon2D p orderedScreen or (polygonOutlineDistanceSq p orderedScreen) <= tolerance*tolerance)
        )
    ),

    fn triangleHoverMatches ownerNode orderedIds orderedScreen p =
    (
        pointInPolygon2D p orderedScreen and hoverOwnsCycle ownerNode orderedIds
    ),

    fn enclosedQuad ownerNode p =
    (
        if eligibleIds.count < 4 do return undefined
        local hole = globalVars.get #MQDNativeV16QuadHole
        try (hole ownerNode eligibleIds eligibleScreen p) catch (false)
    ),

    fn validateCandidateForCommit ownerNode orderedIds p strictNativeNext:false sameEventInput:false =
    (
        if not candidateValid or candidateOwner != ownerNode or candidateTarget != MayaQuadDrawR1.targetNode or
            candidateTime != currentTime or candidateViewId != viewport.activeViewport or not (sameViewTransform candidateViewTM) or candidateViewSize != getViewSize() or
            (orderedIds as string) != (candidateVerts as string) do
        (
            lastValidationReason = "Displayed preview expired: owner, target, view, time or cycle changed"
            return #(false,0,undefined)
        )
        for i = 1 to orderedIds.count do
        (
            if (getWorldVertex ownerNode orderedIds[i]) != candidateWorld[i] do
            (
                lastValidationReason = "Displayed preview expired: candidate position changed"
                return #(false,0,undefined)
            )
        )
        -- Reuse only the visibility samples of an immediately preceding build
        -- in this press. Standalone validation always samples the current view.
        if not (strictNativeNext and sameEventInput) do
            if not refreshVisibleCaches() do return #(false,0,undefined)
        if candidateKind == #quad do
        (
            local currentIds = if candidateIsHole then (enclosedQuad ownerNode p) else (nearestQuadIds p)
            if classOf currentIds != Array or (currentIds as bitArray) != (orderedIds as bitArray) do
            (
                lastValidationReason = "Displayed preview expired: hole or nearest four changed"
                return #(false,0,undefined)
            )
        )
        local geometryResult = validateCandidateIds ownerNode orderedIds
        if not geometryResult[1] then geometryResult
        else
        (
            -- The freshly rebuilt eligible set already intersects exact layer
            -- visibility and the native boundary mask. Check every ID below.
            local currentSources = for id in orderedIds collect (findItem eligibleIds id)
            if (findItem currentSources 0) != 0 do
            (
                lastValidationReason = "Displayed preview expired: candidate is outside the current viewport cache"
                return #(false,geometryResult[2],undefined)
            )
            local currentScreen = for i in currentSources collect eligibleScreen[i]
            local cursorMatches = if candidateKind == #quad then (quadCursorMatches ownerNode orderedIds currentScreen p) else
                (triangleHoverMatches ownerNode orderedIds currentScreen p)
            if candidateKind == #quad and geometryResult[2] == 4 and not (pointInPolygon2D p currentScreen) do cursorMatches = false
            if not cursorMatches do
            (
                lastValidationReason = "Displayed preview expired: cursor no longer belongs to this face region"
                return #(false,geometryResult[2],undefined)
            )
            -- Direct commit calls the strict native entry synchronously. That
            -- entry dry-runs exactly these IDs, refuses a changed winding, and
            -- validates the created face. Standalone validation still previews.
            if strictNativeNext do return #(true,geometryResult[2],orderedIds)
            local prepared = prepareCandidateCycle ownerNode orderedIds
            local sameCycle = prepared != undefined and (prepared as string) == (orderedIds as string)
            if not sameCycle do lastValidationReason = "Displayed preview expired: final winding changed"
            #(sameCycle,geometryResult[2],prepared)
        )
    ),

    fn buildClosedTriangleHoleCandidate p =
    (
        -- A recognized rim still requires a cursor strictly inside the hole.
        local ownerNode = MayaQuadDrawR1.ownerNode
        if not isValidNode ownerNode or eligibleIds.count < 3 then false
        else
        (
            gw.setTransform (matrix3 1)
            local winX = gw.getWinSizeX()
            local candidateRadius = amax 120.0 (amin 640.0 ((winX as float)*candidateRadiusFactor))
            local triplesFn = globalVars.get #MQDNativeV16HoleTriples
            local triples = try (triplesFn ownerNode eligibleIds eligibleScreen p candidateRadius candidatePoolLimit) catch (undefined)
            if triples == undefined or triples.count == 0 do return false
            local bestOrdered = #()
            local bestScore = 1.0e30
            for triple in triples do
            (
                local orderedSources = orderSourcesByAngle triple
                local orderedIds = for sourceIndex in orderedSources collect eligibleIds[sourceIndex]
                local orderedWorld = for sourceIndex in orderedSources collect eligibleWorld[sourceIndex]
                local orderedScreen = for sourceIndex in orderedSources collect eligibleScreen[sourceIndex]
                local passResult = if triangleHoverMatches ownerNode orderedIds orderedScreen p then
                    validateCandidateGeometry ownerNode orderedIds orderedWorld orderedScreen runLocalChecks:true
                    else #(false,0)
                if passResult[1] and passResult[2] == 3 and candidatePassesVisibleSurface ownerNode orderedIds p do
                (
                    local center = (orderedScreen[1]+orderedScreen[2]+orderedScreen[3])/3.0
                    local score = distanceSq2D p center
                    if score < bestScore do
                    (
                        local preparedSources = prepareCandidateSources ownerNode orderedSources
                        if preparedSources.count == 3 do
                        (
                            bestScore = score
                            bestOrdered = preparedSources
                        )
                    )
                )
            )

            if bestOrdered.count != 3 then false
            else
            (
                candidateVerts = for sourceIndex in bestOrdered collect eligibleIds[sourceIndex]
                candidateWorld = for sourceIndex in bestOrdered collect eligibleWorld[sourceIndex]
                candidateScreen = for sourceIndex in bestOrdered collect eligibleScreen[sourceIndex]
                candidateKind = #triangleHole
                candidateValid = true
                rememberCandidate()
                previewStatus = "Closed triangular hole - Shift-click to fill"
                recordPreviewIfChanged()
                true
            )
        )
    ),

    fn buildQuadCandidate p immediate:false =
    (
        local ownerNode = MayaQuadDrawR1.ownerNode
        if not isValidNode ownerNode do (clearCandidate "Work mesh is invalid"; return false)
        local closedIds = enclosedQuad ownerNode p
        if closedIds == false do (clearCandidate "Ambiguous hole"; return false)
        local useHole = classOf closedIds == Array
        local nearestIds = if useHole then closedIds else nearestQuadIds p
        if nearestIds.count != 4 do (clearCandidate "Fewer than four local Step Build source points"; return false)

        -- One closed rim owns its interior. Otherwise use the original
        -- nearest-four set once. Never substitute another cycle on failure.
        if not (candidatePassesVisibleSurface ownerNode nearestIds p) do
        (
            clearCandidate "Nearest four fail Step Build boundary/layer eligibility"
            return false
        )
        local sources = for id in nearestIds collect (findItem eligibleIds id)
        if (findItem sources 0) != 0 do (clearCandidate "Nearest four not available"; return false)
        -- The native rim query already provides the actual directed cycle.
        local orderedSources = if useHole then sources else (orderSourcesByAngle sources)
        local orderedIds = for i in orderedSources collect eligibleIds[i]
        local orderedWorld = for i in orderedSources collect eligibleWorld[i]
        local orderedScreen = for i in orderedSources collect eligibleScreen[i]
        local fullPass = validateCandidateGeometry ownerNode orderedIds orderedWorld orderedScreen runLocalChecks:true
        if not fullPass[1] do (clearCandidate ("Nearest four rejected: " + lastValidationReason); return false)
        -- Four one-sided edges must enclose the pointer. Never fall back
        -- to an outline hit on the far side of a closed rim.
        if not useHole and fullPass[2] == 4 and not (pointInPolygon2D p orderedScreen) do
            (clearCandidate "Outside closed rim"; return false)
        if not (quadCursorMatches ownerNode orderedIds orderedScreen p) do
        (
            clearCandidate "Nearest four do not own this cursor region"
            return false
        )
        -- A cold rim click goes directly to the strict native dry-run.
        -- Painted frames and unordered loose points must be prepared here.
        local prepared = if useHole and immediate then orderedSources else (prepareCandidateSources ownerNode orderedSources)
        if prepared.count != 4 do (clearCandidate lastValidationReason; return false)
        candidateVerts = for i in prepared collect eligibleIds[i]
        candidateWorld = for i in prepared collect eligibleWorld[i]
        candidateScreen = for i in prepared collect eligibleScreen[i]
        candidateKind = #quad
        candidateValid = true
        rememberCandidate hole:useHole
        previewStatus = if useHole then "Closed four-edge hole" else "Native Step Build nearest-four preview"
        recordPreviewIfChanged()
        true
    ),

    fn buildCandidate p immediate:false =
    (
        if buildClosedTriangleHoleCandidate p then true else buildQuadCandidate p immediate:immediate
    ),

    fn updatePreview p shiftValue =
    (
        if not active do return false
        if not shiftValue do
        (
            if shiftHeld or candidateValid or visibleIds.count>0 do
            (
                shiftHeld = false
                invalidateCaches "Shift is up"
                setNeedsRedraw()
            )
            return true
        )
        local levelValue = MayaQuadDrawR1.hoverLevel
        if levelValue == #none or levelValue == #outsideSurface do
        (
            shiftHeld = false
            invalidateCaches "Cursor is outside the picked surface"
            setNeedsRedraw()
            return true
        )
        shiftHeld = true
        if refreshVisibleCaches() do
        (
            case levelValue of
            (
                #surfaceBlank: buildCandidate p
                #boundaryEdge: buildCandidate p
                #vertex: buildCandidate p
                #interiorEdge: clearCandidate "Two-sided interior edge cannot extend"
                #face: clearCandidate "Existing face owns the cursor"
                default: clearCandidate "No valid preview target"
            )
        )
        setNeedsRedraw()
        true
    ),

    fn drawGhostPreview =
    (
        if active and shiftHeld do
        (
            gw.setTransform (matrix3 1)
            local drawPoints = globalVars.get #MQDNativeV16DrawPreviewPoints
            drawPoints eligibleWorld blockedWorld
        )

        if active and candidateValid and (candidateWorld.count == 3 or candidateWorld.count == 4) do
        (
            gw.setTransform (matrix3 1)
            local fillColor = if candidateKind == #triangleHole then (color 120 45 160) else (color 25 100 120)
            local triangleColors = #(fillColor,fillColor,fillColor)
            local triangleUVW = #([0,0,0],[0,0,0],[0,0,0])
            try (gw.polygon #(candidateWorld[1],candidateWorld[2],candidateWorld[3]) triangleColors triangleUVW) catch()
            if candidateWorld.count == 4 do try (gw.polygon #(candidateWorld[1],candidateWorld[3],candidateWorld[4]) triangleColors triangleUVW) catch()
            gw.setColor #line (if candidateKind == #triangleHole then (color 215 105 255) else (color 80 255 225))
            gw.polyline candidateWorld true
            for worldPoint in candidateWorld do gw.marker worldPoint #bigBox color:(if candidateKind == #triangleHole then (color 230 125 255) else (color 115 255 225))
        )

        true
    ),

    fn onToolStart refresh:true =
    (
        active = true
        shiftHeld = false
        candidateValid = false
        candidateKind = #none
        candidateVerts = #()
        blockedIds = #()
        blockedWorld = #()
        previewStatus = "Shift is up"
        lastPreviewKey = ""
        if tracePreview and not doesFileExist logPath do initializeLog()
        try (unregisterRedrawViewsCallback MayaQuadDrawR3_DrawCallback) catch()
        registerRedrawViewsCallback MayaQuadDrawR3_DrawCallback
        recordPreviewIfChanged()
        if refresh do setNeedsRedraw()
        true
    ),

    fn onToolStop refresh:true =
    (
        active = false
        shiftHeld = false
        invalidateCaches "Session stopped"
        candidateValid = false
        candidateKind = #none
        candidateVerts = #()
        candidateWorld = #()
        candidateScreen = #()
        blockedIds = #()
        blockedWorld = #()
        try (unregisterRedrawViewsCallback MayaQuadDrawR3_DrawCallback) catch()
        if tracePreview do appendLog "stopped=true"
        if refresh do setNeedsRedraw()
        true
    )
)

MayaQuadDrawR3 = MayaQuadDrawR3State()

fn MayaQuadDrawR3_DrawCallback =
(
    if MayaQuadDrawR3 != undefined do MayaQuadDrawR3.drawGhostPreview()
)

tool MayaQuadDrawR3Tool prompt:"MQD R16 internal Relax; RMB or Esc exits"
(
    on start do
    (
        global MayaQuadDrawR1
        global MayaQuadDrawR3
        MayaQuadDrawR1.onToolStart()
        MayaQuadDrawR3.onToolStart()
    )

    on freeMove do
    (
        global MayaQuadDrawR1
        global MayaQuadDrawR3
        MayaQuadDrawR1.updateHover viewPoint shiftKey ctrlKey altKey mButton
        MayaQuadDrawR3.updatePreview viewPoint shiftKey
    )

    on mouseMove clickNo do
    (
        global MayaQuadDrawR1
        global MayaQuadDrawR3
        MayaQuadDrawR1.updateHover viewPoint shiftKey ctrlKey altKey mButton
        MayaQuadDrawR3.updatePreview viewPoint shiftKey
    )

    on mousePoint clickNo do
    (
        global MayaQuadDrawR1
        global MayaQuadDrawR3
        MayaQuadDrawR1.recordMousePoint clickNo viewPoint shiftKey ctrlKey altKey
        MayaQuadDrawR3.appendLog ("mousePoint=" + (clickNo as string) + " previewOnly=true")
    )

    on mouseAbort clickNo do #stop

    on stop do
    (
        global MayaQuadDrawR1
        global MayaQuadDrawR3
        MayaQuadDrawR3.onToolStop()
        MayaQuadDrawR1.onToolStop()
    )
)

fn MayaQuadDrawR3_Start =
(
    if MayaQuadDrawR3.active then true
    else if MayaQuadDrawR1.prepare() then
    (
        startTool MayaQuadDrawR3Tool prompt:"MQD R16 internal Relax; RMB or Esc exits"
        true
    )
    else false
)

fn MayaQuadDrawR3_Stop =
(
    if MayaQuadDrawR3 != undefined and MayaQuadDrawR3.active do
    (
        try (stopTool MayaQuadDrawR3Tool) catch
        (
            MayaQuadDrawR3.onToolStop()
            try (MayaQuadDrawR1.onToolStop()) catch()
        )
    )
    true
)

format "MQD R16 candidate preview loaded. Run MayaQuadDrawR3_Start().\n"
