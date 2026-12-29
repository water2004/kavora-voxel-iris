<h1 align="center">Kavora Voxel</h1>

<p align="center">A Minecraft shader pack built on voxel ray tracing</p>

![Kavora Voxel — seven colored lights casting soft shadows across a row of stone pillars](screenshot.png)

## Compatibility

- [Iris](https://modrinth.com/mod/iris) 1.10.5 or later
- OpenGL with GLSL 4.30 support
- Supports LabPBR 1.3 materials
- Supports [Voxy](https://modrinth.com/mod/voxy)
- Supports [Super Resolution](https://modrinth.com/mod/superresolution)

## Installation

Place [`kavora-voxel-0.1.1.zip`](https://github.com/water2004/kavora-voxel-iris/releases/download/0.1.1/kavora-voxel-0.1.1.zip) in your `shaderpacks` folder and select it in Iris.

## Troubleshooting

### Shader compilation fails on Minecraft 26.1.x

If you’re using Iris 1.11.3 or 1.11.4 on Minecraft 26.1.x, you may see the following error when loading Kavora Voxel:

```txt
shadow_solid: java.lang.IllegalArgumentException: Invalid identifier name: mat3(u_ModelViewMatrix)
```

That's because of a bug introduced in Iris 1.11.3, handling the normalMatrix incorrectly in core-profile shaders. The fix [PR #3310](https://github.com/IrisShaders/Iris/pull/3310) was merged after Iris 1.11.4 was released. You can [download an unofficial Iris build](https://github.com/water2004/Iris/releases/download/1.11.4-mc26.1.2-bff1e69/iris-fabric-1.11.4-snapshot-mc26.1.2-bff1e69.jar) that includes this fix.

Avoid downgrading to Iris 1.11.2. A [separate bug](https://github.com/IrisShaders/Iris/pull/3231) in that version can cause textures to disappear when parallax mapping is enabled.

## Credits

The Milky Way texture is based on NASA’s [Deep Star Maps 2020](https://svs.gsfc.nasa.gov/4851/). The Moon texture is based on NASA’s [CGI Moon Kit](https://science.nasa.gov/svs/cgi-moon-kit/).

See [NOTICE](NOTICE) for details.

## License

[GNU General Public License v3.0](LICENSE)
