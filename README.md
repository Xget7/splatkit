# SplatKit

A native 3D Gaussian splatting (3DGS) viewer for Android (Vulkan), iOS (Metal) and React Native, on one C++17 engine.
Beta: the API can change before 1.0.

[![Maven Central](https://img.shields.io/maven-central/v/io.github.xget7/splatkit-android?label=Maven%20Central)](https://central.sonatype.com/artifact/io.github.xget7/splatkit-android)
[![SwiftPM](https://img.shields.io/github/v/release/Xget7/splatkit-ios?include_prereleases&label=SwiftPM)](https://github.com/Xget7/splatkit-ios/releases)
[![npm](https://img.shields.io/npm/v/@splatkit/react-native/latest?label=npm)](https://www.npmjs.com/package/@splatkit/react-native)
[![license: MIT](https://img.shields.io/github/license/Xget7/splatkit)](LICENSE)
[![android](https://img.shields.io/github/actions/workflow/status/Xget7/splatkit/android.yml?branch=main&label=android)](https://github.com/Xget7/splatkit/actions/workflows/android.yml)
[![ios](https://img.shields.io/github/actions/workflow/status/Xget7/splatkit/ios.yml?branch=main&label=ios)](https://github.com/Xget7/splatkit/actions/workflows/ios.yml)

![Walking a Gaussian splat capture in the React Native example](docs/media/example-walk.gif)

## Install

| Platform | Dependency | Needs |
|---|---|---|
| Android | `implementation("io.github.xget7:splatkit-android:0.1.0-beta.3")` | API 29+, Vulkan 1.1, arm64-v8a |
| iOS | Swift Package Manager, [splatkit-ios](https://github.com/Xget7/splatkit-ios), exact `0.1.0-beta.3` | iOS 17+, A14 or M1 and newer |
| React Native | `npm install @splatkit/react-native@next` | React Native 0.87, New Architecture |

## Use

```kotlin
val splats = SplatSurfaceView(this)
setContentView(splats)
splats.loadWorld(File(filesDir, "world.spz"))     // then forward resume(), pause() and release()
```

Worlds are `.spz`, `.lodsplat` or tilesets, prepared on a computer from any Gaussian splat PLY:

```sh
scripts/prepare-world.sh scene.ply out/ --collider   # --lod for several million splats, --tiles past phone memory
```

**[AGENTS.md](AGENTS.md) is the whole integration guide**: hosts for Android, iOS and React Native, world preparation, limits and error codes.
Hand it to your coding agent, or read it yourself.

## What it does

- Sorts, culls and draws on the GPU, with a level-of-detail tree and tile streaming for worlds larger than memory.
- Walks a world against a collider mesh, flies without one, and orbits a point.
- Loads spherical harmonics up to degree 3 and lets the host trade render scale, SH degree and splat budget per view.
- Draws no UI of its own: the host owns every control and reads events and stats.
- Offers part labels with highlighting and picking, reveal sweeps and load verification to C++ hosts.

## Limits

- Tested on an iPhone 17 Pro and a Xiaomi Mi 9 (Adreno 640); Mali is untested, and thermal behaviour over hours is unmeasured.
- The level-of-detail budget tops out at 4M splats; a renderer that cannot sort on the GPU fails the load.
- LOD parents, sub-pixel culling and 16-bit depth keys can change the image; there is no universal frame-rate guarantee.
- A single-file world keeps its whole hierarchy in memory; a tileset streams within a budget.

[Changelog](CHANGELOG.md) | [Releasing](docs/RELEASING.md) | [Validation](docs/VALIDATION.md) | [Benchmarks](docs/BENCHMARKS.md) | [MIT license](LICENSE) | [Third-party licenses](THIRD_PARTY_LICENSES.txt)
