<h1 align="center">Kavora Voxel</h1>

<p align="center">A Minecraft shader pack built on voxel ray tracing</p>

![Kavora Voxel — seven colored lights casting soft shadows across a row of stone pillars](screenshot.png)

## Compatibility

- [Iris](https://modrinth.com/mod/iris) 1.10.5 or later
- OpenGL with GLSL 4.30 support or the Vulkan backend in Iris 1.12+
- Enhanced firework flashes and sparks require Iris 1.12.5 or later
- Supports LabPBR 1.3 materials
- Supports [Voxy](https://modrinth.com/mod/voxy)
- Supports [Super Resolution](https://modrinth.com/mod/superresolution)

## Installation

Place [`kavora-voxel-0.2.2.zip`](https://github.com/water2004/kavora-voxel-iris/releases/download/0.2.2/kavora-voxel-0.2.2.zip) in your `shaderpacks` folder and select it in Iris.

## Troubleshooting

### Shader compilation fails on Minecraft 26.1.x

If you’re using Iris 1.11.3 or 1.11.4 on Minecraft 26.1.x, you may see the following error when loading Kavora Voxel:

```txt
shadow_solid: java.lang.IllegalArgumentException: Invalid identifier name: mat3(u_ModelViewMatrix)
```

That's because of a bug introduced in Iris 1.11.3, handling the normalMatrix incorrectly in core-profile shaders. The fix [PR #3310](https://github.com/IrisShaders/Iris/pull/3310) was merged after Iris 1.11.4 was released. You can [download an unofficial Iris build](https://github.com/water2004/Iris/releases/download/1.11.4-mc26.1.2-bff1e69/iris-fabric-1.11.4-snapshot-mc26.1.2-bff1e69.jar) that includes this fix.

Avoid downgrading to Iris 1.11.2. A [separate bug](https://github.com/IrisShaders/Iris/pull/3231) in that version can cause textures to disappear when parallax mapping is enabled.

### Black screen or missing clouds on OpenGL with Iris 1.12+

With Iris 1.12 or later on Minecraft 26.3 or 26.4, some resolutions and aspect ratios can cause a black screen or missing effects on OpenGL. At 1280×720 and 1600×900, the screen goes black. At 1920×1080, the world renders but clouds may be missing. Ultrawide aspect ratios trigger the issue more consistently.

That's because of a bug in the OpenGL backend — When a texture’s width and height fall between different powers of two, it can calculate a height of `0` for the last mip level.

To fix the issue, set **Graphics API** to **Prefer Vulkan** in Video Settings and restart Minecraft. If you need to keep using OpenGL, try resizing the game window or changing its aspect ratio.

## Credits

The volumetric cloud formations are based on [Cloud Lab](https://github.com/lovisdotio/cloud-lab) by Lovis Odin. The cloud renderer draws on techniques from Andrew Schneider’s [Nubis³](https://www.guerrilla-games.com/read/nubis-cubed).

Atmospheric multiple scattering follows the approach described in Sébastien Hillaire’s [A Scalable and Production Ready Sky and Atmosphere Rendering Technique](https://doi.org/10.1111/cgf.14050).

The sky in the End was inspired by [Caustica Horizon](https://github.com/West68/Caustica-Horizon).

The black hole renderer draws on Eric Bruneton’s [Real-time High-Quality Rendering of Non-Rotating Black Holes](https://arxiv.org/abs/2010.08735).

The diffuse GI denoiser is based on [Spatiotemporal Variance-Guided Filtering (SVGF)](https://research.nvidia.com/labs/rtr/publication/schied2017spatiotemporal/) by Christoph Schied et al.

The default tone mapper adapts Troy Sobotka’s [AgX](https://github.com/sobotka/AgX-S2O3) and uses Jed Smith’s sigmoid curve.

The Milky Way and Moon textures are based on NASA’s [Deep Star Maps 2020](https://svs.gsfc.nasa.gov/4851/) and [CGI Moon Kit](https://science.nasa.gov/svs/cgi-moon-kit/). See [NOTICE](NOTICE) for details.

## License

[GNU General Public License v3.0](LICENSE)
