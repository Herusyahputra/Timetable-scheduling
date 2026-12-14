# Camera Guide 9:16 Anti-Distortion Decisions

1. Target codebase: `D:\Timetable-scheduling` (`com.example.timetable`, current branch `MJohan-Dev3`, preserving existing local changes).
2. Target camera preview aspect ratio: vertical `9:16` (`16:9` portrait, height > width) matching normal upright phone usage.
3. Anti-distortion capture & rendering strategy: request `ResolutionPreset.high` (720p, native `16:9` stream) in `CameraGuideController`, and render inside a `9:16` `ClipRRect` frame using `FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge)` around a `SizedBox` sized to the camera preview's native oriented `previewSize` so the preview never stretches or squishes even if a device falls back to `4:3`.
4. Page layout hierarchy: header + status badge at top, clean rounded `9:16` camera frame in the middle (`Expanded` region, never obscured by status card), and status/control panel cleanly below with bounded scrollable height to avoid overflow on small screens or large fonts.
5. Build workspace preparation: run `flutter clean` in `D:\Timetable-scheduling` to free Drive D disk space before building.
6. Device verification: build and install APK onto the connected USB Android device (`SM-S711B`) and inspect the live camera preview geometry on-device.
