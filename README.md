# Stillwater

Run Codex for this project with:

```sh
codex --sandbox workspace-write --ask-for-approval on-request
```

Spine support uses the official Spine 4.3 runtime. It loads exported `.json` or `.skel` skeleton data with a neighboring `.atlas` file and its texture pages. A `.spine` editor project must first be exported from Spine. Each person using software that integrates the Spine runtimes must hold their own Spine license. See the [official runtime license terms](https://github.com/EsotericSoftware/spine-runtimes#licensing).

## Licenses

Stillwater uses the components below. Full license texts are included next to each component or reproduced here.
Apple system frameworks (AppKit, SwiftUI, Metal, Core ML, Accelerate, ImageIO) are used under the Apple SDK terms and are not redistributed.

### Spine Runtimes

- Location: `Vendor/spine-runtimes` (Spine 4.3 runtime) and `Vendor/spine-runtimes-4.2` (Spine 4.2 runtime)
- Copyright (c) 2013-2026 Esoteric Software LLC (4.2 runtime: 2013-2025)
- License: Spine Runtimes License Agreement, see `Vendor/spine-runtimes/LICENSE` and `Vendor/spine-runtimes-4.2/LICENSE`
- Local modifications: the `SpineRenderer` and `SpineUIView` sources accept a multisample count so that edges can be anti-aliased.
  The modified files keep their original license headers.

Conditions that apply to Stillwater and to anyone who redistributes it:

- Each user of Stillwater who loads Spine skeletons must hold their own Spine Editor license.
  See <https://esotericsoftware.com/spine-editor-license>.
- Stillwater must not be offered as a substitute for the Spine Editor for creating or editing skeletons or animations.
- Redistribution in any form must include the Spine Runtimes license and copyright notice.

### Real-ESRGAN upscaling models (optional downloads)

Models are not bundled with this repository or the app. They are downloaded only when the user presses **Download**
in Settings > Spine, and each file is verified against a fixed SHA-256 hash. Downloaded files, together with the
license text, are stored in `~/Library/Application Support/Stillwater/Models/<model id>/`.

| Model | Upstream | Converted and hosted by |
| --- | --- | --- |
| Real-ESRGAN x4plus anime 6B | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), weights `RealESRGAN_x4plus_anime_6B.pth` (v0.2.2.4) | [ddutchie/archwiz-upscalers](https://huggingface.co/ddutchie/archwiz-upscalers) |
| Real-ESRGAN AnimeVideo v3 (compact) | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), weights from v0.2.5.0 | [languel/genereticore-upscalers-coreml](https://huggingface.co/languel/genereticore-upscalers-coreml) |

The Core ML files are format conversions of the upstream weights. Authors of Real-ESRGAN: Xintao Wang, Liangbin Xie,
Chao Dong, and Ying Shan (Tencent ARC Lab). Paper: "Real-ESRGAN: Training Real-World Blind Super-Resolution with Pure
Synthetic Data" (<https://arxiv.org/abs/2107.10833>). The names of the copyright holder and contributors are not used
to endorse or promote Stillwater.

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

### Skeleton and texture data

Spine skeletons, atlases, and textures that users import are the property of their respective owners and are not
part of this repository. Upscaled copies are written to a temporary folder only while a desktop window uses them
and are deleted afterwards; nothing is cached across launches.
