# PDL::ML

Unified machine learning inference facade, compliance test suite, and demos for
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

Copyright 2026 C.J. Collier and contributors.
Same terms as Perl itself.
