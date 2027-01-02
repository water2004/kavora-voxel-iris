<h1 align="center">Kavora Voxel</h1>

<p align="center">基于体素光线追踪的 Minecraft 光影</p>

![Kavora Voxel 七色灯光下的石柱与柔和投影](screenshot.png)

## 兼容性

- [Iris](https://modrinth.com/mod/iris) 1.10.5 及以上版本
- 支持 GLSL 4.30 的 OpenGL，或使用 Iris 1.12+ 的 Vulkan 后端
- 烟花闪光与火星特效需要 Iris 1.12.5 或更高版本
- 支持 LabPBR 1.3 材质
- 支持 [Voxy](https://modrinth.com/mod/voxy)
- 支持 [Super Resolution](https://modrinth.com/mod/superresolution)

## 安装

将 [`kavora-voxel-0.2.2.zip`](https://github.com/water2004/kavora-voxel-iris/releases/download/0.2.2/kavora-voxel-0.2.2.zip) 放入你的 `shaderpacks` 文件夹，并在 Iris 中选择它。

## 常见问题

### Minecraft 26.1.x 加载光影提示着色器编译失败

使用 Iris 1.11.3 或 1.11.4 加载 Kavora Voxel 时，可能会出现如下报错：

```txt
shadow_solid: java.lang.IllegalArgumentException: Invalid identifier name: mat3(u_ModelViewMatrix)
```

原因：从 1.11.3 开始，Iris 在处理声明了 core 的着色器时会错误地替换 normalMatrix。官方在 1.11.4 发布后才合并了修复[PR #3310](https://github.com/IrisShaders/Iris/pull/3310)，因此 1.11.4 仍受此问题影响。

解决方法：如果你使用 Minecraft 26.1.2（Fabric），可以下载 [Iris 非官方修复版](https://github.com/water2004/Iris/releases/download/1.11.4-mc26.1.2-bff1e69/iris-fabric-1.11.4-snapshot-mc26.1.2-bff1e69.jar)，直接替换 mods 文件夹中原有的 Iris 文件即可。

注意：不建议通过降级到 Iris 1.11.2 来绕过此问题。该版本存在另一个 [Bug](https://github.com/IrisShaders/Iris/pull/3231)，开启视差映射后会导致部分方块贴图消失。

### Iris 1.12+ 使用 OpenGL 时黑屏或云层不显示

在 Iris 1.12 及以上版本（如 Minecraft 26.3、26.4）中使用 OpenGL 后端时，在部分分辨率或画面比例下可能会出现黑屏或画面元素缺失。例如：在 1280×720 或 1600×900 下会黑屏；在 1920×1080 下世界可以正常渲染，但云层可能不显示（超宽屏比例更容易稳定触发）。

原因：Iris 1.12+ 的 OpenGL 后端在生成多级纹理（Mipmap）时，当纹理宽高落在不同的 2 的幂次区间内，会错误地将最后一级的高度计算为 `0`。

解决方法：将渲染后端切换为 **Vulkan**。如果暂时需要继续使用 OpenGL，可以尝试调整游戏窗口大小或更改画面比例来临时规避。

## 致谢

体积云的形态源自 Lovis Odin 的 [Cloud Lab](https://github.com/lovisdotio/cloud-lab)。云层渲染参考了 Andrew Schneider 在 [Nubis³](https://www.guerrilla-games.com/read/nubis-cubed) 中介绍的方法。

大气多重散射的计算参考了 Sébastien Hillaire 的论文 [A Scalable and Production Ready Sky and Atmosphere Rendering Technique](https://doi.org/10.1111/cgf.14050)。

末地天空的设计灵感来自 [Caustica Horizon](https://github.com/West68/Caustica-Horizon)。

黑洞渲染参考了 Eric Bruneton 的论文 [Real-time High-Quality Rendering of Non-Rotating Black Holes](https://arxiv.org/abs/2010.08735)。

漫反射全局光照的降噪采用了 Christoph Schied 等人提出的[时空方差引导滤波（SVGF）](https://research.nvidia.com/labs/rtr/publication/schied2017spatiotemporal/)方法。

默认的色调映射基于 Troy Sobotka 的 [AgX](https://github.com/sobotka/AgX-S2O3)，采用了 Jed Smith 设计的 S 形曲线。

银河与月球贴图分别取自 NASA 的 [Deep Star Maps 2020](https://svs.gsfc.nasa.gov/4851/) 和 [CGI Moon Kit](https://science.nasa.gov/svs/cgi-moon-kit/)。详细信息请参见 [NOTICE](NOTICE)。

## License

[GPL-3.0 License](LICENSE)
