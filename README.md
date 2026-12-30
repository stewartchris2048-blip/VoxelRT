# VoxelRT v0.1.0
Original native iOS voxel rendering experiment for iPhone 15 Pro / A17 Pro. This is a standalone demo, **not Minecraft, a Minecraft renderer mod, or an RTX resource pack**. No game binaries, assets, JIT, external libraries, or network access are required at runtime.

## Build status
Source prototype only. The development environment was Linux with no Swift/Apple SDK or physical iPhone. Project configuration, shell scripts, source binding consistency, and independent CPU reference geometry/math checks were validated locally. Swift/MSL compilation, IPA installation, GPU execution, scene appearance, thermal behavior and FPS are **not yet verified**. First GitHub Actions run is the compilation gate; device self-test is the execution gate.

## Build without a Mac
1. Extract this ZIP. On a Chromebook, create a new GitHub repository (private if preferred; check your Actions allowance). It should contain the **contents** of the VoxelRT folder at repository root, including hidden `.github/workflows/build-ios.yml`, `project.yml`, `Info.plist`, `Sources/`, and `scripts/`. Do not upload only the ZIP or nest the folder.
2. If using Git in your Chromebook terminal and you already have a GitHub repository and authentication configured, run from the extracted VoxelRT folder:
   ```sh
   git init
   git add .
   git commit -m "VoxelRT v0.1 source"
   git branch -M main
   git remote add origin YOUR_REPOSITORY_GIT_URL
   git push -u origin main
   ```
   Alternatively upload using GitHub's web UI, explicitly ensuring the hidden workflow path exists.
3. Open the repository's Actions tab → **VoxelRT unsigned iOS IPA** → the run triggered by your push (or Run workflow → main). It uses GitHub's standard macos-26 runner, prints the actual active Xcode and iPhone SDK, verifies/installs the Metal toolchain if missing, generates the Xcode project with XcodeGen and compiles an arm64 device app. No Apple developer secrets are needed for this unsigned build.
4. Once the job succeeds, download the **VoxelRT-v0.1-unsigned** artifact. GitHub wraps artifacts in a ZIP; extract that to get `VoxelRT-v0.1-unsigned.ipa`. The workflow checks the device binary and compiled `default.metallib` before packaging.
5. On your iPhone, import the IPA into your existing authorized Feather signing setup, sign with your own valid certificate/profile for the bundle identifier, and install. This is a normal iOS application and does not need JIT. An unsigned IPA cannot be installed directly. If signing fails, verify the provisioning profile and permitted bundle identifier; do not disable device protections. Do not upload private signing keys to the repository.
6. If the workflow fails, download **build-log** when available, or copy the failing step's log. Send that rather than rebuilding repeatedly. If the runner's Metal component fails to install, that is a CI toolchain failure, not evidence that the phone cannot ray trace.

## First launch and interaction
The display is landscape-only and controls respect safe areas. Starts at 480 vertical internal pixels, with horizontal resolution calculated from the drawable aspect ratio (rounded down to an eight-pixel multiple). At the iPhone 15 Pro's 2556:1179 landscape ratio this is approximately 1040×480, not 854×480. The final pass bilinearly upscales to the display. No MetalFX or temporal denoising in this build.

- The app runs exactly three GPU tests at startup against a known triangle: a hit at distance 2, a lateral miss, and a clipped-range miss.
- Metal RT is enabled only after all three pass and the scene structure/pipeline are available. If ray tracing cannot initialize, Raster stays available. Apple9 and RT API support are reported separately; a passing API test on an Apple9-equipped iPhone is evidence of the hardware-capable path, not a counter-level proof of fixed-function execution.
- Drag one finger to orbit, pinch to zoom, two-finger drag to pan. Reset restores the camera and sun angle.
- Raster = conventional 1024×1024 depth shadow map. Metal RT = one any-hit sun visibility ray per directly lit opaque pixel, using native Metal primitive acceleration structures. Both use the same rasterized primary surfaces, direct illumination, color and ambient term. The scene uses original procedural colors and architecture, not game files.
- Sun: Auto animates the sun; Fixed freezes it. Use Reset then Fixed for repeatable comparisons.
- Resolution: 360/480/540/720 vertical pixels, aspect-preserving. This is not a full path tracer.
- The HUD measures completed GPU command frames per second, rolling P99 completion interval expressed as FPS, average GPU milliseconds, thermal state, triangle count and Metal allocations. These are not physical display timing or total process memory. The app does not use frame generation.
- Pause automatically on serious/critical thermal state. Let the device cool before pressing Resume; the button refuses to resume while thermally limited.

## Test procedure
1. Launch, screenshot the probe status, verify 3/3 and Apple9. On failure, export the report and try Raster.
2. Tap Reset and Sun: Fixed. At 480, compare shadows cast by the amber bridge and pillars in both modes. Pan and orbit to inspect contact shadow edges. Change Sun: Auto to verify shadows follow lighting.
3. At each target resolution, use same camera and fixed sun. After resetting metrics via mode selection, wait 10–30 seconds, note GPU ms and FPS. Use short runs first; do not push through thermal warnings.
4. Export via the Export button. Share m0_m1_report.json and frames.csv (also under Files → On My iPhone → VoxelRT if file sharing is exposed). CSV is bounded to recent ~36,000 frames, logs completed-frame intervals (0 on first sample; -1 GPU timestamp unavailable), mode, size, thermal state, mesh count, and allocated Metal bytes. A mode change may include a final queued frame from the previous mode, identified in CSV. Exclude first/long-stall rows when comparing.
5. Only after the smoke test passes, run a few minutes at your preferred mode. Let the phone cool if it pauses; do not override thermal protection.

## Acceptance gates
- CI: arm64 executable + compiled Metal library in IPA; compilation succeeds.
- M0: Apple9 true, supportsRaytracing true.
- M1: selfTestPassed true, hitDistance ~2.0, missPassed and rangePassed true, no error.
- M2: sceneAccelerationBytes > 0 and visually sensible shadows in both modes, GPU timings recorded, no command errors.
- Performance target: 30 FPS sustained is a stretch hypothesis; 60 FPS cap is a display request, not a benchmark result.

## Next steps (not implemented)
Dynamic chunk loading and voxel edits, greedy meshing + multiple BLAS/TLAS, material textures, reflections, one-bounce diffuse lighting, denoising, and MetalFX. Minecraft Java/Bedrock integration remains independent research and requires a lawful supported route; this project is a renderer experiment only.

See REVIEW.md for source verification and local checks.
