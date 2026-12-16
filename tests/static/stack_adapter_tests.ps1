$ErrorActionPreference = 'Stop'
$repo = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$runtime = Join-Path $repo 'payload/MayaQuadDraw_Max2024/runtime'
$checks = 0
function Confirm([string]$label, [bool]$condition) {
    if (!$condition) { throw "Stack adapter check failed: $label" }
    $script:checks++
}
foreach ($f in Get-ChildItem -LiteralPath $runtime -Filter '*.ms') {
    $s = Get-Content -LiteralPath $f.FullName -Raw
    Confirm ($f.Name+': no evaluated-node polyOp calls') (!([regex]::IsMatch($s,'polyOp\.[A-Za-z]+\s+(?:ownerNode|nodeValue)\b(?!\.baseObject)')))
    foreach ($m in [regex]::Matches($s,'polyOp\.getVert\s+(ownerNode|nodeValue)\.baseObject\s+vertexIndex[^\r\n]*')) {
        Confirm ($f.Name+': coordinate context retained') ($m.Value.Contains('node:'+$m.Groups[1].Value))
    }
}
$core = Get-Content -LiteralPath (Join-Path $runtime 'MayaQuadDraw_Core.ms') -Raw
Confirm 'Captures stack entry' ($core.Contains('savedStackObject = if savedCommandPanelMode'))
Confirm 'Voluntary exit has a guarded stack restoration' ($core.Contains('modPanel.setCurrentObject savedStackObject node:ownerNode') -and $core.Contains('if restoreContext do') -and $core.Contains('restoreContext:restoreOwnedContext'))
Confirm 'Edits base object' ($core.Contains('modPanel.setCurrentObject ownerNode.baseObject node:ownerNode'))
Confirm 'Restores native end-result state' ($core.Contains('showEndResult = savedShowEndResult'))
Confirm 'Suppresses final-mesh node ticks when stacked' ($core.Contains('ownerNode.vertexTicks = (ownerNode.modifiers.count == 0)'))
$bridge = Get-Content -LiteralPath (Join-Path $repo 'source/native/MayaQuadDrawNativeBridgeV16/MayaQuadDrawNativeBridgeV16.cpp') -Raw
$bridgeVersion = [regex]::Match($bridge, '#define MQD_NATIVE_BRIDGE_VERSION_STRING _T\("([^"]+)"\)').Groups[1].Value
Confirm 'Checks loaded native bridge identity' ($bridgeVersion -ne '' -and $core.Contains('v16VersionFn() == "'+$bridgeVersion+'"'))
Confirm 'Bridge provides both stroke and hover' ($bridge.Contains('MayaQuadDrawInternalRelaxV21/RelaxStroke.h') -and $bridge.Contains('MayaQuadDrawInternalRelaxV21/RelaxHover.h') -and $core.Contains('(globalVars.get #MQDRelaxHover) != undefined'))
$v15 = Get-Content -LiteralPath (Join-Path $repo 'source/native/MayaQuadDrawNativeBridgeV15/MayaQuadDrawNativeBridgeV15.cpp') -Raw
$stroke = Get-Content -LiteralPath (Join-Path $repo 'source/native/MayaQuadDrawInternalRelaxV21/RelaxStroke.h') -Raw
Confirm 'Bridge resolves base Editable Poly' ($v15.Contains('object = object != nullptr ? object->FindBaseObject() : nullptr;'))
Confirm 'Relax edits base, tracks its identity and notifies the stack' ($stroke.Contains('EPolyFromNode(owner)') -and $stroke.Contains('obj->FindBaseObject()') -and $stroke.Contains('baseOf(owner)!=Animatable::GetAnimByHandle(base_)') -and $stroke.Contains('ep.LocalDataChanged(GEOM_CHANNEL)'))
Write-Output "Stack adapter static checks=$checks failures=0. This verifies routing, not native interaction or crash freedom."
