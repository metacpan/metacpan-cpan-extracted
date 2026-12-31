# PDL::ML::Engine::ONNX

ONNX Runtime inference engine for PDL::ML.

## Prerequisites

- **Perl 5.16+**
- **`PDL`** (>= 2.080)
- **`Alien::libonnxruntime`**

### OS Package Quick-Start

#### Debian / Ubuntu (`apt`)
```bash
sudo apt-get update
sudo apt-get install -y perl cpanminus pdl pkg-config gcc g++ make libonnxruntime-dev libcrypt-dev libextutils-cppguess-perl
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
brew install perl cpanm onnxruntime pkg-config
```

#### Windows (Strawberry Perl + Official Microsoft ONNX Runtime)
1. Install Strawberry Perl (5.40+ PDL Edition) and download an official Microsoft
   `onnxruntime-win-x64-*.zip` (or `onnxruntime-win-x64-gpu-*.zip`) release from
   <https://github.com/microsoft/onnxruntime/releases> into `C:\opt\ort`.
2. Point `ONNXRUNTIME_ROOT` at the unpacked archive and build:
```cmd
set ONNXRUNTIME_ROOT=C:\opt\ort
set PATH=C:\opt\ort\lib;%PATH%
cpanm Alien::libonnxruntime
perl Makefile.PL
gmake
gmake test
gmake install
```
Note: On Windows 11, `PDL::ML::Engine::ONNX` automatically preloads
`Alien::libonnxruntime`'s `onnxruntime.dll` in `BEGIN` so Microsoft's older
inbox `C:\Windows\System32\onnxruntime.dll` does not shadow the linked runtime,
and converts UTF-8 model paths to `wchar_t` for `OrtApi::CreateSession`.

## Installation

### From CPAN
```bash
cpanm PDL::ML::Engine::ONNX
```

### From Source
From the `PDL/PDL-ML-Engine-ONNX/` directory:
```bash
cpanm --installdeps .
perl Makefile.PL
make
make test
sudo make install
```

## Usage

```perl
use PDL::ML::Engine::ONNX;
```

Run `perldoc PDL::ML::Engine::ONNX` for full API documentation and examples.

## Documentation & Support

- **Perldoc:** `perldoc PDL::ML::Engine::ONNX`
- **MetaCPAN:** <https://metacpan.org/release/PDL-ML-Engine-ONNX>
- **Issues:** <https://github.com/PDLPorters/PDL-ML-Engine-ONNX/issues>

## License

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself (the Artistic License 1.0 or the GNU General
Public License version 1 or later).
