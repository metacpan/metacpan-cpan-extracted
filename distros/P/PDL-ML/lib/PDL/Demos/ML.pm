package PDL::Demos::ML;

use 5.010;
use strict;
use warnings;

our $VERSION = '0.010';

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
        [ comment => <<'EOF' ],
Next: an end-to-end CPU-only Train -> Evaluate -> Register -> Predict workflow
using PDL::ML::Train and PDL::ML::Registry (no external engine required).
EOF
        [ act => <<'EOF' ],
use PDL;
use File::Temp qw(tempdir);
use PDL::ML::Train qw(train_loop lr_cosine);
use PDL::ML::Registry;

{
    package PDL::Demos::ML::_TinyLinear;
    use strict;
    use warnings;
    use PDL::LiteF;
    use JSON::PP qw(decode_json encode_json);
    sub CLONE_SKIP { return 1; }
    sub new {
        my ($class, %o) = @_;
        return bless { w => 0.0, b => 0.0, lr => ($o{lr} // 0.05) }, $class;
    }
    sub set_lr { my ($self, $lr) = @_; $self->{lr} = $lr; return; }
    sub predict { my ($self, $X) = @_; return $X * $self->{w} + $self->{b}; }
    sub eval_step {
        my ($self, $X, $y) = @_;
        my $err = $self->predict($X) - $y;
        return (($err * $err)->avg)->sclr;
    }
    sub train_step {
        my ($self, $X, $y) = @_;
        my $err  = $self->predict($X) - $y;
        my $loss = (($err * $err)->avg)->sclr;
        my $dw   = (2 * ($err * $X)->avg)->sclr;
        my $db   = (2 * $err->avg)->sclr;
        $self->{w} -= $self->{lr} * $dw;
        $self->{b} -= $self->{lr} * $db;
        return $loss;
    }
    sub save_checkpoint {
        my ($self, $path) = @_;
        open my $fh, '>', $path or die $!;
        print {$fh} encode_json({ w => $self->{w}, b => $self->{b}, lr => $self->{lr} });
        close $fh;
        return 1;
    }
    sub load_checkpoint {
        my ($self, $path) = @_;
        open my $fh, '<', $path or die $!;
        local $/;
        my $d = decode_json(<$fh>);
        close $fh;
        @{$self}{qw(w b lr)} = @{$d}{qw(w b lr)};
        return 1;
    }
}

my $X   = double(1, 2, 3, 4);
my $y   = 2.0 * $X + 1.0;
my $dir = tempdir(CLEANUP => 1);
my $reg = PDL::ML::Registry->new(root => "$dir/registry");
my $tr  = PDL::Demos::ML::_TinyLinear->new(lr => 0.05);

my $res = train_loop(
    trainer        => $tr,
    train_data     => [ [ $X, $y ] ],
    val_data       => [ [ $X, $y ] ],
    epochs         => 25,
    lr_sched       => lr_cosine(lr_max => 0.05, lr_min => 0.005, epochs => 25),
    checkpoint_dir => "$dir/ckpt",
    registry       => $reg,
    model_name     => 'demo-linear',
    model_version  => 'v1',
);

print sprintf("Trained %d epochs (best_loss=%.6f), registered demo-linear/v1\n",
    $res->{epochs_run}, $res->{best_loss});
print 'Predict [5]: ', $tr->predict(double(5)), "\n";
print "Tip: serve registered checkpoints over HTTP with PDL::ML::Serve.\n";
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

C<PDL::Demos::ML> provides the standard C<info()> and C<demo()> hooks for
L<PDL::Demos>, giving users an interactive, zero-external-dependency tour of
the L<PDL::ML> ecosystem from the C<pdl> shell (C<demo ml>).

=head1 DEMONSTRATIONS

Running C<demo ml> walks through two self-contained, CPU-only steps:

=over 4

=item 1. Unified Inference Interface (L<PDL::ML> + L<PDL::ML::Engine::Trivial>)

Loads the opt-in pure-PDL reference runner via C<< PDL::ML->load(...) >> and
runs C<predict()> on a 1-D C<float> ndarray, illustrating the same interface
used by native engines (L<PDL::ML::Engine::ONNX>, L<PDL::ML::Engine::LiteRT>,
L<PDL::ML::Engine::TensorRT>, and L<PDL::ML::Engine::LibTorch>).

=item 2. Train -> Evaluate -> Register -> Predict (L<PDL::ML::Train> + L<PDL::ML::Registry>)

Trains a tiny pure-PDL linear model on synthetic data using
L<PDL::ML::Train/train_loop> with cosine-annealing learning-rate scheduling
(L<PDL::ML::Train/lr_cosine>), atomic checkpointing, and automatic registration
of the best checkpoint into a temporary L<PDL::ML::Registry>, then runs a
prediction and notes the handoff to L<PDL::ML::Serve>.

=back

=head1 FUNCTIONS

=head2 info

=for ref

C<info> in L<PDL::Demos::ML> (Interactive PDL::Demos showcase for PDL::ML).

=head2 demo

=for ref

C<demo> in L<PDL::Demos::ML> (Interactive PDL::Demos showcase for PDL::ML).

=head1 SEE ALSO

L<PDL::Demos>, L<PDL::ML>, L<PDL::ML::Train>, L<PDL::ML::Registry>,
L<PDL::ML::Tune>, L<Test::PDL::ML>.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
