<p align="center">
  <img src="Sources/Stillwater/Resources/AppIcon.png" alt="Stillwater app icon" width="128">
</p>

<h1 align="center">Stillwater</h1>

[English](README.md)

Stillwater는 동영상과 Spine 애니메이션을 움직이는 배경화면으로 재생하는 macOS 앱입니다. macOS의 **AVFoundation**이 재생할 수 있는 MP4, MOV 등의 동영상을 지원합니다.

Stillwater는 **Spine 4.2와 4.3 런타임**을 지원하며 자체 Metal 렌더러로 애니메이션을 그립니다. Spine 애니메이션이 마우스 포인터에 반응하도록 설정할 수 있습니다. 업스케일링 모델 지원이 내장되어 있어 텍스처 해상도를 높일 수 있습니다.

스켈레톤 파일(`.json` 또는 `.skel`)과 `.atlas` 파일, 텍스처 이미지를 같은 폴더에 두세요. Stillwater는 스켈레톤의 Spine 버전에 맞는 런타임을 선택합니다.

## 빌드

처음 빌드할 때는 먼저 Spine 런타임을 `Vendor/`에 내려받으세요.

```sh
scripts/fetch-spine-runtimes.sh
```

스크립트는 런타임 버전별로 지정된 커밋을 내려받아 C++ 코어와 C API만 남깁니다. 공식 Swift 바인딩, 뷰, 렌더러, 예제는 이 과정에서 제거합니다.

### 실행 파일

```sh
swift run -c release --disable-sandbox Stillwater
```

### 앱 번들

```sh
scripts/make-app-bundle.sh
open .build/app/Stillwater.app
```

## 패키지 구성

| 패키지 | 역할 |
| --- | --- |
| `Packages/Spine42Core` | `Vendor/spine-runtimes-4.2`의 Spine 4.2 C++ 코어 원본을 동적 라이브러리로 빌드하고 C 헤더를 제공 |
| `Packages/Spine43Core` | `Vendor/spine-runtimes-4.3`의 Spine 4.3 C++ 코어 원본과 자동 생성된 C API를 동적 라이브러리로 빌드 |
| `Packages/StillwaterSpine42` | `Spine42Core`를 이용해 Spine 4.2 스켈레톤을 불러오고 애니메이션 재생, 포즈 설정, 히트 테스트를 처리 |
| `Packages/StillwaterSpine43` | `Spine43Core`를 이용해 Spine 4.3 스켈레톤을 불러오고 애니메이션 재생, 포즈 설정, 히트 테스트를 처리 |
| `Packages/StillwaterSpineMetal` | 두 버전이 함께 쓰는 Metal 렌더러, 뷰, 캡처 기능, 프레임 인터페이스를 제공. Spine에 의존하지 않음 |
| `Packages/SpineRuntimeCoexistence` | 한 프로세스에서 4.2와 4.3 스켈레톤을 동시에 재생하는 테스트 |

두 런타임이 제공하는 C 함수의 이름은 같습니다. Stillwater는 각 런타임과 래퍼를 개별 동적 라이브러리로 빌드해 두 버전을 한 프로세스에서 불러올 수 있습니다.

Stillwater 패키지는 런타임의 공개 C API와 Apple 문서만 참고해 작성했습니다. 공식 Swift 바인딩, 뷰, 렌더러의 코드를 가져오거나 수정해 사용한 부분은 없습니다.

## 라이선스

### Stillwater

Stillwater 코드는 저장소 최상위 `LICENSE`의 MIT 라이선스를 따릅니다. `Packages/Spine42Core`와 `Packages/Spine43Core`의 `Package.swift`에도 같은 라이선스가 적용되며, 두 패키지에는 별도 라이선스 파일이 없습니다. `Vendor/`에 있는 Spine 런타임과 여기서 가져와 `Packages/*Core`가 빌드하는 원본 소스에는 Spine Runtimes License Agreement가 적용됩니다.

`Packages/StillwaterSpine42`, `Packages/StillwaterSpine43`, `Packages/StillwaterSpineMetal`, `Packages/SpineRuntimeCoexistence`에도 MIT 라이선스 사본이 있습니다.

Stillwater는 Apple SDK 약관에 따라 AppKit, SwiftUI, Metal, Core ML, Accelerate, ImageIO를 사용합니다. 이 시스템 프레임워크들은 앱과 함께 재배포하지 않습니다.

### Spine Runtimes

스크립트로 내려받은 런타임 원본은 `Vendor/spine-runtimes-4.2`와 `Vendor/spine-runtimes-4.3`에 있습니다. 각 폴더의 `LICENSE`에서 Spine Runtimes License Agreement 전문을 확인할 수 있습니다. [공식 라이선스 약관](https://github.com/EsotericSoftware/spine-runtimes#licensing)

Copyright (c) 2013–2025 Esoteric Software LLC (Spine 4.2), 2013–2026 Esoteric Software LLC (Spine 4.3).

- Stillwater에서 Spine 스켈레톤을 불러오려면 사용자 본인의 Spine Editor 라이선스가 필요할 수 있습니다. [Spine Editor 라이선스](https://esotericsoftware.com/spine-editor-license)
- 스켈레톤이나 애니메이션을 만들거나 편집하는 용도로 Stillwater를 Spine Editor의 대체 제품으로 제공해서는 안 됩니다.
- Stillwater를 재배포할 때는 배포 형태에 관계없이 Spine Runtimes 라이선스와 저작권 고지를 포함해야 합니다.

### Real-ESRGAN 모델 (선택 사항)

텍스처 해상도를 높이려면 **Settings > Spine**에서 **Download**를 눌러 모델을 설치하세요. 모델은 저장소나 앱에 포함되지 않으며, 다운로드를 선택할 때만 내려받습니다. Stillwater는 파일마다 SHA-256 해시가 지정된 값과 일치하는지 확인한 뒤, 모델과 라이선스를 `~/Library/Application Support/Stillwater/Models/<model id>/`에 저장합니다.

| 모델 | 원본 가중치 | Core ML 변환 및 배포 |
| --- | --- | --- |
| Real-ESRGAN x4plus anime 6B | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), 가중치 `RealESRGAN_x4plus_anime_6B.pth` (v0.2.2.4) | [ddutchie/archwiz-upscalers](https://huggingface.co/ddutchie/archwiz-upscalers) |
| Real-ESRGAN AnimeVideo v3 (compact) | [xinntao/Real-ESRGAN](https://github.com/xinntao/Real-ESRGAN), v0.2.5.0의 가중치 | [languel/genereticore-upscalers-coreml](https://huggingface.co/languel/genereticore-upscalers-coreml) |

Core ML 모델은 Real-ESRGAN의 원본 가중치를 Core ML 형식으로 변환한 것입니다. Real-ESRGAN은 Tencent ARC Lab의 Xintao Wang, Liangbin Xie, Chao Dong, Ying Shan이 개발했습니다. Stillwater는 앱을 보증하거나 홍보하는 데 저작권자나 기여자의 이름을 사용하지 않습니다. [Real-ESRGAN: Training Real-World Blind Super-Resolution with Pure Synthetic Data](https://arxiv.org/abs/2107.10833)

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
