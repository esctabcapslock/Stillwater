<p align="center">
  <img src="Sources/Stillwater/Resources/AppIcon.png" alt="Stillwater app icon" width="128">
</p>

<h1 align="center">Stillwater</h1>

[한국어](README.ko.md)

Stillwater plays video and Spine animation as live wallpapers on macOS. It plays **AVFoundation**-compatible video files, including MP4 and MOV.

Stillwater supports the **Spine 4.2 and 4.3 runtimes** and renders Spine animations with Metal. Spine animations can respond to the pointer. Built-in support for upscaling models lets you increase texture resolution.

Keep the skeleton file (`.json` or `.skel`), its `.atlas` file and the texture pages in the same folder. Stillwater selects the runtime that matches the skeleton’s Spine version.

## Build

Before the first build, download the Spine runtimes into `Vendor/`.

```sh
scripts/fetch-spine-runtimes.sh
```

The script downloads a pinned commit for each runtime version and keeps the C++ core and its C API. It removes the official Swift bindings, views, renderers and examples.

### Executable

```sh
swift run -c release --disable-sandbox Stillwater
```

### App bundle

```sh
scripts/make-app-bundle.sh
open .build/app/Stillwater.app
```

## Packages

| Package | Purpose |
| --- | --- |
| `Packages/Spine42Core` | Builds the unmodified Spine 4.2 C++ core from `Vendor/spine-runtimes-4.2` as a dynamic library with its C header |
| `Packages/Spine43Core` | Builds the unmodified Spine 4.3 C++ core from `Vendor/spine-runtimes-4.3` as a dynamic library with its generated C API |
| `Packages/StillwaterSpine42` | Uses `Spine42Core` to load, play, pose and hit-test Spine 4.2 skeletons |
| `Packages/StillwaterSpine43` | Uses `Spine43Core` to load, play, pose and hit-test Spine 4.3 skeletons |
| `Packages/StillwaterSpineMetal` | Provides the Metal renderer, view, capture code and frame interface shared by both versions. Has no Spine dependency. |
| `Packages/SpineRuntimeCoexistence` | Tests playback of 4.2 and 4.3 skeletons side by side in one process |

Both runtimes expose C functions with the same names. Each runtime and each wrapper builds as a separate dynamic library so Stillwater can load both versions in one process.

The Stillwater packages were written using only the runtimes’ public C API and Apple’s documentation. They contain no code taken or adapted from the official Swift bindings, views or renderers.

## Licenses

### Stillwater

The root `LICENSE` covers Stillwater’s code under the MIT License, including the `Package.swift` files in `Packages/Spine42Core` and `Packages/Spine43Core`. Those two packages have no separate license file. The Spine runtimes in `Vendor/`, including the upstream sources compiled by `Packages/*Core`, are covered by the Spine Runtimes License Agreement.

Copies of the MIT License are also in `Packages/StillwaterSpine42`, `Packages/StillwaterSpine43`, `Packages/StillwaterSpineMetal` and `Packages/SpineRuntimeCoexistence`.

Stillwater uses AppKit, SwiftUI, Metal, Core ML, Accelerate and ImageIO under the Apple SDK terms. The app does not redistribute these system frameworks.

### Spine Runtimes

The build script places the unmodified runtimes in `Vendor/spine-runtimes-4.2` and `Vendor/spine-runtimes-4.3`. Each includes a copy of the Spine Runtimes License Agreement in `LICENSE`. [Official license terms](https://github.com/EsotericSoftware/spine-runtimes#licensing)

Copyright (c) 2013–2025 Esoteric Software LLC (Spine 4.2) and 2013–2026 Esoteric Software LLC (Spine 4.3).

- You may need your own Spine Editor license to load Spine skeletons in Stillwater. [Spine Editor license](https://esotericsoftware.com/spine-editor-license)
- You must not offer Stillwater as a substitute for the Spine Editor for creating or editing skeletons or animations.
- If you redistribute Stillwater in any form, include the Spine Runtimes license and copyright notice.

### Optional Real-ESRGAN models

To install an upscaling model, open **Settings > Spine** and click **Download**. The models are available separately from the repository and the app. Stillwater checks each downloaded file against a fixed SHA-256 hash and stores the model and its license in `~/Library/Application Support/Stillwater/Models/<model id>/`.

| Model | Original weights | Core ML conversion and hosting |
| --- | --- | --- |
| Real-ESRGAN x4plus anime 6B | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), weights `RealESRGAN_x4plus_anime_6B.pth` (v0.2.2.4) | [ddutchie/archwiz-upscalers](https://huggingface.co/ddutchie/archwiz-upscalers) |
| Real-ESRGAN AnimeVideo v3 (compact) | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), weights from v0.2.5.0 | [languel/genereticore-upscalers-coreml](https://huggingface.co/languel/genereticore-upscalers-coreml) |

The Core ML models use the original Real-ESRGAN weights converted to Core ML format. Xintao Wang, Liangbin Xie, Chao Dong and Ying Shan (Tencent ARC Lab) developed Real-ESRGAN. Stillwater does not use the names of the copyright holder or contributors to endorse or promote the app. [Real-ESRGAN: Training Real-World Blind Super-Resolution with Pure Synthetic Data](https://arxiv.org/abs/2107.10833)

```
BSD 3-Clause License

Copyright (c) 2021, Xintao Wang
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```
