# nalume-ui

Shared Nalume UI library for Zig 0.17 and the sibling patched DVUI package.

The exported Zig module is `nalume_ui`.

Public root exports:

- `components`: stateless controls returning user intent, including buttons, switches, sliders, menus, tabs, input styling, and device rows.
- `design`: typography, spacing, size tokens, and palette.
- `theme`: neutral Config, palette and opacity helpers, and per-frame theme installation.
- `fonts.Fonts`: shared asynchronous font runtime. Create with `Fonts.create(allocator, io, environ, application)` using an application config directory such as `"zfiler"` or `"launcher"`.
- `desktopFont(pixels: f32) dvui.Font`: em-pixel sizing using the active system body font. Call within an active DVUI frame.

Consumers supply application state and actions. Attach `fonts.hooks()` to `views.Manager.font_hooks` before creating views. Poll `fonts.poll(view)` outside frames and keep processing while `fonts.busy()`. After `theme.install`, call `fonts.applyTheme()` in each frame to install the body/mono aliases and common type scale. Destroy views and their Manager before `fonts.destroy()` so leases outlive all DVUI borrows. Theme installation mutates shared DVUI and library state on the rendering thread.

## Dependency contract

Add a path dependency named `nalume_ui` pointing to this repository and import `dependency.module("nalume_ui")`. The library depends on sibling `dvui`, `views`, and GUI-free `system-fonts`. It forwards identical `target`, `optimize`, `backend`, and `native-types` options to DVUI and views; system-fonts receives target and optimize only. Backend is `wayland` (default) or `testing`; native-types defaults to false.

When importing DVUI directly too, pass exactly the same explicit options to that dependency so Zig shares one DVUI module instance. Use backend=testing and native-types=true when a consumer also requires native backend types in its tests.

## Existing regression tests

Run from this repository:

```sh
nix develop /home/HumXC/nalume/zushell -c zig build test -Dbackend=testing -Dnative-types=false --system /home/HumXC/nalume/zushell/zig-pkg -j1
nix develop /home/HumXC/nalume/zushell -c zig build test -Dbackend=testing -Dnative-types=true --system /home/HumXC/nalume/zushell/zig-pkg -j1
```

Plain testing runs the controls regressions without native font runtime tests. With native-types=true, the four preserved font runtime regressions also cover complete clusters, late startup and duplicate requests, failed refresh, and rejected fallback publication. That test variant links EGL; it does not require a running compositor. Native builds require the Wayland/OpenGL libraries supplied by the same development environment.

For offline validation with the existing workspace cache, append `--system /home/HumXC/nalume/zushell/zig-pkg` to the test command.
