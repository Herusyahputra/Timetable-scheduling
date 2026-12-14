# Camera Guide 9:16 Anti-Distortion Decisions

1. Target camera preview aspect ratio: vertical `9:16` (`16:9` portrait, height > width) matching upright handheld phone usage.
2. Anti-distortion capture & rendering strategy: request `ResolutionPreset.high` (720p, native `16:9` stream) in `CameraGuideController`, and render inside a `9:16` `ClipRRect` frame using `FittedBox(fit: BoxFit.cover, clipBehavior: Clip.hardEdge)` around a `SizedBox` sized to the camera preview's native oriented `previewSize` so the preview never stretches or squishes even if a device falls back to `4:3`.
3. Page layout hierarchy: header + status badge at top, rounded `9:16` camera frame in the middle (`Expanded` region, never obscured by status card), and status/control panel cleanly below with bounded scrollable height (`40%` viewport cap) to prevent overflow on small screens or large text scales.
4. Safety decision & demo controls: enforce fail-closed `HazardDecisionEngine` gating with fresh observation timestamps, and keep `RoomExitDemo` controls gated behind `--dart-define=ROOM_EXIT_DEMO=true` (disabled by default).
5. Verification: widget and unit tests covering `9:16` frame geometry (`16:9`, `4:3`, landscape, and short bounds), `CameraGuideController` safety lifecycle, `HazardDecisionEngine`, `RoomExitDemo`, and on-device Samsung Android verification (`SM_S711B`).
