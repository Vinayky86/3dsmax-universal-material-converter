# 3ds Max Universal Material Converter & Modifier Inspector

A MAXScript utility for **Autodesk 3ds Max (2020 – 2027+)** that converts **Corona**, **V-Ray**, **Physical**, and **OpenPBR** materials (along with their texture map graphs) into **Standard (`Standardmaterial`)** materials, and includes a live **Model Modifiers Inspector** in the same UI.

## Features

### 1. Material Scope & Scanning
- **Target Scope:** Convert across the **Entire Scene**, **Selected Objects**, or the **Active Medit Slot**.
- **Scene Scanner:** Inspects material counts before conversion.
- **Graph Instance Caching:** Preserves shared material and texture map instances across objects and Material Editor slots.
- **Undo & Scene Hold Support:** Full `Ctrl+Z` undo support (`undo "Convert Materials to Standard"`) plus an optional pre-conversion `holdMaxFile()` checkpoint.

### 2. Supported Materials
- **Corona:** `_CoronaPhysicalMtl`, `CoronaLegacyMtl`, `CoronaLayeredMtl`, `CoronaLightMtl`, `CoronaHairMtl`, `CoronaSkinMtl`, `CoronaFabricMtl`, `CoronaRaySwitchMtl`, `CoronaSelectMtl`, `CoronaLightOverrideMtl`, `CoronaShadowCatcherMtl`, `CoronaVolumeMtl`, `CoronaToonMtl`
- **V-Ray:** `VRayMtl`, `VRay2SidedMtl`, `VRayBlendMtl`, `VRayBumpMtl`, `VRayMtlWrapper`, `VRayOverrideMtl`, `VRayLightMtl`, `VRayCarPaintMtl`, `VRayCarPaintMtl2`, `VRayFastSSS2`, `VRayHairNextMtl`, `VRayALSurfaceMtl`, `VRaySwitchMtl`
- **Native / Other:** `PhysicalMaterial`, `OpenPBR_Material`, `Standardmaterial`, `Multimaterial`, `Blend`, `DoubleSided`, `TopBottom`, `Shellac`, `Shell_Material`, `compositematerial`, `Advanced_Lighting_Override`

### 3. Recursive Texture Map Conversion
Converts nested Corona and V-Ray texture maps to Standard equivalents (`Bitmaptexture`, `Normal_Bump`, `Color_Correction`, `Mix`, `CompositeTexturemap`, `Output`, etc.):
- **Corona Maps:** `CoronaBitmap`, `CoronaNormal`, `CoronaColor`, `CoronaColorCorrect`, `CoronaMix`, `CoronaAO`, `CoronaMultiMap`, `CoronaTriplanar`, `CoronaBumpConverter`, `CoronaMappingRandomizer`, `CoronaSelect`, `CoronaFrontBack`, `CoronaRaySwitch`
- **V-Ray Maps:** `VRayBitmap`, `VRayNormalMap`, `VRayColor`, `VRayCompTex`, `VRayDirt`, `VRayMultiSubTex`, `VRayTriplanarTex`, `VRayBump2Normal`, `VRayColor2Bump`, `VRay2SidedTex`, `VRayICC`, `VRayLut`, `VRayOCIO`

### 4. Conversion Options
- Toggle recursive texture map conversion (`Corona / V-Ray -> Standard Maps`)
- Toggle complex wrapper conversion (`MultiSub / Blend / Layered / 2Sided / Override`)
- Option to flatten `Blend / Layered / 2Sided` into a single base `Standardmaterial`
- Automatically enable **Show Diffuse Maps in Viewport**
- Update **Compact / Slate Material Editor** slots (`1–24`)

### 5. Model Modifiers Inspector
- Inspect modifiers across **All Scene Models** or **Selected Models Only** (updates automatically on selection change)
- **Select Models** using a chosen modifier
- **Toggle On/Off** modifier state across all matching instances (with undo support)
- **Zoom Extents** to models using the selected modifier, or double-click an individual object to select and zoom to it

## Compatibility
- **Autodesk 3ds Max:** 2020 – 2027+
- **Renderers:** Corona (tested/targeted up to Corona 15), V-Ray (7.x), Arnold / Physical / OpenPBR

## Installation & Usage
1. Download [`Universal_Material_To_Standard_And_Modifiers.ms`](Universal_Material_To_Standard_And_Modifiers.ms).
2. In 3ds Max, run it via:
   - **Scripting -> Run Script...** and select `Universal_Material_To_Standard_And_Modifiers.ms`, **or**
   - Drag and drop the `.ms` file directly into the 3ds Max viewport.
3. Choose your **Target Scope** (`Entire Scene`, `Selected Objects`, or `Active Medit Slot`), click **Scan Materials**, adjust options if needed, and click **Convert Materials to Standard**.

## Author & Links
Created by **Vinay (ak3dfx)**
- GitHub: [@Vinayky86](https://github.com/Vinayky86)
- YouTube: [ak3dfx](https://www.youtube.com/@ak3dfx9944/videos)
- Gumroad Tools: [ak3dfxstudio](https://ak3dfxstudio.gumroad.com/)
- 80.lv Features:
  - [Markerless Motion Capture with EasyMocap (Blender, Maya, UE5)](https://80.lv/articles/markerless-motion-capture-with-easymocap-blender-maya-ue5)
  - [Move AI Opens Up to Androids, Webcams, DSLRs & Action Cameras](https://80.lv/articles/move-ai-opens-up-to-androids-webcams-dslrs-action-cameras-with-experimental-mode)

## License
This project is licensed under the [MIT License](LICENSE).
