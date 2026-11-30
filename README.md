# Turnip-Adreno650

Build project for a root-free, AdrenoTools-compatible Mesa Turnip Vulkan driver targeting the POCO F3 (Snapdragon 870 / Adreno 650).

## Current milestone

**Milestone 0 — clean upstream baseline.** The first build intentionally uses unpatched Mesa upstream `main`. This gives us a reproducible reference before attempting Adreno-650-specific changes. It is not claimed to be faster or fully validated on the phone until it has been installed and tested on the POCO F3.

## Build

GitHub Actions builds the Android ARM64 Vulkan Freedreno driver with:

- Mesa upstream: `https://gitlab.freedesktop.org/mesa/mesa.git`, ref `main` (the exact commit is recorded in the artifact).
- Android NDK r28c, target API 33.
- Meson cross compilation, Android/Bionic, KGSL.
- Vulkan driver: `freedreno`; Gallium drivers disabled.
- No third-party patches in the baseline.

The workflow runs on changes to the build configuration and can also be started manually from the Actions tab.

## Output

The artifact contains an AdrenoTools-compatible ZIP with:

- `libvulkan_freedreno.so`
- `meta.json`

It also includes a SHA-256 checksum and build information. Import the inner driver ZIP in an emulator's driver manager / AdrenoTools-compatible driver picker. Do not flash it as a system or Magisk module.

## Validation levels

1. **Build validation:** compiler completed and produced the shared library.
2. **Structural validation:** AArch64 ELF, Vulkan ICD entry points, package integrity and SHA-256.
3. **Device validation:** must be tested on the POCO F3 with the intended emulator. A successful CI build does not prove runtime compatibility, stability or performance.

## Next steps

After the upstream baseline is built and tested on the phone, investigate targeted changes for Adreno 650 based on actual emulator logs and reproducible regressions. Keep upstream and experimental variants separate.

## License

Mesa is a collection of components under multiple licenses. This repository's build configuration is provided as-is; the driver remains subject to the licenses of the Mesa source components used for the build.
