# PDL::ML::Engine::LibTorch

PyTorch LibTorch inference engine for PDL::ML.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **`Alien::LibTorch`**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pdl pkg-config gcc g++ make libtorch-dev libcrypt-dev libextutils-cppguess-perl
```

#### RHEL / Rocky Linux / Fedora (`dnf`)
```bash
sudo dnf install -y dnf-plugins-core epel-release
sudo dnf config-manager --set-enabled crb 2>/dev/null || true
sudo dnf install --enablerepo=epel -y perl perl-core perl-App-cpanminus perl-LWP-Protocol-https perl-PDL pkgconfig gcc gcc-c++ make
```

#### macOS (`brew`)
Install Xcode Command Line Tools (`xcode-select --install`), then:
```bash
brew install perl cpanm pytorch pkg-config
```

#### Windows (Strawberry Perl + Visual Studio Build Tools)
Official Windows `libtorch` archives (`libtorch-win-shared-with-deps-*.zip`)
are compiled with MSVC (`cl.exe`), whereas Strawberry Perl uses MinGW (`gcc`).
`Makefile.PL` bridges this automatically on `MSWin32`: it compiles the pure
`extern "C"` `libtorch_bridge.cc` into `pdl_libtorch_bridge.dll` using MSVC
`cl.exe` (via `vcvars64.bat`, including `/INCLUDE:?warp_size@cuda@at@@YAHXZ`
when `torch_cuda.lib` is present) and links MinGW `LibTorch.xs.dll` against
that C-ABI bridge DLL.

1. Install Strawberry Perl (5.40+ PDL Edition) and Visual Studio 2022 Build Tools
   (`Microsoft.VisualStudio.Workload.VCTools` + Windows SDK).
2. Download and unpack an official Windows LibTorch archive (CPU or CUDA, e.g.
   `libtorch-win-shared-with-deps-2.14.1+cu130.zip`) to `C:\opt\libtorch`.
3. Set `LIBTORCH_DIR` (and optionally `VCVARS64` if Visual Studio is in a custom
   location) and build:
```cmd
set LIBTORCH_DIR=C:\opt\libtorch
set PATH=C:\opt\libtorch\lib;%PATH%
cpanm Alien::LibTorch
perl Makefile.PL
gmake
gmake test
gmake install
```

## Installation

### From CPAN
```bash
cpanm PDL::ML::Engine::LibTorch
```

### From Source
From the `PDL/PDL-ML-Engine-LibTorch/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use PDL::ML::Engine::LibTorch;
```

Run `perldoc PDL::ML::Engine::LibTorch` for full API documentation and examples.

## Building & Running with CUDA LibTorch

If `Alien::LibTorch` installed a CPU-only `libtorch.so`, compile and link
`PDL::ML::Engine::LibTorch` against a **matched** CUDA `libtorch` tree (headers
and shared libraries from the exact same PyTorch/LibTorch build — never mix
headers from one version with `libtorch_cuda.so` from another, or Perl will
segfault on ABI mismatch):

```bash
# Example using a Python venv/site-packages PyTorch CUDA wheel (e.g., 2.12.1+cu130)
export LIBTORCH_DIR=/path/to/site-packages/torch
export LD_LIBRARY_PATH="$LIBTORCH_DIR/lib:/path/to/site-packages/nvidia/cu13/lib:${LD_LIBRARY_PATH:-}"

perl Makefile.PL
make -j"$(nproc)"
# On Linux, Makefile.PL automatically links -Wl,--no-as-needed -ltorch_cuda
# when libtorch_cuda.so is found in LIBTORCH_DIR/lib.
prove -j"$(nproc)" -bv t/
```

Quick CUDA verification:

```bash
perl -Iblib/lib -Iblib/arch -MPDL::LiteF -MPDL::ML::Engine::LibTorch -MPDL::ML::Engine::LibTorch::Tensor -e '
  print "devices: ", join(", ", PDL::ML::Engine::LibTorch->available_devices), "\n";
  my $a = PDL::ML::Engine::LibTorch::Tensor->from_pdl(float([[1,2],[3,4]]), device => "cuda:0");
  my $b = PDL::ML::Engine::LibTorch::Tensor->from_pdl(float([[5,6],[7,8]]), device => "cuda:0");
  print $a->matmul($b)->to_pdl, "\n";
'
```

**Notes:**
- On Linux, `ld` drops `libtorch_cuda.so` unless linked with `-Wl,--no-as-needed -ltorch_cuda -Wl,--as-needed`; `Makefile.PL` adds this automatically when `libtorch_cuda.*` is detected.
- On LibTorch 2.12+ CUDA-only Linux builds, `torch::hasMPS()` can throw `c10::Error: Backend doesn't support exchangeDevice()`; `libtorch_bridge.cc` wraps both `has_cuda()` and `has_mps()` in `try`/`catch`.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Engine::LibTorch`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Engine-LibTorch>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Engine-LibTorch/issues>

## License

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
