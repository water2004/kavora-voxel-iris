<h1 align="center">Kavora Voxel</h1>

<p align="center">An Iris port of <a href="https://github.com/water2004/kavora-voxel">Kavora Voxel</a>.</p>

![Sunrise over a forested shoreline in Minecraft](screenshot.png)

## Compatibility

- [Iris](https://modrinth.com/mod/iris) with compute shaders, custom images, SSBOs and block emission attributes
- OpenGL with GLSL 4.30 support
- Optional support for [Voxy](https://modrinth.com/mod/voxy) distant terrain and LabPBR 1.3 materials

## Installation

Run `./pack.ps1` in PowerShell, then place `dist/kavora-voxel.zip` in your `shaderpacks` folder and select it in Iris.

For optional DLSS, install [Super Resolution](https://modrinth.com/mod/superresolution) with shader pack interface V3 and select **NVIDIA DLSS** in its settings. Minecraft can stay on OpenGL. Turning upscaling off restores the pack’s TAA setting.

## Credits

Night sky data from [NASA’s Deep Star Maps 2020](https://svs.gsfc.nasa.gov/4851/). See [NOTICE](NOTICE) for attribution.

## License

[All rights reserved.](LICENSE)
