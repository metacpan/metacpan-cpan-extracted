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
3. **I/O, preprocessing, tokenization, vector search, serving, and agents:**
   ```bash
   cpanm PDL::IO::Safetensors PDL::IO::GGUF PDL::IO::ONNX PDL::IO::Protobuf \
         PDL::IO::Arrow PDL::IO::DuckDB \
         PDL::ML::NDArray PDL::ML::Dataset PDL::ML::Hub PDL::ML::Preprocess \
         PDL::ML::Metrics PDL::ML::Quantize PDL::ML::Transformers PDL::ML::Vision \
         PDL::ML::Token::SentencePiece PDL::ML::Token::Tokenisers \
         PDL::ML::Vector::FAISS PDL::ML::RAG PDL::ML::Serve PDL::ML::Gateway \
         PDL::ML::MCP PDL::ML::A2A PDL::ML::Agent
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

## Training & Local-to-Cloud Workflow

`PDL::ML::Train` provides a pure-Perl epoch/mini-batch driver (`train_loop`,
`lr_cosine`, `lr_step`) with early stopping, per-batch NaN/Inf/BAD guards,
atomic checkpoint/resume, and optional `PDL::ML::Registry` registration.

- **Local training:** Use `PDL::ML::Train::train_loop` with any
  `is_trainer_compliant` trainer (e.g. `PDL::ML::Engine::LibTorch::Trainer`),
  or `PDL::ML::Tune` (`cross_validate`, `grid_search`) with any
  `is_estimator_compliant` estimator (`PDL::ML::Engine::MLPack`,
  `PDL::ML::Engine::XGBoost`, `PDL::ML::Engine::LibTorch::Trainer`).
- **Cloud scale-out (GPU/TPU):** Offload large training runs to GCP via
  `PDL::ML::Cloud::VertexAI->create_custom_job(...)` or
  `PDL::ML::Cloud::BigQueryML->create_model(...)`.
- **Register & Serve:** Register the best checkpoint in `PDL::ML::Registry`,
  load locally with `PDL::ML->load(...)`, or serve over HTTP with
  `PDL::ML::Serve`.

## Design Discussion & RFCs

Architecture proposals, draft RFCs, and cross-distribution design discussions
for the `PDL::ML` ecosystem are hosted on GitHub Discussions:

- [PDLPorters/PDL-ML Discussions](https://github.com/PDLPorters/PDL-ML/discussions) (see **Draft RFCs** for active proposals)

Cross-platform benchmark scripts live in [`maint/benchmarks/`](maint/benchmarks/),
and contributor conventions are documented in [`skills/pdl-ecosystem/`](skills/pdl-ecosystem/).

## License

Copyright (c) 2026 Google LLC and contributors.
Same terms as Perl itself.
