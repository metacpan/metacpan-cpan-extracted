# PCC Winter 2026 demo target

The December goal is intentionally bounded.

## Required

1. PETdisk MAX endpoint replaces `petdisk.php` for directory listing and PRG/SEQ/D64 access.
2. Meatloaf endpoint replaces the published directory-listing PHP script and serves ordinary files.
3. PET 4032 loads a dynamically generated `PCCDEMO.PRG`.
4. C64/Meatloaf loads the same application concept as a C64-targeted PRG.
5. The demo clearly shows that the device bindings differ while the application core is shared.

## Desirable

- one small server-state or identity interaction
- improved PET-native highlighted menu behavior
- file-backed sessions on shared hosting
- an Ave Maria / Rosary service demonstration

## Optional

- Commander X16 target
- native 6502 UI runtime
- live assembly through 64tass
- `Alien::64tass` or another packaged assembler toolchain

The talk does not depend on the optional items. Tokenized BASIC PRGs are enough
to demonstrate server-rendered executable application state.
