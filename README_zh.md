<h1 align="center">Kavora Voxel</h1>

<p align="center">基于体素光线追踪的 Minecraft 光影</p>

![Kavora Voxel 七色灯光下的石柱与柔和投影](screenshot.png)

## 兼容性

- [Iris](https://modrinth.com/mod/iris) 1.10.5 及以上版本
- 支持 GLSL 4.30 的 OpenGL
- 支持 LabPBR 1.3 材质
- 支持 [Voxy](https://modrinth.com/mod/voxy)
- 支持 [Super Resolution](https://modrinth.com/mod/superresolution)

## 安装

将 [`kavora-voxel-0.1.1.zip`](https://github.com/water2004/kavora-voxel-iris/releases/download/0.1.1/kavora-voxel-0.1.1.zip) 放入你的 `shaderpacks` 文件夹，并在 Iris 中选择它。

## 常见问题

### Minecraft 26.1.x 加载光影提示着色器编译失败

使用 Iris 1.11.3 或 1.11.4 加载 Kavora Voxel 时，可能会出现如下报错：

```txt
shadow_solid: java.lang.IllegalArgumentException: Invalid identifier name: mat3(u_ModelViewMatrix)
```

原因：从 1.11.3 开始，Iris 在处理声明了 core 的着色器时会错误地替换 normalMatrix。官方在 1.11.4 发布后才合并了修复[PR #3310](https://github.com/IrisShaders/Iris/pull/3310)，因此 1.11.4 仍受此问题影响。

解决方法：如果你使用 Minecraft 26.1.2（Fabric），可以下载 [Iris 非官方修复版](https://github.com/water2004/Iris/releases/download/1.11.4-mc26.1.2-bff1e69/iris-fabric-1.11.4-snapshot-mc26.1.2-bff1e69.jar)，直接替换 mods 文件夹中原有的 Iris 文件即可。

注意：不建议通过降级到 Iris 1.11.2 来绕过此问题。该版本存在另一个 [Bug](https://github.com/IrisShaders/Iris/pull/3231)，开启视差映射后会导致部分方块贴图消失。

## 致谢

银河贴图取自 NASA 的 [Deep Star Maps 2020](https://svs.gsfc.nasa.gov/4851/)，月球贴图取自 NASA 的 [CGI Moon Kit](https://science.nasa.gov/svs/cgi-moon-kit/)。

更多相关细节请参见本项目的 [NOTICE](NOTICE)

## License

[GPL-3.0 License](LICENSE)
