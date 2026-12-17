/*
    Universal Material Converter (Corona / V-Ray / Physical -> Standard) & Model Modifier Inspector
    Compatible with 3ds Max 2020 - 2027+, Corona 15, V-Ray 7.x, Physical & OpenPBR Materials
    Features:
      - Converts Corona (_CoronaPhysicalMtl, CoronaLegacyMtl, CoronaLayeredMtl, CoronaLightMtl,
        CoronaHairMtl, CoronaSkinMtl, CoronaFabricMtl, CoronaRaySwitchMtl, CoronaSelectMtl,
        CoronaLightOverrideMtl, CoronaShadowCatcherMtl, CoronaVolumeMtl, CoronaToonMtl, etc.)
      - Converts V-Ray (VRayMtl, VRay2SidedMtl, VRayBlendMtl, VRayBumpMtl, VRayMtlWrapper,
        VRayOverrideMtl, VRayLightMtl, VRayCarPaintMtl, VRayCarPaintMtl2, VRayFastSSS2,
        VRayHairNextMtl, VRayALSurfaceMtl, VRaySwitchMtl, etc.)
      - Converts PhysicalMaterial, OpenPBR_Material, Blend, DoubleSided, Multimaterial,
        Shell_Material, TopBottom, Shellac, compositematerial, Advanced_Lighting_Override
      - Recursively converts Corona & V-Ray texture maps (CoronaBitmap, VRayBitmap, CoronaNormal,
        VRayNormalMap, CoronaColor, VRayColor, CoronaColorCorrect, CoronaMix, VRayCompTex,
        CoronaMultiMap, VRayMultiSubTex, CoronaAO, VRayDirt, CoronaTriplanar, VRayTriplanarTex, etc.)
      - Preserves shared material/map instances (graph cache) & supports full Ctrl+Z undo
      - Live Model Modifiers Inspector in UI (list modifiers, inspect objects, select, toggle on/off)
*/

try (destroyDialog UniversalMatConverterRol) catch ()
try (callbacks.removeScripts id:#UniversalMatConverterModRefresh) catch ()

global UniversalMatConverterRol

rollout UniversalMatConverterRol "Universal Material Converter -> Standard & Modifiers" width:520 height:715
(
    -- =========================================================================
    -- Local State & Caches
    -- =========================================================================
    local srcMtlCache = #()
    local dstMtlCache = #()
    local srcTexCache = #()
    local dstTexCache = #()
    local logLines = #()

    -- Modifier inspector data
    local modGroupKeys = #()     -- #( "ClassName|ModName", ... )
    local modGroupObjs = #()     -- #( #(obj1, obj2, ...), ... )
    local modGroupInsts = #()    -- #( #(mod1, mod2, ...), ... )

    -- =========================================================================
    -- UI Layout
    -- =========================================================================
    group "1. Material Scope & Scan"
    (
        radiobuttons rdoScope "Target Scope:" labels:#("Entire Scene", "Selected Objects", "Active Medit Slot") default:1 columns:3 align:#left
        button btnScan "Scan Materials" width:150 height:24 across:2 align:#left
        label lblSummary "Click 'Scan Materials' to inspect scene." align:#left offset:[-70, 4]
    )

    group "2. Conversion Options"
    (
        checkbox chkConvertMaps "Convert Corona / V-Ray Texture Maps -> Standard Maps" checked:true
        checkbox chkConvertWrappers "Convert Complex Mtls (MultiSub / Blend / Layered / 2Sided / Override)" checked:true
        checkbox chkFlattenBlend "Flatten Blend / Layered / 2Sided -> Base Standardmaterial Only" checked:false
        checkbox chkShowViewport "Show Diffuse Maps in Viewport" checked:true
        checkbox chkUpdateMedit "Also Update Compact/Slate Medit Slots (1-24)" checked:true
        checkbox chkHoldBefore "Hold Scene Before Conversion (theHold / Fetch)" checked:false
    )

    group "3. Convert to Standard Material"
    (
        button btnConvert "Convert Materials to Standard" width:486 height:32
        progressbar pbConvert value:0 color:(color 75 185 95) width:486 height:12
        listbox lbxLog "Conversion Log:" items:#() height:6 width:486
    )

    group "4. Model Modifiers Inspector"
    (
        radiobuttons rdoModScope "Modifier Scope:" labels:#("All Scene Models", "Selected Models Only") default:1 columns:2 align:#left
        button btnRefreshMods "Refresh List" width:115 height:24 across:4 align:#left
        button btnSelectModObjs "Select Models" width:115 height:24 align:#left
        button btnToggleMod "Toggle On/Off" width:115 height:24 align:#left
        button btnZoomModObjs "Zoom Extents" width:115 height:24 align:#left
        listbox lbxModifiers "Modifiers Used on Models:" items:#() height:8 width:486
        listbox lbxModObjects "Models Using Selected Modifier (Double-Click to Select):" items:#() height:5 width:486
    )

    -- =========================================================================
    -- Utility Helpers
    -- =========================================================================
    fn addLog msg =
    (
        append logLines msg
        if logLines.count > 200 do deleteItem logLines 1
        lbxLog.items = logLines
        if logLines.count > 0 do lbxLog.selection = logLines.count
    )

    fn clampVal v mn mx =
    (
        if v < mn then mn else if v > mx then mx else v
    )

    fn safeGet obj propName defaultVal =
    (
        local res = defaultVal
        try (
            if isProperty obj propName do (
                local v = getProperty obj propName
                if v != undefined do res = v
            )
        ) catch ()
        res
    )

    fn safeSet obj propName val =
    (
        try (
            if isProperty obj propName do setProperty obj propName val
        ) catch ()
    )

    fn colorAvg01 col =
    (
        if classof col == Color then
            ((col.r + col.g + col.b) / 3.0 / 255.0)
        else
            0.5
    )

    fn scaleColor col factor =
    (
        local f = clampVal factor 0.0 1.0
        color (clampVal (col.r * f) 0.0 255.0) (clampVal (col.g * f) 0.0 255.0) (clampVal (col.b * f) 0.0 255.0)
    )

    fn wrapInvertedOutput tex =
    (
        if tex == undefined then undefined
        else (
            local outMap = Output()
            outMap.name = (tex.name + "_Inv")
            outMap.map1 = tex
            outMap.map1Enabled = true
            outMap.output.invert = true
            outMap
        )
    )

    fn makeSolidColorTex col texName =
    (
        local cc = Color_Correction()
        cc.name = texName
        cc.color = col
        cc
    )

    fn copyStdUVCoords srcCoords dstCoords =
    (
        if srcCoords != undefined and dstCoords != undefined do (
            try (dstCoords.mappingType = safeGet srcCoords #mappingType 0) catch ()
            try (dstCoords.mapping = safeGet srcCoords #mapping 0) catch ()
            try (dstCoords.mapChannel = safeGet srcCoords #mapChannel 1) catch ()
            try (dstCoords.U_Tiling = safeGet srcCoords #U_Tiling 1.0) catch ()
            try (dstCoords.V_Tiling = safeGet srcCoords #V_Tiling 1.0) catch ()
            try (dstCoords.U_Offset = safeGet srcCoords #U_Offset 0.0) catch ()
            try (dstCoords.V_Offset = safeGet srcCoords #V_Offset 0.0) catch ()
            try (dstCoords.W_Angle = safeGet srcCoords #W_Angle 0.0) catch ()
            try (dstCoords.U_Tile = safeGet srcCoords #U_Tile true) catch ()
            try (dstCoords.V_Tile = safeGet srcCoords #V_Tile true) catch ()
            try (dstCoords.U_Mirror = safeGet srcCoords #U_Mirror false) catch ()
            try (dstCoords.V_Mirror = safeGet srcCoords #V_Mirror false) catch ()
            try (dstCoords.realWorldScale = safeGet srcCoords #realWorldScale false) catch ()
            try (dstCoords.Blur = safeGet srcCoords #Blur 1.0) catch ()
        )
    )

    fn copyStdTexOutput srcOut dstOut =
    (
        if srcOut != undefined and dstOut != undefined do (
            try (dstOut.invert = safeGet srcOut #invert false) catch ()
            try (dstOut.clamp = safeGet srcOut #clamp false) catch ()
            try (dstOut.alphaFromRGB = safeGet srcOut #alphaFromRGB false) catch ()
            try (dstOut.RGB_Level = safeGet srcOut #RGB_Level 1.0) catch ()
            try (dstOut.RGB_Offset = safeGet srcOut #RGB_Offset 0.0) catch ()
            try (dstOut.Output_Amount = safeGet srcOut #Output_Amount 1.0) catch ()
            try (dstOut.Bump_Amount = safeGet srcOut #Bump_Amount 1.0) catch ()
        )
    )

    -- =========================================================================
    -- Recursive Texture Map Converter
    -- =========================================================================
    fn convertTexmap srcTex =
    (
        if srcTex == undefined do return undefined
        if not chkConvertMaps.checked do return srcTex

        local cachedIdx = findItem srcTexCache srcTex
        if cachedIdx > 0 do return dstTexCache[cachedIdx]

        local clsStr = (classof srcTex) as string
        local resultTex = srcTex

        -- Register early placeholder to guard against unexpected cycles
        append srcTexCache srcTex
        append dstTexCache srcTex
        local cacheSlot = srcTexCache.count

        case clsStr of
        (
            "CoronaBitmap":
            (
                local bm = Bitmaptexture()
                bm.name = srcTex.name
                local fname = safeGet srcTex #filename ""
                if fname != "" and fname != undefined do (
                    try (bm.filename = fname) catch ()
                )
                try (bm.alphaSource = safeGet srcTex #alphaSource 0) catch ()
                try (bm.monoOutput = safeGet srcTex #monoChannelOutput 0) catch ()
                try (bm.rgbOutput = safeGet srcTex #rgbChannelOutput 0) catch ()
                try (
                    local uvwSc = safeGet srcTex #uvwScale [1,1,1]
                    local uvwOff = safeGet srcTex #uvwOffset [0,0,0]
                    bm.coords.U_Tiling = uvwSc.x
                    bm.coords.V_Tiling = uvwSc.y
                    bm.coords.U_Offset = uvwOff.x
                    bm.coords.V_Offset = uvwOff.y
                    bm.coords.W_Angle = safeGet srcTex #wAngle 0.0
                    bm.coords.mapChannel = safeGet srcTex #uvwChannel 1
                    bm.coords.realWorldScale = safeGet srcTex #realWorldScale false
                    bm.coords.U_Tile = (safeGet srcTex #tilingU 1) != 0
                    bm.coords.V_Tile = (safeGet srcTex #tilingV 1) != 0
                    bm.coords.Blur = safeGet srcTex #filteringBlur 1.0
                ) catch ()
                try (copyStdTexOutput (safeGet srcTex #output undefined) bm.output) catch ()
                resultTex = bm
            )

            "VRayBitmap":
            (
                local bm = Bitmaptexture()
                bm.name = srcTex.name
                local fname = safeGet srcTex #HDRIMapName ""
                if fname == "" or fname == undefined do fname = safeGet srcTex #fileName ""
                if fname != "" and fname != undefined do (
                    try (bm.filename = fname) catch ()
                )
                try (bm.alphaSource = safeGet srcTex #alphaSource 0) catch ()
                try (bm.monoOutput = safeGet srcTex #monoOutput 0) catch ()
                try (bm.rgbOutput = safeGet srcTex #rgbOutput 0) catch ()
                try (copyStdUVCoords (safeGet srcTex #coords undefined) bm.coords) catch ()
                try (copyStdTexOutput (safeGet srcTex #output undefined) bm.output) catch ()
                resultTex = bm
            )

            "CoronaNormal":
            (
                local nb = Normal_Bump()
                nb.name = srcTex.name
                nb.normal_map = convertTexmap (safeGet srcTex #normalMap undefined)
                nb.map1on = (nb.normal_map != undefined)
                nb.mult_spin = safeGet srcTex #multiplier 1.0
                nb.flipred = safeGet srcTex #flipRed false
                nb.flipgreen = safeGet srcTex #flipGreen false
                nb.swap_rg = safeGet srcTex #swapRedGreen false
                local addB = safeGet srcTex #additionalBump undefined
                if (safeGet srcTex #additionalBumpOn false) and addB != undefined do (
                    nb.bump_map = convertTexmap addB
                    nb.map2on = true
                    nb.bump_spin = safeGet srcTex #additionalBumpStrength 1.0
                )
                resultTex = nb
            )

            "VRayNormalMap":
            (
                local nb = Normal_Bump()
                nb.name = srcTex.name
                nb.normal_map = convertTexmap (safeGet srcTex #normal_map undefined)
                nb.map1on = safeGet srcTex #normal_map_on true
                nb.mult_spin = safeGet srcTex #normal_map_multiplier 1.0
                nb.flipred = safeGet srcTex #flip_red false
                nb.flipgreen = safeGet srcTex #flip_green false
                nb.swap_rg = safeGet srcTex #swap_red_and_green false
                local addB = safeGet srcTex #bump_map undefined
                if (safeGet srcTex #bump_map_on false) and addB != undefined do (
                    nb.bump_map = convertTexmap addB
                    nb.map2on = true
                    nb.bump_spin = safeGet srcTex #bump_map_multiplier 1.0
                )
                resultTex = nb
            )

            "CoronaColor":
            (
                local col = safeGet srcTex #color white
                local mult = safeGet srcTex #multiplier 1.0
                resultTex = makeSolidColorTex (scaleColor col mult) srcTex.name
            )

            "VRayColor":
            (
                local col = safeGet srcTex #color gray
                local mult = safeGet srcTex #rgb_multiplier 1.0
                resultTex = makeSolidColorTex (scaleColor col mult) srcTex.name
            )

            "CoronaColorCorrect":
            (
                local cc = Color_Correction()
                cc.name = srcTex.name
                cc.map = convertTexmap (safeGet srcTex #inputTexmap undefined)
                cc.brightness = clampVal ((safeGet srcTex #brightness 0.0) * 100.0) -100.0 100.0
                cc.contrast = clampVal (((safeGet srcTex #contrast 1.0) - 1.0) * 100.0) -100.0 100.0
                cc.saturation = clampVal ((safeGet srcTex #saturation 0.0) * 100.0) -100.0 100.0
                cc.hueShift = clampVal (safeGet srcTex #hue 0.0) -180.0 180.0
                cc.gammaRGB = clampVal (safeGet srcTex #gamma 1.0) 0.01 10.0
                local tCol = safeGet srcTex #tint white
                if tCol != white do (
                    cc.tint = tCol
                    cc.tintStrength = 50.0
                )
                if (safeGet srcTex #invert false) then
                    resultTex = wrapInvertedOutput cc
                else
                    resultTex = cc
            )

            "CoronaMix":
            (
                local mx = Mix()
                mx.name = srcTex.name
                mx.color1 = safeGet srcTex #colorBottom black
                mx.color2 = safeGet srcTex #colorTop white
                if (safeGet srcTex #texmapBottomOn true) do mx.map1 = convertTexmap (safeGet srcTex #texmapBottom undefined)
                if (safeGet srcTex #texmapTopOn true) do mx.map2 = convertTexmap (safeGet srcTex #texmapTop undefined)
                mx.map1Enabled = (mx.map1 != undefined)
                mx.map2Enabled = (mx.map2 != undefined)
                if (safeGet srcTex #texmapMixOn false) do (
                    mx.Mask = convertTexmap (safeGet srcTex #texmapMix undefined)
                    mx.maskEnabled = (mx.Mask != undefined)
                )
                mx.mixAmount = clampVal ((safeGet srcTex #mixAmount 0.5) * 100.0) 0.0 100.0
                resultTex = mx
            )

            "VRayCompTex":
            (
                local mx = Mix()
                mx.name = srcTex.name
                mx.map1 = convertTexmap (safeGet srcTex #sourceA undefined)
                mx.map2 = convertTexmap (safeGet srcTex #sourceB undefined)
                mx.map1Enabled = (mx.map1 != undefined)
                mx.map2Enabled = (mx.map2 != undefined)
                mx.mixAmount = 50.0
                resultTex = mx
            )

            "CoronaAO":
            (
                local unocc = safeGet srcTex #texmapUnoccluded undefined
                local occ = safeGet srcTex #texmapOccluded undefined
                if (safeGet srcTex #texmapUnoccludedOn true) and unocc != undefined then
                    resultTex = convertTexmap unocc
                else if (safeGet srcTex #texmapOccludedOn true) and occ != undefined then
                    resultTex = convertTexmap occ
                else
                    resultTex = makeSolidColorTex (safeGet srcTex #colorUnoccluded white) srcTex.name
            )

            "VRayDirt":
            (
                local unocc = safeGet srcTex #texmap_unoccluded_color undefined
                local occ = safeGet srcTex #texmap_occluded_color undefined
                if (safeGet srcTex #texmap_unoccluded_color_on true) and unocc != undefined then
                    resultTex = convertTexmap unocc
                else if (safeGet srcTex #texmap_occluded_color_on true) and occ != undefined then
                    resultTex = convertTexmap occ
                else
                    resultTex = makeSolidColorTex (safeGet srcTex #unoccluded_color white) srcTex.name
            )

            "CoronaMultiMap":
            (
                local foundMap = undefined
                local tmaps = safeGet srcTex #texmaps #()
                local tons = safeGet srcTex #texmapsOn #()
                for i = 1 to tmaps.count while foundMap == undefined do (
                    local isOn = if i <= tons.count then tons[i] else true
                    if isOn and tmaps[i] != undefined do foundMap = convertTexmap tmaps[i]
                )
                if foundMap != undefined then resultTex = foundMap
                else (
                    local cols = safeGet srcTex #colors #()
                    if cols.count > 0 then resultTex = makeSolidColorTex cols[1] srcTex.name
                )
            )

            "VRayMultiSubTex":
            (
                local foundMap = undefined
                local defMap = safeGet srcTex #default_texmap undefined
                local tmaps = safeGet srcTex #texmap #()
                local tons = safeGet srcTex #texmap_mapOn #()
                for i = 1 to tmaps.count while foundMap == undefined do (
                    local isOn = if i <= tons.count then tons[i] else true
                    if isOn and tmaps[i] != undefined do foundMap = convertTexmap tmaps[i]
                )
                if foundMap == undefined and (safeGet srcTex #default_texmap_on true) and defMap != undefined do
                    foundMap = convertTexmap defMap
                if foundMap != undefined then resultTex = foundMap
                else resultTex = makeSolidColorTex (safeGet srcTex #default_color gray) srcTex.name
            )

            "CoronaTriplanar":
            (
                local t = safeGet srcTex #texmapX undefined
                if t == undefined do t = safeGet srcTex #texmapY undefined
                if t == undefined do t = safeGet srcTex #texmapZ undefined
                if t != undefined then resultTex = convertTexmap t
                else resultTex = makeSolidColorTex (safeGet srcTex #colorX gray) srcTex.name
            )

            "VRayTriplanarTex":
            (
                local t = safeGet srcTex #texture undefined
                if t == undefined do t = safeGet srcTex #texture_y undefined
                if t == undefined do t = safeGet srcTex #texture_z undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "CoronaBumpConverter":
            (
                local t = safeGet srcTex #input undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "VRayBump2Normal":
            (
                local t = safeGet srcTex #bump_map undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "VRayColor2Bump":
            (
                local t = safeGet srcTex #map undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "CoronaMappingRandomizer":
            (
                local t = safeGet srcTex #input undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "CoronaSelect":
            (
                local tmaps = safeGet srcTex #texmaps #()
                local idx = (safeGet srcTex #selected 0) + 1
                if idx >= 1 and idx <= tmaps.count and tmaps[idx] != undefined do
                    resultTex = convertTexmap tmaps[idx]
            )

            "CoronaFrontBack":
            (
                local t = safeGet srcTex #frontTexmap undefined
                if (safeGet srcTex #frontTexmapOn true) and t != undefined then
                    resultTex = convertTexmap t
                else
                    resultTex = makeSolidColorTex (safeGet srcTex #frontColor gray) srcTex.name
            )

            "CoronaRaySwitch":
            (
                local t = safeGet srcTex #directTexmap undefined
                if not (safeGet srcTex #directTexmapOn true) or t == undefined do t = safeGet srcTex #giTexmap undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "VRay2SidedTex":
            (
                local t = safeGet srcTex #texmap_front_color undefined
                if (safeGet srcTex #texmap_front_color_on true) and t != undefined then
                    resultTex = convertTexmap t
                else
                    resultTex = makeSolidColorTex (safeGet srcTex #front_color gray) srcTex.name
            )

            "VRayICC":
            (
                local t = safeGet srcTex #basemap undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "VRayLut":
            (
                local t = safeGet srcTex #basemap undefined
                if t != undefined do resultTex = convertTexmap t
            )

            "VRayOCIO":
            (
                local t = safeGet srcTex #gen_basemap undefined
                if t != undefined do resultTex = convertTexmap t
            )

            default:
            (
                -- Recursively convert sub-texmaps on Standard container maps
                -- (Color_Correction, Normal_Bump, Mix, Falloff, CompositeTexturemap, Output, etc.)
                try (
                    local numSub = getNumSubTexmaps srcTex
                    for i = 1 to numSub do (
                        local subT = getSubTexmap srcTex i
                        if subT != undefined do (
                            local convSub = convertTexmap subT
                            if convSub != subT do setSubTexmap srcTex i convSub
                        )
                    )
                ) catch ()
                resultTex = srcTex
            )
        )

        dstTexCache[cacheSlot] = resultTex
        resultTex
    )

    -- =========================================================================
    -- Helper: Apply Bump & Map Slots Safely to Standardmaterial
    -- =========================================================================
    fn assignStdBump stdMat bumpTex amtVal =
    (
        if bumpTex != undefined do (
            stdMat.bumpMap = convertTexmap bumpTex
            stdMat.bumpMapEnable = true
            stdMat.bumpMapAmount = clampVal amtVal 0.0 100.0
        )
    )

    fn newStdMtl srcName =
    (
        local m = Standardmaterial()
        m.name = srcName
        m.shaderType = 1 -- Blinn
        m.adLock = true
        m.showInViewport = true
        m
    )

    -- =========================================================================
    -- Recursive Material Converter -> Standardmaterial / Standard Multi/Blend
    -- =========================================================================
    fn convertMaterial srcMtl =
    (
        if srcMtl == undefined do return undefined

        local cachedIdx = findItem srcMtlCache srcMtl
        if cachedIdx > 0 do return dstMtlCache[cachedIdx]

        local clsStr = (classof srcMtl) as string
        local resultMtl = srcMtl

        append srcMtlCache srcMtl
        append dstMtlCache srcMtl
        local cacheSlot = srcMtlCache.count

        case clsStr of
        (
            "Standardmaterial":
            (
                -- Still convert any Corona/VRay texmaps nested inside an existing Standardmaterial
                if chkConvertMaps.checked do (
                    try (
                        for i = 1 to (getNumSubTexmaps srcMtl) do (
                            local st = getSubTexmap srcMtl i
                            if st != undefined do (
                                local cst = convertTexmap st
                                if cst != st do setSubTexmap srcMtl i cst
                            )
                        )
                    ) catch ()
                )
                resultMtl = srcMtl
            )

            -- -----------------------------------------------------------------
            -- Container / Composite Materials
            -- -----------------------------------------------------------------
            "Multimaterial":
            (
                if chkConvertWrappers.checked then (
                    for i = 1 to srcMtl.materialList.count do (
                        if srcMtl.materialList[i] != undefined do
                            srcMtl.materialList[i] = convertMaterial srcMtl.materialList[i]
                    )
                )
                resultMtl = srcMtl
            )

            "Blend":
            (
                if chkFlattenBlend.checked then (
                    local baseB = if srcMtl.map1 != undefined then (convertMaterial srcMtl.map1) else (newStdMtl srcMtl.name)
                    baseB.name = srcMtl.name
                    resultMtl = baseB
                ) else (
                    if chkConvertWrappers.checked do (
                        if srcMtl.map1 != undefined do srcMtl.map1 = convertMaterial srcMtl.map1
                        if srcMtl.map2 != undefined do srcMtl.map2 = convertMaterial srcMtl.map2
                        if srcMtl.Mask != undefined do srcMtl.Mask = convertTexmap srcMtl.Mask
                    )
                    resultMtl = srcMtl
                )
            )

            "DoubleSided":
            (
                if chkFlattenBlend.checked then (
                    local baseD = if srcMtl.material1 != undefined then (convertMaterial srcMtl.material1) else (newStdMtl srcMtl.name)
                    try (baseD.twoSided = true) catch ()
                    baseD.name = srcMtl.name
                    resultMtl = baseD
                ) else (
                    if chkConvertWrappers.checked do (
                        if srcMtl.material1 != undefined do srcMtl.material1 = convertMaterial srcMtl.material1
                        if srcMtl.material2 != undefined do srcMtl.material2 = convertMaterial srcMtl.material2
                    )
                    resultMtl = srcMtl
                )
            )

            "TopBottom":
            (
                if chkConvertWrappers.checked do (
                    if srcMtl.topMaterial != undefined do srcMtl.topMaterial = convertMaterial srcMtl.topMaterial
                    if srcMtl.bottomMaterial != undefined do srcMtl.bottomMaterial = convertMaterial srcMtl.bottomMaterial
                )
                resultMtl = srcMtl
            )

            "Shellac":
            (
                if chkConvertWrappers.checked do (
                    if srcMtl.shellacMtl1 != undefined do srcMtl.shellacMtl1 = convertMaterial srcMtl.shellacMtl1
                    if srcMtl.shellacMtl2 != undefined do srcMtl.shellacMtl2 = convertMaterial srcMtl.shellacMtl2
                )
                resultMtl = srcMtl
            )

            "Shell_Material":
            (
                if chkConvertWrappers.checked then (
                    local prefIdx = safeGet srcMtl #viewportMtlIndex 0
                    local chosen = if prefIdx == 1 then (safeGet srcMtl #bakedMaterial undefined) else (safeGet srcMtl #originalMaterial undefined)
                    if chosen == undefined do chosen = safeGet srcMtl #originalMaterial undefined
                    if chosen == undefined do chosen = safeGet srcMtl #bakedMaterial undefined
                    if chosen != undefined then resultMtl = convertMaterial chosen
                    else resultMtl = newStdMtl srcMtl.name
                )
            )

            "compositematerial":
            (
                if chkConvertWrappers.checked do (
                    try (
                        for i = 1 to (getNumSubMtls srcMtl) do (
                            local sm = getSubMtl srcMtl i
                            if sm != undefined do setSubMtl srcMtl i (convertMaterial sm)
                        )
                    ) catch ()
                )
                resultMtl = srcMtl
            )

            "Advanced_Lighting_Override":
            (
                local bm = safeGet srcMtl #baseMaterial undefined
                if bm != undefined then resultMtl = convertMaterial bm
                else resultMtl = newStdMtl srcMtl.name
            )

            "CoronaLayeredMtl":
            (
                local curMtl = convertMaterial (safeGet srcMtl #baseMtl undefined)
                if curMtl == undefined do curMtl = newStdMtl srcMtl.name
                if chkConvertWrappers.checked and not chkFlattenBlend.checked do (
                    local layers = safeGet srcMtl #layers #()
                    local layersOn = safeGet srcMtl #layersOn #()
                    local mixmaps = safeGet srcMtl #mixmaps #()
                    local masksOn = safeGet srcMtl #masksOn #()
                    local amounts = safeGet srcMtl #amounts #()
                    local maskAmts = safeGet srcMtl #maskAmounts #()

                    for i = 1 to layers.count do (
                        local lOn = if i <= layersOn.count then layersOn[i] else true
                        if lOn and layers[i] != undefined do (
                            local coatM = convertMaterial layers[i]
                            local b = Blend()
                            b.name = (srcMtl.name + "_Layer" + (i as string))
                            b.map1 = curMtl
                            b.map2 = coatM
                            local amt = if i <= amounts.count then amounts[i] else 1.0
                            b.mixAmount = clampVal (amt * 100.0) 0.0 100.0
                            local mOn = if i <= masksOn.count then masksOn[i] else true
                            if mOn and i <= mixmaps.count and mixmaps[i] != undefined do (
                                b.Mask = convertTexmap mixmaps[i]
                                b.maskEnabled = (b.Mask != undefined)
                            )
                            curMtl = b
                        )
                    )
                )
                curMtl.name = srcMtl.name
                resultMtl = curMtl
            )

            "VRayBlendMtl":
            (
                local curMtl = convertMaterial (safeGet srcMtl #baseMtl undefined)
                if curMtl == undefined do curMtl = newStdMtl srcMtl.name
                if chkConvertWrappers.checked and not chkFlattenBlend.checked do (
                    local coats = safeGet srcMtl #coatMtl #()
                    local coatOn = safeGet srcMtl #coatMtl_enable #()
                    local blends = safeGet srcMtl #blend #()
                    local texBlends = safeGet srcMtl #texmap_blend #()

                    for i = 1 to coats.count do (
                        local isOn = if i <= coatOn.count then coatOn[i] else false
                        if isOn and coats[i] != undefined do (
                            local coatM = convertMaterial coats[i]
                            local b = Blend()
                            b.name = (srcMtl.name + "_Coat" + (i as string))
                            b.map1 = curMtl
                            b.map2 = coatM
                            local bCol = if i <= blends.count then blends[i] else gray
                            b.mixAmount = clampVal ((colorAvg01 bCol) * 100.0) 0.0 100.0
                            if i <= texBlends.count and texBlends[i] != undefined do (
                                b.Mask = convertTexmap texBlends[i]
                                b.maskEnabled = (b.Mask != undefined)
                            )
                            curMtl = b
                        )
                    )
                )
                curMtl.name = srcMtl.name
                resultMtl = curMtl
            )

            "VRay2SidedMtl":
            (
                local fMtl = convertMaterial (safeGet srcMtl #frontMtl undefined)
                local bOn = safeGet srcMtl #backMtlOn false
                local bMtlRaw = safeGet srcMtl #backMtl undefined
                if chkConvertWrappers.checked and not chkFlattenBlend.checked and bOn and bMtlRaw != undefined and fMtl != undefined then (
                    local ds = DoubleSided()
                    ds.name = srcMtl.name
                    ds.material1 = fMtl
                    ds.material2 = convertMaterial bMtlRaw
                    ds.translucency = clampVal ((colorAvg01 (safeGet srcMtl #translucency gray)) * 100.0) 0.0 100.0
                    resultMtl = ds
                ) else if fMtl != undefined then (
                    try (fMtl.twoSided = true) catch ()
                    fMtl.name = srcMtl.name
                    resultMtl = fMtl
                ) else (
                    resultMtl = newStdMtl srcMtl.name
                )
            )

            "VRayBumpMtl":
            (
                local baseConv = convertMaterial (safeGet srcMtl #base_mtl undefined)
                if baseConv == undefined do baseConv = newStdMtl srcMtl.name
                local bTex = safeGet srcMtl #bump_map undefined
                if classof baseConv == Standardmaterial and bTex != undefined do (
                    if baseConv.bumpMap == undefined then (
                        assignStdBump baseConv bTex ((safeGet srcMtl #Bump_Amount 1.0) * 30.0)
                    ) else (
                        local nb = Normal_Bump()
                        nb.name = (srcMtl.name + "_BumpMerge")
                        nb.normal_map = baseConv.bumpMap
                        nb.bump_map = convertTexmap bTex
                        nb.map2on = true
                        nb.bump_spin = safeGet srcMtl #Bump_Amount 1.0
                        baseConv.bumpMap = nb
                        baseConv.bumpMapEnable = true
                    )
                )
                baseConv.name = srcMtl.name
                resultMtl = baseConv
            )

            "VRayMtlWrapper":
            (
                local bm = convertMaterial (safeGet srcMtl #baseMtl undefined)
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            "CoronaLightOverrideMtl":
            (
                local bm = convertMaterial (safeGet srcMtl #baseMtl undefined)
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            "VRayOverrideMtl":
            (
                local chosen = safeGet srcMtl #baseMtl undefined
                if chosen == undefined do chosen = safeGet srcMtl #giMtl undefined
                if chosen == undefined do chosen = safeGet srcMtl #reflectMtl undefined
                if chosen == undefined do chosen = safeGet srcMtl #refractMtl undefined
                local bm = convertMaterial chosen
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            "CoronaRaySwitchMtl":
            (
                local chosen = if (safeGet srcMtl #directMtlOn true) then (safeGet srcMtl #directMtl undefined) else undefined
                if chosen == undefined and (safeGet srcMtl #giMtlOn true) do chosen = safeGet srcMtl #giMtl undefined
                if chosen == undefined do chosen = safeGet srcMtl #reflectMtl undefined
                if chosen == undefined do chosen = safeGet srcMtl #refractMtl undefined
                local bm = convertMaterial chosen
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            "CoronaSelectMtl":
            (
                local mtls = safeGet srcMtl #materials #()
                local idx = (safeGet srcMtl #selected 0) + 1
                local chosen = if idx >= 1 and idx <= mtls.count then mtls[idx] else undefined
                if chosen == undefined and mtls.count > 0 do chosen = mtls[1]
                local bm = convertMaterial chosen
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            "VRaySwitchMtl":
            (
                local mtls = safeGet srcMtl #switchMtl #()
                local idx = ((safeGet srcMtl #switchNum 0.0) as integer) + 1
                local chosen = if idx >= 1 and idx <= mtls.count then mtls[idx] else undefined
                if chosen == undefined and mtls.count > 0 do chosen = mtls[1]
                local bm = convertMaterial chosen
                if bm == undefined do bm = newStdMtl srcMtl.name
                bm.name = srcMtl.name
                resultMtl = bm
            )

            -- -----------------------------------------------------------------
            -- Corona Physical Material (_CoronaPhysicalMtl / CoronaPhysicalMtl)
            -- -----------------------------------------------------------------
            "_CoronaPhysicalMtl":
            (
                local std = newStdMtl srcMtl.name
                local bCol = safeGet srcMtl #baseColor gray
                local bLvl = safeGet srcMtl #baseLevel 1.0
                std.diffuse = scaleColor bCol bLvl

                if (safeGet srcMtl #baseTexmapOn true) do (
                    local bt = safeGet srcMtl #baseTexmap undefined
                    if bt != undefined do (
                        std.diffuseMap = convertTexmap bt
                        std.diffuseMapEnable = true
                        std.diffuseMapAmount = clampVal (safeGet srcMtl #baseMapAmount 100.0) 0.0 100.0
                    )
                )

                local isMetal = (safeGet srcMtl #metalnessMode 0) == 1
                local rMode = safeGet srcMtl #roughnessMode 0 -- 0=Roughness, 1=Glossiness
                local rVal = safeGet srcMtl #baseRoughness 0.75
                local gloss01 = if rMode == 0 then (1.0 - rVal) else rVal
                std.glossiness = clampVal (gloss01 * 100.0) 0.0 100.0

                if isMetal then (
                    std.specular = std.diffuse
                    std.specularLevel = 80.0
                ) else (
                    std.specular = color 225 225 225
                    std.specularLevel = clampVal (30.0 + gloss01 * 40.0) 0.0 100.0
                )
                std.ior = safeGet srcMtl #baseIor 1.5

                if (safeGet srcMtl #baseRoughnessTexmapOn true) do (
                    local rtTex = safeGet srcMtl #baseRoughnessTexmap undefined
                    if rtTex != undefined do (
                        local convR = convertTexmap rtTex
                        if rMode == 0 do convR = wrapInvertedOutput convR
                        std.glossinessMap = convR
                        std.glossinessMapEnable = true
                        std.glossinessMapAmount = clampVal (safeGet srcMtl #baseRoughnessMapAmount 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #metalnessTexmapOn true) do (
                    local mTex = safeGet srcMtl #metalnessTexmap undefined
                    if mTex != undefined do (
                        std.specularLevelMap = convertTexmap mTex
                        std.specularLevelMapEnable = true
                    )
                )

                local opLvl = safeGet srcMtl #opacityLevel 1.0
                local opCol = safeGet srcMtl #opacityColor white
                local refrAmt = clampVal (safeGet srcMtl #refractionAmount 0.0) 0.0 1.0
                std.opacity = clampVal ((colorAvg01 opCol) * opLvl * (1.0 - refrAmt * 0.85) * 100.0) 0.0 100.0
                if refrAmt > 0.05 do std.filterColor = safeGet srcMtl #thinAbsorptionColor white

                if (safeGet srcMtl #opacityTexmapOn true) do (
                    local opTex = safeGet srcMtl #opacityTexmap undefined
                    if opTex != undefined do (
                        std.opacityMap = convertTexmap opTex
                        std.opacityMapEnable = true
                        std.opacityMapAmount = clampVal (safeGet srcMtl #opacityMapAmount 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #refractionAmountTexmapOn true) do (
                    local rfTex = safeGet srcMtl #refractionAmountTexmap undefined
                    if rfTex != undefined do (
                        std.refractionMap = convertTexmap rfTex
                        std.refractionMapEnable = true
                        std.refractionMapAmount = clampVal (safeGet srcMtl #refractionAmountMapAmount 100.0) 0.0 100.0
                    )
                )

                local siLvl = safeGet srcMtl #selfIllumLevel 0.0
                local siCol = safeGet srcMtl #selfIllumColor white
                local siTex = safeGet srcMtl #selfIllumTexmap undefined
                if siLvl > 0.0 or ((safeGet srcMtl #selfIllumTexmapOn false) and siTex != undefined) do (
                    std.useSelfIllumColor = true
                    std.selfIllumColor = scaleColor siCol siLvl
                    std.selfIllumAmount = clampVal (siLvl * 100.0) 0.0 100.0
                    if (safeGet srcMtl #selfIllumTexmapOn true) and siTex != undefined do (
                        std.selfIllumMap = convertTexmap siTex
                        std.selfIllumMapEnable = true
                        std.selfIllumMapAmount = clampVal (safeGet srcMtl #selfIllumMapAmount 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #baseBumpTexmapOn true) do (
                    local bTex = safeGet srcMtl #baseBumpTexmap undefined
                    if bTex != undefined do assignStdBump std bTex ((safeGet srcMtl #baseBumpMapAmount 1.0) * 30.0)
                )

                if (safeGet srcMtl #displacementTexmapOn true) do (
                    local dTex = safeGet srcMtl #displacementTexmap undefined
                    if dTex != undefined do (
                        std.displacementMap = convertTexmap dTex
                        std.displacementMapEnable = true
                    )
                )

                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- Corona Legacy Material
            -- -----------------------------------------------------------------
            "CoronaLegacyMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = scaleColor (safeGet srcMtl #colorDiffuse gray) (safeGet srcMtl #levelDiffuse 1.0)

                if (safeGet srcMtl #texmapOnDiffuse true) do (
                    local dt = safeGet srcMtl #texmapDiffuse undefined
                    if dt != undefined do (
                        std.diffuseMap = convertTexmap dt
                        std.diffuseMapEnable = true
                        std.diffuseMapAmount = clampVal (safeGet srcMtl #mapamountDiffuse 100.0) 0.0 100.0
                    )
                )

                local reflLvl = safeGet srcMtl #levelReflect 0.0
                local reflCol = safeGet srcMtl #colorReflect white
                std.specular = reflCol
                std.specularLevel = clampVal ((colorAvg01 reflCol) * reflLvl * 100.0) 0.0 100.0
                std.glossiness = clampVal ((safeGet srcMtl #reflectGlossiness 1.0) * 100.0) 0.0 100.0
                std.ior = safeGet srcMtl #ior 1.52

                if (safeGet srcMtl #texmapOnReflect true) do (
                    local rtMap = safeGet srcMtl #texmapReflect undefined
                    if rtMap != undefined do (
                        std.specularMap = convertTexmap rtMap
                        std.specularMapEnable = true
                        std.specularMapAmount = clampVal (safeGet srcMtl #mapamountReflect 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #texmapOnReflectGlossiness true) do (
                    local gtMap = safeGet srcMtl #texmapReflectGlossiness undefined
                    if gtMap != undefined do (
                        std.glossinessMap = convertTexmap gtMap
                        std.glossinessMapEnable = true
                        std.glossinessMapAmount = clampVal (safeGet srcMtl #mapamountReflectGlossiness 100.0) 0.0 100.0
                    )
                )

                local opLvl = safeGet srcMtl #levelOpacity 1.0
                local opCol = safeGet srcMtl #colorOpacity white
                local refrLvl = safeGet srcMtl #levelRefract 0.0
                local refrCol = safeGet srcMtl #colorRefract white
                local refrAvg = (colorAvg01 refrCol) * refrLvl
                std.opacity = clampVal ((colorAvg01 opCol) * opLvl * (1.0 - refrAvg * 0.85) * 100.0) 0.0 100.0
                if refrAvg > 0.05 do std.filterColor = safeGet srcMtl #absorptionColor white

                if (safeGet srcMtl #texmapOnOpacity true) do (
                    local opTex = safeGet srcMtl #texmapOpacity undefined
                    if opTex != undefined do (
                        std.opacityMap = convertTexmap opTex
                        std.opacityMapEnable = true
                        std.opacityMapAmount = clampVal (safeGet srcMtl #mapamountOpacity 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #texmapOnRefract true) do (
                    local rfTex = safeGet srcMtl #texmapRefract undefined
                    if rfTex != undefined do (
                        std.refractionMap = convertTexmap rfTex
                        std.refractionMapEnable = true
                        std.refractionMapAmount = clampVal (safeGet srcMtl #mapamountRefract 100.0) 0.0 100.0
                    )
                )

                local siLvl = safeGet srcMtl #levelSelfIllum 0.0
                local siCol = safeGet srcMtl #colorSelfIllum white
                local siTex = safeGet srcMtl #texmapSelfIllum undefined
                if siLvl > 0.0 or ((safeGet srcMtl #texmapOnSelfIllum false) and siTex != undefined) do (
                    std.useSelfIllumColor = true
                    std.selfIllumColor = scaleColor siCol siLvl
                    std.selfIllumAmount = clampVal (siLvl * 100.0) 0.0 100.0
                    if (safeGet srcMtl #texmapOnSelfIllum true) and siTex != undefined do (
                        std.selfIllumMap = convertTexmap siTex
                        std.selfIllumMapEnable = true
                        std.selfIllumMapAmount = clampVal (safeGet srcMtl #mapamountSelfIllum 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #texmapOnBump true) do (
                    local bTex = safeGet srcMtl #texmapBump undefined
                    if bTex != undefined do assignStdBump std bTex ((safeGet srcMtl #mapamountBump 1.0) * 30.0)
                )

                if (safeGet srcMtl #texmapOnDisplacement true) do (
                    local dTex = safeGet srcMtl #texmapDisplace undefined
                    if dTex != undefined do (
                        std.displacementMap = convertTexmap dTex
                        std.displacementMapEnable = true
                    )
                )

                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- Corona Specialized Materials
            -- -----------------------------------------------------------------
            "CoronaLightMtl":
            (
                local std = newStdMtl srcMtl.name
                local col = safeGet srcMtl #color white
                std.diffuse = col
                std.useSelfIllumColor = true
                std.selfIllumColor = col
                std.selfIllumAmount = 100.0
                std.twoSided = safeGet srcMtl #twosidedEmission false
                if (safeGet srcMtl #texmapOn true) do (
                    local lt = safeGet srcMtl #texmap undefined
                    if lt != undefined do (
                        local cTex = convertTexmap lt
                        std.selfIllumMap = cTex
                        std.selfIllumMapEnable = true
                        std.diffuseMap = cTex
                        std.diffuseMapEnable = true
                    )
                )
                if (safeGet srcMtl #opacityTexmapOn true) do (
                    local ot = safeGet srcMtl #opacityTexmap undefined
                    if ot != undefined do (
                        std.opacityMap = convertTexmap ot
                        std.opacityMapEnable = true
                    )
                )
                resultMtl = std
            )

            "CoronaHairMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = scaleColor (safeGet srcMtl #colorDiffuse (safeGet srcMtl #colorTint gray)) (safeGet srcMtl #levelDiffuse 1.0)
                std.glossiness = clampVal ((safeGet srcMtl #glossiness 0.5) * 100.0) 0.0 100.0
                std.specularLevel = 45.0
                if (safeGet srcMtl #texmapOnDiffuse true) and (safeGet srcMtl #texmapDiffuse undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmapDiffuse
                    std.diffuseMapEnable = true
                )
                if std.diffuseMap == undefined and (safeGet srcMtl #texmapOnTint true) and (safeGet srcMtl #texmapTint undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmapTint
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmapOnOpacity true) and (safeGet srcMtl #texmapOpacity undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.texmapOpacity
                    std.opacityMapEnable = true
                )
                if (safeGet srcMtl #texmapOnBump true) and (safeGet srcMtl #texmapBump undefined) != undefined do
                    assignStdBump std srcMtl.texmapBump ((safeGet srcMtl #mapamountBump 1.0) * 30.0)
                resultMtl = std
            )

            "CoronaSkinMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #skinColor (color 210 165 140)
                std.glossiness = clampVal ((safeGet srcMtl #reflection1Glossiness 0.5) * 100.0) 0.0 100.0
                std.specularLevel = clampVal ((safeGet srcMtl #reflection1Level 0.3) * 60.0) 0.0 100.0
                if (safeGet srcMtl #texmapOnSkinColor true) and (safeGet srcMtl #texmapSkinColor undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmapSkinColor
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmapOnBump true) and (safeGet srcMtl #texmapBump undefined) != undefined do
                    assignStdBump std srcMtl.texmapBump ((safeGet srcMtl #mapamountBump 1.0) * 30.0)
                resultMtl = std
            )

            "CoronaFabricMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #fabricHBaseColor gray
                std.glossiness = clampVal ((1.0 - (safeGet srcMtl #fabricRoughness 0.8)) * 100.0) 0.0 100.0
                std.specularLevel = 15.0
                if (safeGet srcMtl #fabricHBaseColorTexmapOn true) and (safeGet srcMtl #fabricHBaseColorTexmap undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.fabricHBaseColorTexmap
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #fabricOpacityColorTexmapOn true) and (safeGet srcMtl #fabricOpacityColorTexmap undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.fabricOpacityColorTexmap
                    std.opacityMapEnable = true
                )
                if (safeGet srcMtl #fabricBumpTexmapOn true) and (safeGet srcMtl #fabricBumpTexmap undefined) != undefined do
                    assignStdBump std srcMtl.fabricBumpTexmap ((safeGet srcMtl #fabricBumpMapAmount 1.0) * 30.0)
                resultMtl = std
            )

            "CoronaToonMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #diffuseColor gray
                std.glossiness = clampVal ((1.0 - (safeGet srcMtl #roughness 0.7)) * 100.0) 0.0 100.0
                if (safeGet srcMtl #diffuseColorUseMap true) and (safeGet srcMtl #diffuseColorTexmap undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.diffuseColorTexmap
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #opacityColorUseMap true) and (safeGet srcMtl #opacityColorTexmap undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.opacityColorTexmap
                    std.opacityMapEnable = true
                )
                resultMtl = std
            )

            "CoronaShadowCatcherMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #backplateColor gray
                if (safeGet srcMtl #backplateTexmapOn true) and (safeGet srcMtl #backplateTexmap undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.backplateTexmap
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #bumpOn true) and (safeGet srcMtl #bump undefined) != undefined do
                    assignStdBump std srcMtl.bump ((safeGet srcMtl #bumpAmount 1.0) * 30.0)
                resultMtl = std
            )

            "CoronaVolumeMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #scatteringColor (safeGet srcMtl #absorptionColor gray)
                std.opacity = 25.0
                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- V-Ray Material (VRayMtl)
            -- -----------------------------------------------------------------
            "VRayMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #diffuse gray
                std.twoSided = safeGet srcMtl #option_doubleSided false

                if (safeGet srcMtl #texmap_diffuse_on true) do (
                    local dt = safeGet srcMtl #texmap_diffuse undefined
                    if dt != undefined do (
                        std.diffuseMap = convertTexmap dt
                        std.diffuseMapEnable = true
                        std.diffuseMapAmount = clampVal (safeGet srcMtl #texmap_diffuse_multiplier 100.0) 0.0 100.0
                    )
                )

                local reflCol = safeGet srcMtl #reflection black
                local reflW = safeGet srcMtl #reflection_weight 1.0
                local metalness = safeGet srcMtl #reflection_metalness 0.0
                local reflAvg = (colorAvg01 reflCol) * reflW
                local useRough = safeGet srcMtl #brdf_useRoughness false
                local rgVal = safeGet srcMtl #reflection_glossiness 1.0
                local gloss01 = if useRough then (1.0 - rgVal) else rgVal

                if metalness > 0.5 then
                    std.specular = std.diffuse
                else
                    std.specular = reflCol

                std.specularLevel = clampVal ((amax #(reflAvg, metalness)) * 100.0) 0.0 100.0
                std.glossiness = clampVal (gloss01 * 100.0) 0.0 100.0
                std.ior = safeGet srcMtl #refraction_ior 1.6

                if (safeGet srcMtl #texmap_reflection_on true) do (
                    local rtMap = safeGet srcMtl #texmap_reflection undefined
                    if rtMap != undefined do (
                        std.specularMap = convertTexmap rtMap
                        std.specularMapEnable = true
                        std.specularMapAmount = clampVal (safeGet srcMtl #texmap_reflection_multiplier 100.0) 0.0 100.0
                    )
                )

                local gMap = undefined
                local gMult = 100.0
                if (safeGet srcMtl #texmap_reflectionGlossiness_on true) and (safeGet srcMtl #texmap_reflectionGlossiness undefined) != undefined then (
                    gMap = convertTexmap srcMtl.texmap_reflectionGlossiness
                    if useRough do gMap = wrapInvertedOutput gMap
                    gMult = safeGet srcMtl #texmap_reflectionGlossiness_multiplier 100.0
                ) else if (safeGet srcMtl #texmap_roughness_on true) and (safeGet srcMtl #texmap_roughness undefined) != undefined then (
                    gMap = wrapInvertedOutput (convertTexmap srcMtl.texmap_roughness)
                    gMult = safeGet srcMtl #texmap_roughness_multiplier 100.0
                )
                if gMap != undefined do (
                    std.glossinessMap = gMap
                    std.glossinessMapEnable = true
                    std.glossinessMapAmount = clampVal gMult 0.0 100.0
                )

                local refrCol = safeGet srcMtl #refraction black
                local refrAvg = colorAvg01 refrCol
                std.opacity = clampVal ((1.0 - refrAvg * 0.85) * 100.0) 0.0 100.0
                if refrAvg > 0.05 do std.filterColor = safeGet srcMtl #refraction_fogColor white

                if (safeGet srcMtl #texmap_opacity_on true) do (
                    local opTex = safeGet srcMtl #texmap_opacity undefined
                    if opTex != undefined do (
                        std.opacityMap = convertTexmap opTex
                        std.opacityMapEnable = true
                        std.opacityMapAmount = clampVal (safeGet srcMtl #texmap_opacity_multiplier 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #texmap_refraction_on true) do (
                    local rfTex = safeGet srcMtl #texmap_refraction undefined
                    if rfTex != undefined do (
                        std.refractionMap = convertTexmap rfTex
                        std.refractionMapEnable = true
                        std.refractionMapAmount = clampVal (safeGet srcMtl #texmap_refraction_multiplier 100.0) 0.0 100.0
                    )
                )

                local siCol = safeGet srcMtl #selfIllumination black
                local siMult = safeGet srcMtl #selfIllumination_multiplier 1.0
                local siTex = safeGet srcMtl #texmap_self_illumination undefined
                if (colorAvg01 siCol) > 0.0 or ((safeGet srcMtl #texmap_self_illumination_on false) and siTex != undefined) do (
                    std.useSelfIllumColor = true
                    std.selfIllumColor = scaleColor siCol siMult
                    std.selfIllumAmount = clampVal (siMult * 100.0) 0.0 100.0
                    if (safeGet srcMtl #texmap_self_illumination_on true) and siTex != undefined do (
                        std.selfIllumMap = convertTexmap siTex
                        std.selfIllumMapEnable = true
                        std.selfIllumMapAmount = clampVal (safeGet srcMtl #texmap_self_illumination_multiplier 100.0) 0.0 100.0
                    )
                )

                if (safeGet srcMtl #texmap_bump_on true) do (
                    local bTex = safeGet srcMtl #texmap_bump undefined
                    if bTex != undefined do assignStdBump std bTex (safeGet srcMtl #texmap_bump_multiplier 30.0)
                )

                if (safeGet srcMtl #texmap_displacement_on true) do (
                    local dTex = safeGet srcMtl #texmap_displacement undefined
                    if dTex != undefined do (
                        std.displacementMap = convertTexmap dTex
                        std.displacementMapEnable = true
                        std.displacementMapAmount = clampVal (safeGet srcMtl #texmap_displacement_multiplier 100.0) 0.0 100.0
                    )
                )

                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- V-Ray Specialized Materials
            -- -----------------------------------------------------------------
            "VRayLightMtl":
            (
                local std = newStdMtl srcMtl.name
                local col = safeGet srcMtl #color white
                std.diffuse = col
                std.useSelfIllumColor = true
                std.selfIllumColor = col
                std.selfIllumAmount = 100.0
                std.twoSided = safeGet srcMtl #twoSided false
                if (safeGet srcMtl #texmap_on true) and (safeGet srcMtl #texmap undefined) != undefined do (
                    local ct = convertTexmap srcMtl.texmap
                    std.selfIllumMap = ct
                    std.selfIllumMapEnable = true
                    std.diffuseMap = ct
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #opacity_texmap_on true) and (safeGet srcMtl #opacity_texmap undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.opacity_texmap
                    std.opacityMapEnable = true
                )
                resultMtl = std
            )

            "VRayCarPaintMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #base_color gray
                std.specular = safeGet srcMtl #coat_color white
                std.specularLevel = clampVal ((safeGet srcMtl #coat_strength 0.8) * 100.0) 0.0 100.0
                std.glossiness = clampVal ((safeGet srcMtl #coat_glossiness 0.9) * 100.0) 0.0 100.0
                std.twoSided = safeGet srcMtl #double_sided false
                if (safeGet srcMtl #texmap_base_color_on true) and (safeGet srcMtl #texmap_base_color undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmap_base_color
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmap_base_bump_on true) and (safeGet srcMtl #texmap_base_bump undefined) != undefined do
                    assignStdBump std srcMtl.texmap_base_bump (safeGet srcMtl #texmap_base_bump_multiplier 30.0)
                resultMtl = std
            )

            "VRayCarPaintMtl2":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #base_color gray
                std.specular = safeGet srcMtl #coat_color white
                std.specularLevel = clampVal ((safeGet srcMtl #coat_amount 0.8) * 100.0) 0.0 100.0
                std.glossiness = clampVal ((safeGet srcMtl #coat_glossiness 0.9) * 100.0) 0.0 100.0
                std.twoSided = safeGet srcMtl #double_sided false
                if (safeGet srcMtl #texmap_base_color_on true) and (safeGet srcMtl #texmap_base_color undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmap_base_color
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmap_base_bump_on true) and (safeGet srcMtl #texmap_base_bump undefined) != undefined do
                    assignStdBump std srcMtl.texmap_base_bump (safeGet srcMtl #texmap_base_bump_multiplier 30.0)
                resultMtl = std
            )

            "VRayFastSSS2":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #diffuse_color (safeGet srcMtl #sub_surface_color gray)
                std.specular = safeGet srcMtl #specular_color white
                std.specularLevel = clampVal ((safeGet srcMtl #specular_amount 0.5) * 100.0) 0.0 100.0
                std.glossiness = clampVal ((safeGet srcMtl #specular_glossiness 0.6) * 100.0) 0.0 100.0
                if (safeGet srcMtl #texmap_diffuse_color_on true) and (safeGet srcMtl #texmap_diffuse_color undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmap_diffuse_color
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmap_opacity_on true) and (safeGet srcMtl #texmap_opacity undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.texmap_opacity
                    std.opacityMapEnable = true
                )
                if (safeGet srcMtl #texmap_bump_on true) and (safeGet srcMtl #texmap_bump undefined) != undefined do
                    assignStdBump std srcMtl.texmap_bump (safeGet srcMtl #texmap_bump_multiplier 30.0)
                resultMtl = std
            )

            "VRayHairNextMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #diffuse_color (safeGet srcMtl #dye_color gray)
                std.glossiness = clampVal ((safeGet srcMtl #glossiness 0.6) * 100.0) 0.0 100.0
                std.opacity = clampVal ((safeGet srcMtl #opacity 1.0) * 100.0) 0.0 100.0
                if (safeGet srcMtl #texmap_diffuse_color_on true) and (safeGet srcMtl #texmap_diffuse_color undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.texmap_diffuse_color
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #texmap_opacity_on true) and (safeGet srcMtl #texmap_opacity undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.texmap_opacity
                    std.opacityMapEnable = true
                )
                resultMtl = std
            )

            "VRayALSurfaceMtl":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = safeGet srcMtl #diffuse_color gray
                std.opacity = clampVal ((safeGet srcMtl #opacity 1.0) * 100.0) 0.0 100.0
                std.glossiness = clampVal ((1.0 - (safeGet srcMtl #reflect1_roughness 0.4)) * 100.0) 0.0 100.0
                std.specularLevel = clampVal ((safeGet srcMtl #reflect1_strength 0.5) * 80.0) 0.0 100.0
                if (safeGet srcMtl #diffuse_color_texture_on true) and (safeGet srcMtl #diffuse_color_texture undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.diffuse_color_texture
                    std.diffuseMapEnable = true
                )
                if (safeGet srcMtl #opacity_texture_on true) and (safeGet srcMtl #opacity_texture undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.opacity_texture
                    std.opacityMapEnable = true
                )
                if (safeGet srcMtl #bump_texture_on true) and (safeGet srcMtl #bump_texture undefined) != undefined do
                    assignStdBump std srcMtl.bump_texture (safeGet srcMtl #bump_texture_multiplier 30.0)
                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- Autodesk Physical Material & OpenPBR_Material
            -- -----------------------------------------------------------------
            "PhysicalMaterial":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = scaleColor (safeGet srcMtl #Base_Color gray) (safeGet srcMtl #base_weight 1.0)

                if (safeGet srcMtl #base_color_map_on true) do (
                    local bt = safeGet srcMtl #base_color_map undefined
                    if bt != undefined do (
                        std.diffuseMap = convertTexmap bt
                        std.diffuseMapEnable = true
                    )
                )

                local rInv = safeGet srcMtl #roughness_inv false
                local rVal = safeGet srcMtl #roughness 0.3
                local gloss01 = if rInv then rVal else (1.0 - rVal)
                local metal = safeGet srcMtl #metalness 0.0
                local refl = safeGet srcMtl #reflectivity 1.0

                std.glossiness = clampVal (gloss01 * 100.0) 0.0 100.0
                std.specular = if metal > 0.5 then std.diffuse else (safeGet srcMtl #refl_color white)
                std.specularLevel = clampVal ((amax #(refl * 0.5, metal)) * 100.0) 0.0 100.0
                std.ior = safeGet srcMtl #trans_ior 1.52

                if (safeGet srcMtl #roughness_map_on true) do (
                    local rTex = safeGet srcMtl #roughness_map undefined
                    if rTex != undefined do (
                        local convR = convertTexmap rTex
                        if not rInv do convR = wrapInvertedOutput convR
                        std.glossinessMap = convR
                        std.glossinessMapEnable = true
                    )
                )

                if (safeGet srcMtl #refl_color_map_on true) and (safeGet srcMtl #refl_color_map undefined) != undefined do (
                    std.specularMap = convertTexmap srcMtl.refl_color_map
                    std.specularMapEnable = true
                )

                if (safeGet srcMtl #metalness_map_on true) and (safeGet srcMtl #metalness_map undefined) != undefined do (
                    std.specularLevelMap = convertTexmap srcMtl.metalness_map
                    std.specularLevelMapEnable = true
                )

                local trans = clampVal (safeGet srcMtl #Transparency 0.0) 0.0 1.0
                std.opacity = clampVal ((1.0 - trans * 0.85) * 100.0) 0.0 100.0
                if trans > 0.05 do std.filterColor = safeGet srcMtl #trans_color white

                if (safeGet srcMtl #cutout_map_on true) and (safeGet srcMtl #cutout_map undefined) != undefined then (
                    std.opacityMap = convertTexmap srcMtl.cutout_map
                    std.opacityMapEnable = true
                ) else if (safeGet srcMtl #transparency_map_on true) and (safeGet srcMtl #transparency_map undefined) != undefined do (
                    std.refractionMap = convertTexmap srcMtl.transparency_map
                    std.refractionMapEnable = true
                )

                local emitW = safeGet srcMtl #emission 0.0
                local emitCol = safeGet srcMtl #emit_color black
                local emitTex = safeGet srcMtl #emit_color_map undefined
                if emitW > 0.0 and ((colorAvg01 emitCol) > 0.0 or ((safeGet srcMtl #emit_color_map_on false) and emitTex != undefined)) do (
                    std.useSelfIllumColor = true
                    std.selfIllumColor = scaleColor emitCol emitW
                    std.selfIllumAmount = clampVal (emitW * 100.0) 0.0 100.0
                    if (safeGet srcMtl #emit_color_map_on true) and emitTex != undefined do (
                        std.selfIllumMap = convertTexmap emitTex
                        std.selfIllumMapEnable = true
                    )
                )

                if (safeGet srcMtl #bump_map_on true) and (safeGet srcMtl #bump_map undefined) != undefined do
                    assignStdBump std srcMtl.bump_map ((safeGet srcMtl #bump_map_amt 0.3) * 100.0)

                if (safeGet srcMtl #displacement_map_on true) and (safeGet srcMtl #displacement_map undefined) != undefined do (
                    std.displacementMap = convertTexmap srcMtl.displacement_map
                    std.displacementMapEnable = true
                )

                resultMtl = std
            )

            "OpenPBR_Material":
            (
                local std = newStdMtl srcMtl.name
                std.diffuse = scaleColor (safeGet srcMtl #base_color gray) (safeGet srcMtl #base_weight 1.0)
                if (safeGet srcMtl #base_color_map_on true) and (safeGet srcMtl #base_color_map undefined) != undefined do (
                    std.diffuseMap = convertTexmap srcMtl.base_color_map
                    std.diffuseMapEnable = true
                )
                local rVal = safeGet srcMtl #specular_roughness 0.3
                local metal = safeGet srcMtl #base_metalness 0.0
                std.glossiness = clampVal ((1.0 - rVal) * 100.0) 0.0 100.0
                std.specular = if metal > 0.5 then std.diffuse else (safeGet srcMtl #specular_color white)
                std.specularLevel = clampVal ((amax #(0.5, metal)) * 100.0) 0.0 100.0
                std.ior = safeGet srcMtl #specular_ior 1.5
                if (safeGet srcMtl #specular_roughness_map_on true) and (safeGet srcMtl #specular_roughness_map undefined) != undefined do (
                    std.glossinessMap = wrapInvertedOutput (convertTexmap srcMtl.specular_roughness_map)
                    std.glossinessMapEnable = true
                )
                if (safeGet srcMtl #geometry_opacity_map undefined) != undefined do (
                    std.opacityMap = convertTexmap srcMtl.geometry_opacity_map
                    std.opacityMapEnable = true
                )
                local transW = safeGet srcMtl #transmission_weight 0.0
                std.opacity = clampVal ((1.0 - transW * 0.85) * 100.0) 0.0 100.0
                if (safeGet srcMtl #bump_map undefined) != undefined do
                    assignStdBump std srcMtl.bump_map ((safeGet srcMtl #bump_amt 1.0) * 30.0)
                resultMtl = std
            )

            -- -----------------------------------------------------------------
            -- Generic Smart Fallback for Any Other Corona / V-Ray / Third-Party Mtl
            -- -----------------------------------------------------------------
            default:
            (
                -- First check if it's an unknown wrapper with sub-materials
                local nSubM = 0
                try (nSubM = getNumSubMtls srcMtl) catch ()
                if nSubM > 0 and chkConvertWrappers.checked then (
                    local firstSub = undefined
                    for i = 1 to nSubM while firstSub == undefined do (
                        try (firstSub = getSubMtl srcMtl i) catch ()
                    )
                    if firstSub != undefined then
                        resultMtl = convertMaterial firstSub
                    else
                        resultMtl = newStdMtl srcMtl.name
                ) else (
                    local std = newStdMtl srcMtl.name
                    -- Probe common diffuse color names
                    for p in #(#diffuse, #colorDiffuse, #baseColor, #base_color, #diffuse_color, #color) do (
                        if isProperty srcMtl p do (
                            local v = safeGet srcMtl p undefined
                            if classof v == Color do (std.diffuse = v; exit)
                        )
                    )
                    -- Probe common diffuse map names
                    for p in #(#texmapDiffuse, #texmap_diffuse, #baseTexmap, #base_color_map, #diffuse_color_texture, #texmap) do (
                        if isProperty srcMtl p do (
                            local t = safeGet srcMtl p undefined
                            if t != undefined do (
                                std.diffuseMap = convertTexmap t
                                std.diffuseMapEnable = true
                                exit
                            )
                        )
                    )
                    -- Probe common bump map names
                    for p in #(#texmapBump, #texmap_bump, #baseBumpTexmap, #bump_map, #bump_texture, #texmap_base_bump) do (
                        if isProperty srcMtl p do (
                            local t = safeGet srcMtl p undefined
                            if t != undefined do (
                                assignStdBump std t 30.0
                                exit
                            )
                        )
                    )
                    -- Probe common opacity map names
                    for p in #(#texmapOpacity, #texmap_opacity, #opacityTexmap, #cutout_map, #opacity_texture) do (
                        if isProperty srcMtl p do (
                            local t = safeGet srcMtl p undefined
                            if t != undefined do (
                                std.opacityMap = convertTexmap t
                                std.opacityMapEnable = true
                                exit
                            )
                        )
                    )
                    resultMtl = std
                )
            )
        )

        dstMtlCache[cacheSlot] = resultMtl
        resultMtl
    )

    -- =========================================================================
    -- Viewport Preview Helper
    -- =========================================================================
    fn enableViewportMaps mat =
    (
        if mat == undefined do return ok
        local clsStr = (classof mat) as string
        if clsStr == "Standardmaterial" then (
            if mat.diffuseMap != undefined do (
                try (showTextureMap mat mat.diffuseMap on) catch (try (showTextureMap mat on) catch ())
            )
        ) else (
            try (
                for i = 1 to (getNumSubMtls mat) do (
                    local sm = getSubMtl mat i
                    if sm != undefined do enableViewportMaps sm
                )
            ) catch ()
        )
    )

    -- =========================================================================
    -- Material Scan & Counting
    -- =========================================================================
    fn classifyMtlTree mtl counts visited =
    (
        if mtl == undefined do return ok
        if findItem visited mtl > 0 do return ok
        append visited mtl

        local clsStr = (classof mtl) as string
        if matchPattern clsStr pattern:"*Corona*" then
            counts[1] += 1
        else if matchPattern clsStr pattern:"*VRay*" then
            counts[2] += 1
        else if clsStr == "PhysicalMaterial" or clsStr == "OpenPBR_Material" then
            counts[3] += 1
        else if clsStr == "Standardmaterial" then
            counts[4] += 1
        else
            counts[5] += 1

        try (
            for i = 1 to (getNumSubMtls mtl) do
                classifyMtlTree (getSubMtl mtl i) counts visited
        ) catch ()
    )

    fn getTargetObjects =
    (
        case rdoScope.state of
        (
            1: for o in objects where o.material != undefined collect o
            2: for o in selection where o.material != undefined collect o
            default: #()
        )
    )

    fn scanMaterials =
    (
        local counts = #(0, 0, 0, 0, 0) -- Corona, VRay, Physical/OpenPBR, Standard, Container/Other
        local visited = #()

        if rdoScope.state == 3 then (
            local m = meditMaterials[activeMeditSlot]
            classifyMtlTree m counts visited
        ) else (
            local objs = getTargetObjects()
            for o in objs do classifyMtlTree o.material counts visited
        )

        lblSummary.text = "Corona: " + (counts[1] as string) + " | VRay: " + (counts[2] as string) + " | Phys: " + (counts[3] as string) + " | Std: " + (counts[4] as string) + " | Wrap/Other: " + (counts[5] as string)
    )

    -- =========================================================================
    -- Modifier Inspector Logic
    -- =========================================================================
    fn refreshModifierList =
    (
        modGroupKeys = #()
        modGroupObjs = #()
        modGroupInsts = #()

        local srcObjs = if rdoModScope.state == 2 then (selection as array) else (objects as array)

        for o in srcObjs do (
            for m in o.modifiers do (
                local clsStr = (classof m) as string
                local key = clsStr + " :: " + m.name
                local idx = findItem modGroupKeys key
                if idx == 0 do (
                    append modGroupKeys key
                    append modGroupObjs #()
                    append modGroupInsts #()
                    idx = modGroupKeys.count
                )
                if findItem modGroupObjs[idx] o == 0 do append modGroupObjs[idx] o
                append modGroupInsts[idx] m
            )
        )

        local dispItems = #()
        for i = 1 to modGroupKeys.count do (
            local onCnt = 0
            for md in modGroupInsts[i] do if md.enabled do onCnt += 1
            local stateStr = if onCnt == modGroupInsts[i].count then "ON" else if onCnt == 0 then "OFF" else "MIXED"
            append dispItems (modGroupKeys[i] + "  [" + (modGroupObjs[i].count as string) + " models | " + stateStr + "]")
        )

        if dispItems.count == 0 then (
            lbxModifiers.items = #("<No modifiers found in selected scope>")
            lbxModObjects.items = #()
        ) else (
            local prevSel = lbxModifiers.selection
            lbxModifiers.items = dispItems
            if prevSel >= 1 and prevSel <= dispItems.count then lbxModifiers.selection = prevSel else lbxModifiers.selection = 1
            local sIdx = lbxModifiers.selection
            if sIdx >= 1 and sIdx <= modGroupObjs.count then
                lbxModObjects.items = for o in modGroupObjs[sIdx] collect (o.name + "  (" + ((classof o) as string) + ")")
            else
                lbxModObjects.items = #()
        )
    )

    fn updateModObjectsList =
    (
        local idx = lbxModifiers.selection
        if idx >= 1 and idx <= modGroupObjs.count then
            lbxModObjects.items = for o in modGroupObjs[idx] collect (o.name + "  (" + ((classof o) as string) + ")")
        else
            lbxModObjects.items = #()
    )

    -- =========================================================================
    -- Event Handlers
    -- =========================================================================
    on UniversalMatConverterRol open do
    (
        scanMaterials()
        refreshModifierList()
        addLog "Ready. Scan or click 'Convert Materials to Standard'."
        callbacks.addScript #selectionSetChanged "if UniversalMatConverterRol != undefined and UniversalMatConverterRol.isDisplayed do (UniversalMatConverterRol.refreshModifierList(); UniversalMatConverterRol.scanMaterials())" id:#UniversalMatConverterModRefresh
    )

    on UniversalMatConverterRol close do
    (
        try (callbacks.removeScripts id:#UniversalMatConverterModRefresh) catch ()
    )

    on rdoScope changed state do scanMaterials()
    on btnScan pressed do scanMaterials()

    on btnConvert pressed do
    (
        srcMtlCache = #()
        dstMtlCache = #()
        srcTexCache = #()
        dstTexCache = #()
        logLines = #()
        pbConvert.value = 0

        if chkHoldBefore.checked do (
            try (holdMaxFile()) catch ()
            addLog "Scene held via holdMaxFile()."
        )

        undo "Convert Materials to Standard" on
        (
            if rdoScope.state == 3 then (
                local slotIdx = activeMeditSlot
                local oldM = meditMaterials[slotIdx]
                if oldM != undefined then (
                    local newM = convertMaterial oldM
                    meditMaterials[slotIdx] = newM
                    if chkShowViewport.checked do enableViewportMaps newM
                    addLog ("Converted Medit Slot " + (slotIdx as string) + ": " + oldM.name + " -> " + ((classof newM) as string))
                ) else (
                    addLog ("Active Medit Slot " + (slotIdx as string) + " is empty.")
                )
                pbConvert.value = 100
            ) else (
                local objs = getTargetObjects()
                if objs.count == 0 then (
                    addLog "No objects with materials found in selected scope."
                ) else (
                    for i = 1 to objs.count do (
                        local o = objs[i]
                        local oldM = o.material
                        local newM = convertMaterial oldM
                        if newM != undefined do (
                            o.material = newM
                            if chkShowViewport.checked do enableViewportMaps newM
                        )
                        pbConvert.value = (100.0 * i / objs.count)
                    )
                    addLog ("Processed " + (objs.count as string) + " objects; converted " + (srcMtlCache.count as string) + " unique materials, " + (srcTexCache.count as string) + " unique maps.")
                )

                if chkUpdateMedit.checked do (
                    local medCount = 0
                    for i = 1 to meditMaterials.count do (
                        local mm = meditMaterials[i]
                        if mm != undefined do (
                            local idx = findItem srcMtlCache mm
                            if idx > 0 then (
                                meditMaterials[i] = dstMtlCache[idx]
                                medCount += 1
                            ) else if rdoScope.state == 1 then (
                                local newM = convertMaterial mm
                                if newM != mm do (
                                    meditMaterials[i] = newM
                                    medCount += 1
                                )
                            )
                        )
                    )
                    if medCount > 0 do addLog ("Updated " + (medCount as string) + " Material Editor slots.")
                )
            )
        )

        try (UpdateSceneMaterialLib()) catch ()
        scanMaterials()
        addLog "Done!"
    )

    on rdoModScope changed state do refreshModifierList()
    on btnRefreshMods pressed do refreshModifierList()

    on lbxModifiers selected idx do updateModObjectsList()

    on btnSelectModObjs pressed do
    (
        local idx = lbxModifiers.selection
        if idx >= 1 and idx <= modGroupObjs.count do (
            clearSelection()
            select modGroupObjs[idx]
        )
    )

    on btnZoomModObjs pressed do
    (
        local idx = lbxModifiers.selection
        if idx >= 1 and idx <= modGroupObjs.count do (
            select modGroupObjs[idx]
            max zoomext sel
        )
    )

    on btnToggleMod pressed do
    (
        local idx = lbxModifiers.selection
        if idx >= 1 and idx <= modGroupInsts.count do (
            local anyOn = false
            for md in modGroupInsts[idx] do if md.enabled do anyOn = true
            local newState = not anyOn
            undo "Toggle Modifier State" on (
                for md in modGroupInsts[idx] do md.enabled = newState
            )
            refreshModifierList()
        )
    )

    on lbxModObjects doubleClicked oIdx do
    (
        local mIdx = lbxModifiers.selection
        if mIdx >= 1 and mIdx <= modGroupObjs.count and oIdx >= 1 and oIdx <= modGroupObjs[mIdx].count do (
            select modGroupObjs[mIdx][oIdx]
            max zoomext sel
        )
    )
)

createDialog UniversalMatConverterRol style:#(#style_titlebar, #style_border, #style_sysmenu, #style_minimizebox)
