# Research review and implementation decisions
Reviewed the supplied 718-line Deep Research report, particularly the architecture, performance model, native prototype, CI, and milestones. The recommendations were useful, but some claims were estimates or did not need to be dependencies for a first build.

## Independently verified source references (December 29, 2026)
- A17 Pro hardware accelerated RT and six-core GPU: Apple announcement, https://www.apple.com/newsroom/2023/09/apple-unveils-iphone-15-pro-and-iphone-15-pro-max/
- Apple GPU family 9, https://developer.apple.com/documentation/metal/mtlgpufamily/apple9
- UIKit scene-based lifecycle required with iOS 27 SDK, https://developer.apple.com/documentation/UIKit/transitioning-to-the-uikit-scene-based-life-cycle ; included scene manifest and UIWindowSceneDelegate.
- Runtime supportsRaytracing check (API support, not alone proof of dedicated hardware), https://developer.apple.com/documentation/metal/mtldevice/supportsraytracing
- Apple WWDC20 demonstrates primitive AS setup and compute shader intersector syntax, https://developer.apple.com/videos/play/wwdc2020/10012/
- WWDC23 confirms primitive intersection results, https://developer.apple.com/videos/play/wwdc2023/10128/
- Vertex stride 12 minimum, multiple of 4, https://developer.apple.com/documentation/metal/mtlaccelerationstructuretrianglegeometrydescriptor/vertexstride
- Opaque geometry skips custom intersection functions, not triangle intersection itself, https://developer.apple.com/documentation/metal/mtlaccelerationstructuregeometrydescriptor/opaque
- Compute AS binding, https://developer.apple.com/documentation/metal/mtlcomputecommandencoder/setaccelerationstructure(_:bufferindex:)
- Command-buffer GPU timestamps valid after completion, https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpustarttime
- Thermal state reported by Foundation ProcessInfo, https://developer.apple.com/documentation/foundation/processinfo
- GitHub-supported macos-26 standard runner label, https://blog.github.com/changelog/2026-02-26-macos-26-is-now-generally-available-for-github-hosted-runners/
- Current runner image inventory, https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md
- Metal compiler is an optional Xcode component on newer runners; verify and download if missing, https://github.com/actions/runner-images/issues/13014 and https://github.com/actions/runner-images/issues/14548

## Scope and corrections
- Direct, static primitive AS avoids the report's TLAS transforms, indirect resource residency and BLAS rebuild complexity in v0.1. Mesh positions are float4 at offset 0 and stride 48; AS reads float3. A separate known triangle uses stride 16. No custom intersection hooks.
- Uses baseline Metal rather than requiring Metal 4, iOS 27-only SDK APIs, or MetalFX denoising. supportsRaytracingFromRender is logged, not used as a required gate because tracing is in compute.
- Use documented standard runner label macos-26 rather than assuming xcode-27 is available for the account. The active Xcode version is printed, not hardcoded. No signing secrets; installation depends on authorized signing.
- The report's 720p 60 FPS 1-sample rate in one matrix cell was wrong; correct rate is 55.296 million primary rays/s, not 27.65. This app rasterizes primary visibility and only casts one shadow ray on lit surfaces, so that primary-ray model does not directly apply.
- Neither thermal wattage guesses, driver allocation estimates, MetalFX availability, current Minecraft Java renderer ports, nor Madeira/DXR compatibility were necessary for this build. They were not independently revalidated here; do not treat the supplied report's labels as proof.
- P99 interval FPS is reciprocal of the 99th percentile frame completion interval, not an average of the slowest 1%; terminology is explicit. GPU timing and actual displayed FPS are different. A screenshot alone cannot prove hardware traversal; the test and device family establish the API path, while counters/GPU profiling would provide stronger evidence.

## Verification boundaries
The generated source was reviewed for matching shader names, uniform ABI, texture/buffer slots, pipeline formats, shadow coordinates and CI packaging. A CPU reference script checks configuration, matrix mapping, geometry face winding and triangle intersection predictions. It is not the Swift/Metal compiler, a GPU simulator, or a proof of runtime behavior. Run the supplied GitHub Actions job and test on the phone before claiming successful compilation or hardware rendering.
