# Stillwater

Run Codex for this project with:

```sh
codex --sandbox workspace-write --ask-for-approval on-request
```

Spine support uses the official Spine 4.3 runtime. It loads exported `.json` or `.skel` skeleton data with a neighboring `.atlas` file and its texture pages. A `.spine` editor project must first be exported from Spine. Each person using software that integrates the Spine runtimes must hold their own Spine license. See the [official runtime license terms](https://github.com/EsotericSoftware/spine-runtimes#licensing).

## Licenses

Third-party components, including the Spine Runtimes and the optional Real-ESRGAN upscaling models, are listed with
their license terms in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Upscaling models are downloaded only on
request and keep their BSD-3-Clause license text next to the downloaded files.
