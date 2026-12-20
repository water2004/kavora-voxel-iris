# Kavora Voxel for Iris

An Iris shader pack port of [Kavora Voxel](https://github.com/water2004/kavora-voxel). The pack runs on its own. Install Voxy if you want distant terrain.

## Install

1. Install compatible builds of Iris and Sodium. Use the OpenGL renderer.
2. Put the checkout in the instance's `shaderpacks` directory, or run `pwsh -File ./pack.ps1` and copy `dist/KavoraVoxelIris.zip` there. The pack root must contain `shaders/shaders.properties`.
3. Select the pack in Iris. Start with the Balanced profile. A LabPBR 1.3 resource pack is optional.
4. If you use Voxy, enable its terrain renderer. In **Debug view → Voxy coverage**, nearby terrain is blue and Voxy terrain is green. Return the debug view to **Off** for normal rendering.

All required shader sources and precomputed fields are in this repository. Packaging only creates a ZIP. No model download or native companion mod is required.

## Tested configurations

Minecraft Java Edition 26.3, Fabric Loader 0.20.1, Windows 11, Intel Arc 140T, OpenGL, 1600 × 900.

| Iris | Sodium | Distant terrain | Resource pack |
| --- | --- | --- | --- |
| 1.11.7 | 0.9.2 | Voxy 0.2.20-beta | 零雾构想 v5003 |
| 1.12.3 | 0.9.4 | Disabled | Vanilla |

These combinations were used for visual checks. They do not establish minimum versions or frame rates. The pack uses GLSL 4.30 compute shaders, storage buffers, custom images and the block emission attribute. Drivers need sufficient binding slots and memory for the clipmaps.

## How the port is organized

The files in `shaders/world0`, `shaders/world-1` and `shaders/world1` are Iris entry points. Shared stages are in `shaders/program` and shared GLSL is in `shaders/lib`. The [Iris settings](shaders/shaders.properties) declare the render targets, buffers, textures and profiles.

| Stage | Work |
| --- | --- |
| Setup and begin | Atmosphere tables, two FFT wave bands, cloud weather, scrolling density and optical depth volumes. The End uses a geodesic lookup table, planetary rings and a sky irradiance integral. |
| Shadow and prepare | Capture terrain cells and model extents, compare changed bricks, update lamp lists and six directional irradiance lobes, then prepare the underwater caustic and rain fields. |
| G-buffers | Capture opaque surfaces, LabPBR data and the nearest dielectric layer. Voxy supplies separate depth textures and uses the same material targets. |
| Composite | Integrate 48 fog shells, light surfaces, trace and reconstruct clouds, resolve reflection and refraction, then reproject history and meter the HDR image. |
| Final | Apply bloom and the display transform. |

Clouds use the active Voxel cloud transport model, including four rolling grids, erosion mip levels, filtered cloud shadows and high ice layers. This path uses no neural network. The generated convection, cirrus and erosion data originate in the Voxel cloud tools.

## Differences from the Java renderer

- Iris supplies shadow geometry. The pack reconstructs a 128 × 64 × 128 optical window from submitted terrain faces. Fully hidden cells, interior liquid blocks and detailed sub-block geometry can differ from the Java block-state snapshot. Voxy covers distant raster terrain outside that near-field representation.
- Actors cast raster shadows. Their complete off-screen meshes and articulated pose histories are unavailable to the voxel tracer. First-person emitters use the two held-item uniforms and an estimated resting pose. Custom item light colors can come from Iris.
- Weather uses the viewer's smoothed biome and the visible terrain for nearby impacts. Per-column precipitation, the per-block biome field and Java entity motion data are approximated.
- The shader pack uses the Iris shadow map, software tracing and its own temporal reconstruction. Hardware ray queries, native upscalers and frame generation belong to the separate mod.

## Rights

Copyright © 2026 water2004. All rights reserved. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for the scope of the license and astronomical data credits.
