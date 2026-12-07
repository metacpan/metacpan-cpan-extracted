# Bundled XCB headers

These public headers come from libxcb 1.17.0 and xcb-proto 1.17.0.
They are bundled so installing PXDE::XCB does not need XCB development
packages. The runtime remains the operating system's `libxcb.so.1`.

Official sources:

- https://xorg.freedesktop.org/archive/individual/lib/libxcb-1.17.0.tar.xz
  SHA-256: `599ebf9996710fea71622e6e184f3a8ad5b43d0e5fa8c4e407123c88a59a6d55`
- https://xorg.freedesktop.org/archive/individual/proto/xcb-proto-1.17.0.tar.xz
  SHA-256: `2c1bacd2110f4799f74de6ebb714b94cf6f80fb112316b1219480fd22562148c`

`xcb.h` and `xcbext.h` are byte-for-byte copies from libxcb's `src/`.
Upstream does not include `xproto.h` in its source archive. We generated it
with the unmodified upstream generator and protocol, then copied the output
without changes. From a temporary output directory, after extracting both:

```
python3 ../libxcb-1.17.0/src/c_client.py \
  -c libxcb -l 'X Version 11' -s 3 \
  -p ../xcb-proto-1.17.0 ../xcb-proto-1.17.0/src/xproto.xml
```

Python and xcb-proto are needed only when a maintainer updates this header,
never during installation. No generator or generated C implementation is
included in this distribution.

Header SHA-256 values:

```
70218365dcfd8b2e9202b145e9bafbaba042872eae046888680bf58c38cf30e6  xcb/xcb.h
b101d53f1bed75e659e7469f0b7a3eb213bf1cf228f821580c7020b8e70be647  xcb/xcbext.h
6f45223c52dc24621e7b307b26d39e4d7c884dc08900be619361e076fcac40ec  xcb/xproto.h
```

The libxcb and protocol licenses are preserved as `COPYING.libxcb` and
`COPYING.xcb-proto`. The original header notices remain intact.
`COPYING.xproto` preserves the complete copyright and license comment from
`src/xproto.xml`, which covers the generated core protocol declarations. Both upstream licenses allow redistribution.

Only public API functions and structures are used. There is no access to
libxcb's private connection layout. Configuration compiles and links references
to every XCB function called by the XS source. This required symbol set, plus
SONAME `libxcb.so.1`, defines compatibility; we do not infer a runtime version
from the bundled headers. Runtime versions actually tested are recorded in
`TESTING.md`. Symbol availability alone does not prove every runtime version.
