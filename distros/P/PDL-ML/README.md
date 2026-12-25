# PDL::ML

Unified machine learning inference interface, compliance test suite, and demos for
[PDL](https://pdl.perl.org) (ONNX, LiteRT, TensorRT, LibTorch, and the opt-in
pure-PDL `PDL::ML::Engine::Trivial` reference runner).

## Installation

```bash
cpanm PDL::ML
```

Or from source:

```bash
perl Makefile.PL
make
make test
make install
```

### Multi-Distribution Installation Order

When installing the `PDL::ML` stack across a clean host, install in dependency
order:

1. **Core interface & compliance harness:**
   ```bash
   cpanm PDL::ML
   ```
2. **Native library wrappers (`Alien::*`, install only what your host uses):**
   ```bash
   cpanm Alien::libonnxruntime Alien::LiteRT Alien::TensorRT Alien::LibTorch \
         Alien::Arrow Alien::DuckDB Alien::FAISS Alien::MLPack Alien::XGBoost \
         Alien::SentencePiece Alien::libggml
   ```
3. **I/O, preprocessing, tokenization, vector search, and serving:**
   ```bash
   cpanm PDL::IO::Safetensors PDL::IO::GGUF PDL::IO::ONNX PDL::IO::Protobuf \
         PDL::IO::Arrow PDL::IO::DuckDB \
         PDL::ML::Hub PDL::ML::Preprocess PDL::ML::Metrics PDL::ML::Quantize \
         PDL::ML::Token::SentencePiece PDL::ML::Token::Tokenisers \
         PDL::ML::Vector::FAISS PDL::ML::RAG PDL::ML::Serve PDL::ML::Gateway
   ```
4. **Inference & estimator engines matching your host accelerator:**
   ```bash
   cpanm PDL::ML::Engine::ONNX PDL::ML::Engine::LiteRT \
         PDL::ML::Engine::TensorRT PDL::ML::Engine::LibTorch \
         PDL::ML::Engine::MLPack PDL::ML::Engine::XGBoost
   ```

Each distribution's `Makefile.PL` probes `pkg-config` and system headers first
and falls back to its `Alien::*` `share` build when no system library is
present (control system vs. share installation via `Alien::Build`'s
`ALIEN_INSTALL_TYPE`).

## Quick Start

```perl
use PDL;
use PDL::ML;

my $eng   = PDL::ML->load('resnet18.onnx');          # or .tflite / .engine / .pt
my $probs = $eng->predict($image)->squeeze->softmax;
printf "Top class: %d (%.4f)\n", $probs->maximum_ind, $probs->max;
```

## Testing a Backend

```perl
use Test::More;
use Test::PDL::ML;
use PDL::LiteF;
use PDL::ML::Engine::MyBackend;

is_runner_compliant(
    'PDL::ML::Engine::MyBackend',
    model_path   => 't/data/tiny.model',
    sample_input => float([1, 2, 3]),
);

done_testing();
```

## License

Copyright (c) 2026 Google LLC and contributors.
Same terms as Perl itself.
