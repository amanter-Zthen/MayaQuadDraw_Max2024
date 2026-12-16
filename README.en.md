# MayaQuadDraw_Max2024

[中文](README.md) · [English](README.en.md) · [Download latest release](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/releases/latest) · [FAQ](docs/FAQ.md) · [Report a problem](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/issues/new/choose)

**MQD Polygon Drawing** (MQD多边形绘制) is a **Maya-style polygon drawing and manual retopology plugin for Autodesk 3ds Max 2024**. It brings four separate Max polygon-drawing modules into a unified interaction workflow, reducing tool switching so artists can keep their attention on the model and maintain a continuous creative flow.

MQD uses MAXScript and native C++ plugins to place vertices on a reference surface, preview and create faces, and adjust vertices, edges and faces. It is an interactive surface-modeling tool, not an automatic whole-mesh remesher.

Source code is available under a custom free-use license. **Use in paid modeling work and company projects is allowed; selling or charging for the plugin or modified versions, or incorporating its code into a paid plugin/software product, is not.** See [LICENSE](LICENSE). This is not an MIT/GPL or OSI-approved open-source license.

**[Download the v1.2.0 installer](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/releases/download/v1.2.0/MayaQuadDraw_Max2024_v1.2.0.mzp)** · [SHA-256](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/releases/download/v1.2.0/MayaQuadDraw_Max2024_v1.2.0.sha256) · [Changelog](CHANGELOG.md)

This release adds continuous Shift Relax with a larger brush, faster picking and drag starts, and immediate viewport updates after filling a face.

> [!WARNING]
> **MODIFIER COMPATIBILITY — READ BEFORE USE**
>
> **Only an Editable Poly base object, with the tested standard TurboSmooth or OpenSubdiv paths above it, has been validated.** This does not cover every parameter, GPU display mode or combination of multiple modifiers.
>
> **Other upper modifiers are untested. Avoid editing underneath them with MQD.** Unsupported combinations may cause display errors, broken Undo, crashes or damaged model data. This risk is disclosed in advance: if you choose to experiment, work on a separately saved copy and **accept the consequences at your own risk**. Keep independent backups of production files; apparent initial success is not a compatibility guarantee.

## Requirements

| Item | Supported scope |
|---|---|
| Host | Autodesk 3ds Max 2024, 64-bit |
| Operating system | Windows |
| Work mesh | An Editable Poly object |
| Tested upper modifiers | Standard tested TurboSmooth / OpenSubdiv paths; other modifiers and combinations unverified |
| Reference | A separate surface selected with native PolyDraw Pick |
| UI and testing | Chinese parameter UI; interaction testing used Chinese Max |
| Maya installation | Not required |

Other Max major versions require a matching SDK build and separate validation. Use the included DLX with 3ds Max 2024 only.

## Download and install

1. Save your scene. If upgrading, restart Max and do not activate MQD before installing, so its old native plugins remain unloaded.
2. Download the `.mzp` asset from the [latest release](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/releases/latest), drag it into a Max viewport, then restart Max after installation. GitHub's Source code ZIP is for development, not the MZP installer.
3. In the Hotkey Editor, find category **MQD Tools**, action **MQD Quad Draw**. Assign **Ctrl+Shift+Q** or another available shortcut; the installer does not replace your existing bindings.
4. Select one Editable Poly work mesh, choose a different reference object through PolyDraw **Pick**, then activate MQD.
5. Press **Tab** in the active drawing viewport to show/hide settings. Tab inside a parameter field keeps ordinary field navigation. The separate **MQD Settings / MQD 设置** action remains available.

Use a scene copy for initial and post-upgrade checks. Local upgrade testing does not establish compatibility with every clean environment, Max language or modifier stack. [Installation details and compatibility warning](docs/INSTALL.md).

## Main controls

| Action | Result |
|---|---|
| Click an empty part of the reference surface | Place a vertex |
| Drag a recognized vertex, edge or face | Move the component on the reference surface |
| Hold Shift, hover, then click | Preview/create a quad or fill a closed triangle hole |
| Shift-drag a boundary | Extend one boundary edge |
| Ctrl+Shift-drag a boundary | Loop extension |
| Ctrl-click an edge | Insert a loop |
| Ctrl+Alt-click a component | Delete that vertex, edge or face |
| Shift-drag an internal region | Continuous Relax, 72 px default radius, one Undo per changed stroke |
| Tab in the drawing viewport | Show/hide settings without ending drawing; released outside MQD |
| Ctrl+Z / Ctrl+Y | Native Undo/Redo; movement followed by AutoWeld uses two history entries |
| Right-click, leave the tool or select an upper modifier | End MQD without later pulling focus back from the new host context |

### Continuous Relax and hole filling

Hold **Shift** and drag inside the mesh. Short passes refine a local area. Longer sweeps sample the path between pointer events, and holding still adds no extra smoothing. Release the mouse button or Shift to finish the stroke. Press **Tab** to change the brush. The default radius is **72 logical viewport pixels** (144 px diameter), with focus 50 and strength 1. Set the radius to 36 for the smaller brush.

Press Shift while hovering over a hole to preview it. A unique four-edge hole uses its actual rim, including clicks just inside a corner or edge. Ordinary loose points use the nearest four. MQD checks the previewed vertex order, surface layer, neighboring edges, crossings and face orientation before committing. A successful fill immediately redraws the changed viewport area.

**AutoWeld Undo order:** the first Undo restores the welded-away vertex/topology, and the second restores the preceding move. A move without a weld remains one step. Ordinary Undo can continue a valid drawing session; after exit or selecting another modifier, Undo does not reactivate MQD.

## Edit the base cage with a subdivision result above it

![MQD v1.1.0 in 3ds Max 2024: an Editable Poly control cage is edited beneath an OpenSubdiv modifier, with control vertices and subdivided boundaries visible](docs/images/v1.1.0-opensubdiv.png)

This author-supplied trial screenshot shows **OpenSubdiv above an Editable Poly base object**. MQD edits the base control mesh; Max evaluates the upper stack. Evaluated subdivision vertices are not treated as MQD control points. Other modifier shortcut buttons visible in the screenshot **are not a list of supported modifiers**.

Settings open on demand and remember their position. Loaded resources remain available between drawing sessions. Selecting an upper modifier exits drawing so subsequent history follows the normal Max workflow. The warning above applies to all untested stacks.

## Workflow examples and practical benefits

MQD brings a **Maya-inspired, continuous drawing workflow to an existing Max scene**: place points, inspect a preview, create a face, adjust components and extend the mesh. Its gestures and face-creation rules are adapted to Max, rather than being a one-to-one copy of Maya.

### Inspect the connection before creating a quad

![MQD quad preview in 3ds Max 2024: a cyan outline connects four highlighted vertices above the existing blue mesh on a gray reference surface](docs/images/quad-preview.png)

Hold **Shift** and hover to inspect the candidate outline and its four corners, then click to create the face. Release Shift to continue placing points or dragging vertices, edges and faces. The intended benefit is fewer tool changes while deciding the next part of the topology.

### Fill a closed triangle hole without leaving the tool

**Before:** three existing edges enclose a triangular gap.

![Before triangle-hole filling: three existing edges surround a gap in the blue retopology mesh](docs/images/triangle-hole-before.png)

**After:** hold **Shift** over the hole, inspect the candidate and click to fill it, then continue drawing. This operation requires a closed three-edge hole; it does not create a triangle from any three loose points.

![After triangle-hole filling: a new triangular face closes the gap in the blue mesh](docs/images/triangle-hole-after.png)

These are actual-use screenshots with a slight viewpoint change between the before/after images. They illustrate preview and fill behavior, not interaction-speed benchmarks.

### What MQD adds to a Max workflow

- **Less switching:** common point placement, component adjustment and boundary extension operations share one interaction workflow.
- **Feedback before committing:** component highlighting and a Shift candidate preview show the intended connection. Commit revalidates the same vertex set.
- **Native surface controls:** Max PolyDraw's numeric **Offset** remains available for drawing at a distance from the reference surface, alongside the existing Pick workflow.
- **Max-oriented candidate rules:** an invalid nearest-four set produces no candidate instead of a substitute using more distant points; additional checks cover orientation, duplicate faces and local crossings.

Surface offset is **not exclusive to MQD**: Maya Quad Draw also has Surface Offset. Previewing faces and filling triangular holes are Maya-inspired workflow features, not claims of invention. MQD uses its own path sampling and surface projection for Relax. See the [bilingual workflow comparison](docs/WORKFLOW_COMPARISON.md) for trade-offs, official references and implementation pointers.

## Versions and validation

MQD **v1.2.0** uses runtime `1.2.0-max2024` and bridge `0.17.15-max2024-v16-interaction` with the integrated V21 Relax brush.

The candidate passed 62 interaction checks and six fixed-view redraw cases in 3ds Max 2024.2, plus 483 native checks and 86 static checks. Entering from an upper modifier still incurs the cost of switching stack levels in Max. See [testing details](docs/TESTING.md) for the scope and limitations.

## Source and development

- `payload/MayaQuadDraw_Max2024/runtime`: MAXScript runtime.
- `source/native`: C++ sources and Visual Studio projects.
- `tests`: portable rule tests and Max runtime self-test.
- `tools`: native build, package validation and release packaging scripts.

The single V16 DLX includes the V15 input source and V21 brush headers. Supply your own licensed Max installation and SDK; third-party SDK files are not distributed. See [build instructions](docs/BUILD.md) and [third-party notices](THIRD_PARTY_NOTICES.md).

## Feedback and contributions

Please send useful findings back: report bugs or suggestions through [Issues](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/issues/new/choose), or fork the repository and open a [Pull Request](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/pulls) with changes and test results. Feedback and upstream contributions are voluntary. Only share scenes and logs you have permission to publish; MQD does not automatically collect or upload them. [Contribution guide](CONTRIBUTING.md).

The `main` branch may receive documentation and development changes after a release. Use version tags and [Releases](https://github.com/amanter-Zthen/MayaQuadDraw_Max2024/releases) for fixed builds; see the [changelog](CHANGELOG.md). MQD is independent of Autodesk and is not an official Maya or 3ds Max product.
