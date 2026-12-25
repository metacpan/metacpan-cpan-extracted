package PDL::Demos::ML;

use 5.010;
use strict;
use warnings;

our $VERSION = '0.006';

sub info {
    return ('ml', 'PDL::ML unified machine learning inference interface');
}

sub demo {
    return (
        [ comment => <<'EOF' ],
Welcome to the PDL::ML demo!

PDL::ML provides a PDL::Graphics::Simple-style interface over native inference
engines (ONNX, LiteRT, TensorRT, LibTorch) plus an opt-in pure-PDL reference
runner (PDL::ML::Engine::Trivial) used here so the demo runs anywhere.
EOF
        [ act => <<'EOF' ],
use PDL;
use PDL::ML;

my $eng   = PDL::ML->load('demo.trivial', engine => 'trivial', scale => 1.5);
my $input = float([1, 2, 3]);
my $out   = $eng->predict($input);

print 'Engine:  ', $eng->engine_name, ' (', $eng->device, ")\n";
print 'Input:   ', $input, "\n";
print 'Output:  ', $out, "\n";
EOF
    );
}

1;
__END__

=head1 NAME

PDL::Demos::ML - Interactive PDL::Demos showcase for PDL::ML

=head1 SYNOPSIS

    perl -MPDL::Demos -e 'PDL::Demos::run("ml")'

=head1 DESCRIPTION

Provides the standard C<info()> and C<demo()> hooks for L<PDL::Demos>.

=cut
