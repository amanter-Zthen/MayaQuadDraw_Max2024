$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$core = Get-Content -LiteralPath (Join-Path $repo 'payload/MayaQuadDraw_Max2024/runtime/MayaQuadDraw_Core.ms') -Raw
$startup = Get-Content -LiteralPath (Join-Path $repo 'startup/MayaQuadDraw_Max2024_Startup.ms') -Raw
$checks = 0
function Confirm([string]$label, [bool]$condition) {
    if (!$condition) { throw "Session lifecycle check failed: $label" }
    $script:checks++
}
Confirm 'Abort is forward-declared before routes' ($core.Contains('fn abortSession eventValue shiftValue ctrlValue altValue = false') -and $core.IndexOf('fn abortSession eventValue shiftValue ctrlValue altValue = false') -lt $core.IndexOf('fn handleBuild'))
Confirm 'Relax finish is forward-declared' ($core.Contains('fn finishRelaxGesture cancelValue reasonText = false') -and $core.IndexOf('fn finishRelaxGesture cancelValue reasonText = false') -lt $core.IndexOf('fn performRelaxStep'))
Confirm 'Physical Shift is available to deferred release' ($core.Contains('fn physicalShiftDown = false') -and $core.IndexOf('fn physicalShiftDown = false') -lt $core.IndexOf('fn onHostDeferred token'))
Confirm 'Manual stop is forward-declared' ($core.Contains('fn stopManual = false') -and $core.IndexOf('fn stopManual = false') -lt $core.LastIndexOf('fn stopManual ='))
Confirm 'Continuous strokes stay inside the current tracker' ($core.Substring($core.IndexOf('fn relaxPointer atPress'),$core.IndexOf('fn handleBuild')-$core.IndexOf('fn relaxPointer atPress')) -notmatch 'PBEndTrack|PBStartTrack|activatePainterRelax')
Confirm 'Early and regular strokes share release handling' ($core.Contains('if eventValue == #mousePoint and relaxReleasePending do return releaseRelax()') -and $core.Contains('if relaxReleasePending then releaseRelax()'))
$brush = $core.Substring($core.IndexOf('fn feedRelax p'),$core.IndexOf('fn handleBuild')-$core.IndexOf('fn feedRelax p'))
Confirm 'Queue brush redraws outside synchronous input' ($brush.Contains('setNeedsRedraw()') -and $brush -notmatch '(completeRedraw|redrawViews)\(')
Confirm 'Counts distinguish unsupported base types' ($core.Contains('if classOf base != Editable_Poly then'))
Confirm 'Counts tolerate host query failure' ($core.Contains('V=<unavailable> E=<unavailable> F=<unavailable>'))
$exitStart = $core.LastIndexOf('fn completeExit reasonText')
$exitEnd = $core.IndexOf('fn abortSession eventValue', $exitStart)
$exitBody = $core.Substring($exitStart,$exitEnd-$exitStart)
Confirm 'Exit detaches activity before diagnostics' ($exitBody.IndexOf('active = false') -lt $exitBody.IndexOf('local beforeExitCounts'))
Confirm 'Repeated inactive exit owns no native command' ($exitBody.Contains('if not ownedSession do return lastExitSucceeded'))
Confirm 'Exit reports result' ($exitBody.Contains('lastExitSucceeded = localStateStopped and nativeStopped and lastExitErrors.count == 0'))
Confirm 'Public stop propagates result' ($core.Contains('then MayaQuadDrawR6.stopManual() else true'))
Confirm 'Loader stop propagates result' ($startup.Contains('stopped = (MayaQuadDrawR6_Stop() == true)'))
Confirm 'No swallowed unconditional stop success' (!$startup.Contains('try (if MayaQuadDrawR6_Stop != undefined do MayaQuadDrawR6_Stop()) catch()'))
Confirm 'Passive exit preserves current context' ($core.Contains('completeExit "host context changed" endNativeTrack:ownsMode restoreContext:false'))
Confirm 'Same base object identity is required' ($core.Contains('ownerNode.baseObject == sessionBaseObject'))
Confirm 'Undo invalidates without reopening' ($core.Contains('invalidateRecognition "Host Undo/Redo settled"') -and !$core.Contains('max redo; MayaQuadDraw_Start'))
Confirm 'Callbacks are owned and nonpersistent' ($core.Contains('callbacks.removeScripts id:#MayaQuadDrawSessionLifecycle') -and $core.Contains('persistent:false'))
Confirm 'Deferred callbacks check generation' ($core.Contains('if not active or token != sessionToken or exitInProgress do return false'))
$native=Get-Content -LiteralPath (Join-Path $repo 'source/native/MayaQuadDrawNativeBridgeV15/MayaQuadDrawNativeBridgeV15.cpp') -Raw
Confirm 'Only one input tracker starts' (([regex]::Matches($core,'(?m)^\s*[^\r\n-]*?PBStartTrack trackFn')).Count -eq 1 -and !$core.Contains('PolyBoost.PolyDrawStart 1'))
Confirm 'Context checks use the actual entry level' ($core.Contains('subObjectLevel == drawingLevel') -and $core.Contains('ownerNode.modifiers.count == 0 and subObjectLevel == 0 then 0 else 1'))
Confirm 'Input never forces a physical disk flush' (!$native.Contains('FlushFileBuffers') -and $native.Contains('EnsureActiveViewport()'))
Confirm 'Shift-up clears stale previews except a pending click' ($core.Contains('if not borderGestureActive and not relaxReleasePending and (bit.and flags 32)==0 do') -and $core.Contains('MayaQuadDrawR3.updatePreview [0,0] false'))
Confirm 'Native observer uses SDK command notification' ($native.Contains('public CommandModeChangedCallback') -and $native.Contains('UnRegisterCommandModeChangedCallback'))
Confirm 'Old delayed stop checks command and generation' ($native.Contains('g_stopGeneration != g_sessionGeneration') -and $native.Contains('GetCOREInterface()->GetCommandMode() != g_stopCommand'))
Confirm 'Native delayed stop does not issue ToolToggle' (!$native.Contains('PolyBoost.ToolToggle'))
Confirm 'Native GUP shutdown clears owned observer' ($native.Contains('void Stop() override { EndSessionWatch(); RemovePressHook(); }'))
Write-Output "Session lifecycle static checks=$checks failures=0. Host state and event order require the Max regression tests."
