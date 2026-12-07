# RmlUi 6.3 patches

These patches apply to the official RmlUi 6.3 source archive (SHA-256
`d977298bb6147610e5984d5db85ddf284020d655a8713913f6982074f1dbdede`).
They keep the upstream MIT license. See the installed RmlUi license notices.

## SVG resource ownership

`0001-svg-render-manager.patch` adds RenderManager identity to the SVG
handle key and to each cached texture. Both lookup and release use that
identity. Geometry stays under its owner's texture. Parsed LunaSVG
documents can still be shared. No public API or ABI is changed.

RmlUi 6.3 keys handles by source, dimensions, crop setting and color. Its
texture lookup uses only dimensions and crop setting. Geometry::Render
uses the manager stored inside the geometry, so a second RenderInterface
can send a draw to the first renderer. Changing only the handle key is
not enough: different colors can still share the wrong texture.

The headless test in `inc/svg-probe.cpp` reproduces the problem with
unpatched 6.3: `SVG draw sent to another RenderInterface`. It passes with
the patch. It checks equal and different colors, same-manager reuse,
actual red RGBA pixels, file and inline SVG, decorators, context removal,
texture regeneration, unused manager release, and repeated shutdown.

Upstream review on 2026-12-06 covered the 6.3 tag, SVGCache history, current
master at `09cd90f30af417cdbe43ce76ef67537145f1d0f7`, and pull request
searches for SVG cache and RenderManager. No replacement fix was found.
Recheck upstream before updating the pinned native release.

## CMake dependency discovery

`0002-svg-threads.patch` finds Threads before loading LunaSVG. PlutoVG
1.3.1 exports a reference to Threads::Threads without finding that target
in its installed package. The change also reaches installed RmlUi CMake
metadata, so downstream CMake consumers get the same correction.

## Reproducing the patch

From this distribution's root, with Text::Patch installed:

    perl inc/apply-patches.pl /path/to/RmlUi-6.3

The script verifies SHA-256 hashes before and after each patch. It accepts
an already patched file, but rejects an unknown source revision. It needs
neither git nor a platform-specific patch executable. Both patches and
the script are in the CPAN archive.

System installations are not modified. Every accepted native library must
compile and run the same SVG regression at build time. A system package
with SVG disabled or incorrect ownership is rejected. Reconfigure with
ALIEN_INSTALL_TYPE=share to build the corrected copy. This is a behavior
check, not a claim based on the version number or a vendor label.
