package PDL::ML;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);

our $VERSION = '0.006';

my %BACKENDS = (
    onnx     => { class => 'PDL::ML::Engine::ONNX',     exts => [qw(.onnx)] },
    litert   => { class => 'PDL::ML::Engine::LiteRT',   exts => [qw(.tflite)] },
    tensorrt => { class => 'PDL::ML::Engine::TensorRT', exts => [qw(.engine .plan .trt)] },
    libtorch => { class => 'PDL::ML::Engine::LibTorch', exts => [qw(.pt .pts .torchscript)] },
    trivial  => { class => 'PDL::ML::Engine::Trivial',  exts => [] },
);

my %EXT_TO_BACKEND = (
    '.onnx'        => 'onnx',
    '.tflite'      => 'litert',
    '.engine'      => 'tensorrt',
    '.plan'        => 'tensorrt',
    '.trt'         => 'tensorrt',
    '.pt'          => 'libtorch',
    '.pts'         => 'libtorch',
    '.torchscript' => 'libtorch',
);

my $DEVICE_RE = qr/\A(?:auto|cpu|(?:cuda|edgetpu|npu|gpu)(?::\d+)?)\z/;

sub register_backend {
    my ($class, $name, $pkg, $exts) = @_;
    croak 'Backend name and package required'
        unless defined $name && length $name && defined $pkg && length $pkg;
    $exts //= [];
    croak 'Extensions must be an arrayref' unless ref($exts) eq 'ARRAY';
    $BACKENDS{$name} = { class => $pkg, exts => [ @{$exts} ] };
    for my $ext (@{$exts}) {
        $EXT_TO_BACKEND{ lc $ext } = $name;
    }
    return 1;
}

sub _try_require {
    my ($pkg) = @_;
    (my $file = "$pkg.pm") =~ s{::}{/}g;
    return 1 if $INC{$file};
    return eval "require $pkg; 1";
}

sub engines {
    my ($class) = @_;
    my @found;
    for my $name (sort keys %BACKENDS) {
        push @found, $name if _try_require($BACKENDS{$name}{class});
    }
    return @found;
}

sub _resolve_uri {
    my ($uri) = @_;
    return $uri unless defined $uri;

    if ($uri =~ m{\Afile://(.*)$}i) {
        my $path = $1;
        $path =~ s{^localhost(?=/|$)}{}i;
        $path =~ s/%([0-9A-Fa-f]{2})/chr(hex($1))/eg;
        return $path;
    }

    if ($uri =~ m{\A(?:hf|gs|kaggle|https?)://}i) {
        _try_require('PDL::ML::Hub')
            or croak "Loading URI '$uri' requires PDL::ML::Hub";
        return PDL::ML::Hub::fetch($uri);
    }

    return $uri;
}

sub _validate_opts {
    my (%opts) = @_;
    if (defined $opts{device} && $opts{device} !~ $DEVICE_RE) {
        croak "Invalid device '$opts{device}': expected auto, cpu, cuda[:N], edgetpu[:N], npu[:N], or gpu[:N]";
    }
    return;
}

sub load {
    my ($class, $target, %opts) = @_;
    croak 'Model path, URI, or arrayref of paths/URIs required'
        unless defined $target;
    _validate_opts(%opts);

    if (ref($target) eq 'ARRAY') {
        return map { $class->load($_, %opts) } @{$target};
    }

    my $local_path = _resolve_uri($target);

    # Explicit engine selection (the ONLY way to load 'trivial'; never auto-fallback)
    if (defined $opts{engine}) {
        my $eng_name = delete $opts{engine};
        my $entry = $BACKENDS{$eng_name}
            or croak "Unknown engine '$eng_name'";
        my $pkg = $entry->{class};
        _try_require($pkg)
            or croak "Engine '$eng_name' ($pkg) is not installed";
        return $pkg->load($local_path, %opts);
    }

    my ($ext) = ($local_path =~ /(\.[^.\/\\]+)\z/);
    $ext = defined $ext ? lc $ext : '';

    if ($ext eq '.json') {
        _try_require('PDL::ML::Token::Tokenisers')
            or croak "Loading '$local_path' requires PDL::ML::Token::Tokenisers";
        return PDL::ML::Token::Tokenisers->load($local_path);
    }

    if ($ext eq '.model') {
        _try_require('PDL::ML::Token::SentencePiece')
            or croak "Loading '$local_path' requires PDL::ML::Token::SentencePiece";
        return PDL::ML::Token::SentencePiece->load($local_path);
    }

    if ($ext eq '.safetensors') {
        _try_require('PDL::IO::Safetensors')
            or croak "Loading '$local_path' requires PDL::IO::Safetensors";
        return PDL::IO::Safetensors::rsafetensors($local_path);
    }

    my $eng_name = $EXT_TO_BACKEND{$ext}
        or croak "Cannot infer backend for '$local_path' (pass engine => '...')";

    my $pkg = $BACKENDS{$eng_name}{class};
    _try_require($pkg)
        or croak "Backend '$eng_name' ($pkg) is required for '$local_path' but is not installed";

    return $pkg->load($local_path, %opts);
}

1;
__END__

=head1 NAME

PDL::ML - Unified machine learning inference interface for PDL

=head1 SYNOPSIS

    use PDL;
    use PDL::ML;

    # 1. Fetch a model and run inference
    my $eng   = PDL::ML->load('resnet18.onnx');
    my $probs = $eng->predict($image)->squeeze->softmax;
    printf "Top class: %d (%.4f)\n", $probs->maximum_ind, $probs->max;

    # 2. Serve models through PDL::ML::Gateway + PDL::ML::Serve
    use PDL::ML::Serve;
    use PDL::ML::Gateway;
    my $gw = PDL::ML::Gateway->new(backends => [ $eng ]);

=head1 OVERVIEW

The C<PDL::ML> ecosystem is organised into five layers:

                  +-----------------------------------+
                  |     PDL::ML  (Thin Interface)     |
                  |  load($path_or_uri | \@uris)      |
                  |  + Engine::Trivial + Test::PDL::ML|
                  +---+------+------------+-------+---+
                      |      |            |       |
      +---------------+      |            |       +---------------+
      v (optional)           v (optional) v (direct dispatch)     v (optional)
+-------------------+  +-------------+  +-------------------+  +-------------+
| Layer 5: Hub,     |  | Layer 4:    |  | Layer 3: Runners  |  | Layer 2:    |
| Gateway, Serve,   |  | Token::*,   |  | ONNX, LiteRT,     |  | PDL::IO::*  |
| RAG, Vector::FAISS|  | Preprocess, |  | TensorRT, LibTorch|  | Arrow, GGUF,|
|                   |  | Metrics,    |  |                   |  | ONNX, Proto,|
|                   |  | Quantize    |  |                   |  | Safetensors,|
|                   |  |             |  |                   |  | DuckDB      |
+-------------------+  +-------------+  +---------+---------+  +-------------+
                                                  |
                       +--------------------------+
                       v
+-------------------------------------------------------------------------+
| Layer 1: Native SDKs -- PDLPorters Alien::* (including Alien::libggml)  |
+-------------------------------------------------------------------------+

=head1 DESCRIPTION

C<PDL::ML> is a pure-Perl, zero-coupling interface modeled on
L<PDL::Graphics::Simple>. It dispatches directly to installed
C<PDL::ML::Engine::*> backends without requiring any native inference SDKs at
install time.

This distribution also ships L<PDL::ML::Engine::Trivial> (an opt-in-only
pure-PDL reference runner; C<PDL::ML-E<gt>load> never falls back to it
automatically), L<Test::PDL::ML> (the shared runner compliance test suite),
and L<PDL::Demos::ML>.

=head1 METHODS

=head2 load($path_or_uri, %opts) / load(\@uris, %opts)

Loads a model, tokenizer, or weight file by extension or explicit
C<< engine => $name >>. Supports C<file:> URIs directly and delegates
C<hf://>, C<gs://>, C<kaggle://>, and C<http(s)://> URIs to
L<PDL::ML::Hub> when installed. Passing an arrayref returns the list of
corresponding loaded objects.

=head2 engines

Returns the sorted list of canonical names for installed runner backends.

=head2 register_backend($name, $package, \@extensions)

Registers an additional backend class and optional file extensions.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
