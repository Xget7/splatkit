# SplatKit for React Native

A real-time 3D Gaussian splatting (3DGS) viewer for React Native, drawn natively with Metal on iOS and Vulkan on Android.
Point `SplatKitView` at an `.spz` file on disk, give it a collider, and walk through the scene.

[![npm](https://img.shields.io/npm/v/@splatkit/react-native/next.svg)](https://www.npmjs.com/package/@splatkit/react-native)
[![license: MIT](https://img.shields.io/npm/l/@splatkit/react-native.svg)](https://github.com/Xget7/react-native-splatkit/blob/main/LICENSE)
[![platform: iOS | Android](https://img.shields.io/badge/platform-iOS%20%7C%20Android-lightgrey.svg)](#requirements)
[![architecture: Fabric](https://img.shields.io/badge/architecture-Fabric-blueviolet.svg)](#requirements)

![Walking a Gaussian splat capture in the example app](https://raw.githubusercontent.com/Xget7/splatkit/main/docs/media/example-walk.gif)

Beta: the API can change before 1.0, and every release so far is a prerelease under the `next` dist-tag.

## Requirements

| | Minimum |
| --- | --- |
| React Native | `0.87` (peer dependency `>=0.87.0 <0.89.0`; 0.87.1 is the validated version), New Architecture |
| iOS | 17.0+, A14 or M1 and newer |
| Android | API 29+, Vulkan 1.1, `arm64-v8a` |

## Install

```sh
npm install @splatkit/react-native@next
cd ios && pod install
```

Set `platform :ios, '17.0'` in the Podfile, and `minSdkVersion = 29` with `reactNativeArchitectures=arm64-v8a` on Android.

## Use

```tsx
import {useMemo, useState} from 'react';
import {StyleSheet} from 'react-native';
import {
  QualityPreset,
  SplatKitBuilder,
  SplatKitView,
  conservativeCapabilities,
  nativeCapabilitiesFromEvent,
  toNativeViewProps,
} from '@splatkit/react-native';

export function Scene({worldPath}: {worldPath: string}) {
  const [capabilities, setCapabilities] = useState(conservativeCapabilities);
  const configuration = useMemo(
    () =>
      new SplatKitBuilder()
        .withWorld({requestId: 'lobby', filePath: worldPath, maxShDegree: 3})
        .withPreset(QualityPreset.balanced)
        .build(capabilities),
    [worldPath, capabilities],
  );
  return (
    <SplatKitView
      style={StyleSheet.absoluteFill}
      {...toNativeViewProps(configuration)}
      onCapabilities={event => setCapabilities(nativeCapabilitiesFromEvent(event.nativeEvent))}
    />
  );
}
```

`worldPath` is an absolute path to a file in the app's storage; one finger drags to look around.

**[AGENTS.md](https://github.com/Xget7/react-native-splatkit/blob/main/AGENTS.md) is the whole integration guide**: template changes, world preparation, walking, quality, events, commands and error codes.
It ships in the package as `node_modules/@splatkit/react-native/AGENTS.md`; hand it to your coding agent, or read it yourself.

The [example app](https://github.com/Xget7/splatkit/tree/main/apps/react-native) walks a 12M splat world with a thumb stick and a stats display.
This package is generated from [Xget7/splatkit](https://github.com/Xget7/splatkit); issues and pull requests go there.
[Changelog](https://github.com/Xget7/react-native-splatkit/blob/main/CHANGELOG.md) | [MIT license](https://github.com/Xget7/react-native-splatkit/blob/main/LICENSE)
