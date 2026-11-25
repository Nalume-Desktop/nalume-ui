# nalume-ui

Shared Nalume UI library for Zig 0.17 and the sibling patched DVUI package.

The exported Zig module is `nalume_ui`.

Public root exports:

- `components`: stateless controls returning user intent, including buttons, switches, sliders, menus, tabs, input styling, and device rows.
- `design`: spacing, size tokens, and palette.
- `typography`: semantic roles and system-face em-pixel conversion.
- `theme`: Config, palette, opacity, radii, `font(role)`, `scaledFont(role, scale)`, and per-frame installation.
- `config_paths`: `rootPath` resolves the shared `$XDG_CONFIG_HOME/nalume` directory and `appPath` resolves a named application subdirectory. Both fall back to `$HOME/.config/nalume` if the XDG path is missing, empty, or relative.
- `theme_store`: Initializes, loads, and saves theme configuration in the shared directory returned by `config_paths.rootPath`.
- `settings`: shared page titles, cards, footer metrics, and cancel/apply/reload actions.
- `fonts.Fonts`: shared asynchronous font runtime. Create with `Fonts.create(allocator, io, environ, application)` using an application config directory such as `"zfiler"` or `"launcher"`.
- `desktopFont(pixels: f32) dvui.Font`: retained for applications not yet migrated. New pages use semantic roles instead.

Consumers supply application state and actions. Attach `fonts.hooks()` to `views.Manager.font_hooks` before creating views. Poll `fonts.poll(view)` outside frames and keep processing while `fonts.busy()`. After `theme.install`, call `fonts.applyTheme()` in each frame to install the body/mono aliases and common type scale. Destroy views and their Manager before `fonts.destroy()` so leases outlive all DVUI borrows. Theme installation mutates shared DVUI and library state on the rendering thread.

## Typography contract

Ordinary pages select roles, never numeric font sizes. `theme.font(.page)` is 20 em pixels, `.section` 16, `.body` and `.control` 14, and `.caption` 13. These sizes and role weights live only in `typography.zig`; the active system family and actual font metrics determine the DVUI size. Workspace labels, prominent values, monospace text, and fitted clocks have explicit roles too.

Controls supply their default font. Prefer `components.pageTitle`, `sectionTitle`, `fieldLabel`, and `caption` for text, and `settings.pageTitle`, `card`, and `footer` for settings layouts. Footer results are intents; persistence and dirty-draft confirmation remain in the application.

Use `theme.scaledFont` for geometric preview scaling. Only explicit user-controlled font specimens should use low-level sizing. The zushell UI regression suite checks for unreviewed direct font sizing in its pages. File manager and launcher migration is intentionally deferred.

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
