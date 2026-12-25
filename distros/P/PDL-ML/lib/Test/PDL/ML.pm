package Test::PDL::ML;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use Exporter qw(import);
use File::Temp qw(tempdir);
use Test::More;
use PDL::Types ();

our $VERSION = '0.006';
our @EXPORT  = qw(
    is_runner_compliant
    is_estimator_compliant
    is_ndarray_backend_compliant
    is_checkpoint_compatible
);

sub is_runner_compliant {
    my ($class, %opts) = @_;
    croak 'Engine class name required' unless defined $class && length $class;
    my $model_path = $opts{model_path}
        // croak 'model_path option is required';
    my $sample_input = $opts{sample_input}
        // croak 'sample_input option is required';
    my $load_opts = $opts{load_opts} // {};

    subtest "PDL::ML runner compliance: $class" => sub {
        my $eng = $class->load($model_path, %{$load_opts});
        ok(defined $eng && ref($eng), "$class->load returned an object");

        for my $meth (qw(
            engine_name backend_version available_devices device
            integer_type inputs outputs run predict
        )) {
            can_ok($eng, $meth);
        }

        my $name = $eng->engine_name;
        like($name, qr/./, "engine_name returns non-empty string ('$name')");

        my $ver = $eng->backend_version;
        like($ver, qr/./, "backend_version returns non-empty string ('$ver')");

        my @devs = $eng->available_devices;
        ok(scalar(@devs) >= 1, 'available_devices returns at least one device');

        my $dev = $eng->device;
        ok(defined $dev && length $dev && $dev ne 'auto',
            "device returns a resolved device ('$dev', never 'auto')");

        my $itype = $eng->integer_type;
        isa_ok($itype, 'PDL::Type', 'integer_type returns a PDL::Type object');

        my $inputs = $eng->inputs;
        is(ref($inputs), 'ARRAY', 'inputs() returns an arrayref');
        ok(scalar(@{$inputs}) >= 1, 'inputs() describes at least one input');
        for my $spec (@{$inputs}) {
            ok(defined $spec->{name}, 'input spec has name');
            is(ref($spec->{dims}), 'ARRAY', 'input spec has dims arrayref');
            ok(!defined($spec->{type}) || eval { $spec->{type}->isa('PDL::Type') },
                'input spec type is PDL::Type or undef');
        }

        my $outputs = $eng->outputs;
        is(ref($outputs), 'ARRAY', 'outputs() returns an arrayref');
        ok(scalar(@{$outputs}) >= 1, 'outputs() describes at least one output');

        # run() with valid named input
        my $in_name = $inputs->[0]{name};
        my $out_hash = $eng->run({ $in_name => $sample_input });
        is(ref($out_hash), 'HASH', 'run() returns a hashref');
        my $out_name = $outputs->[0]{name};
        ok(exists $out_hash->{$out_name}, "run() output contains '$out_name'");
        isa_ok($out_hash->{$out_name}, 'PDL', "run() output '$out_name' is a PDL ndarray");

        # run() validation: missing required key & unknown extra key must croak
        eval { $eng->run({}) };
        ok($@, 'run({}) croaks on missing required input');

        eval { $eng->run({ $in_name => $sample_input, __nonexistent_key__ => $sample_input }) };
        ok($@, 'run() croaks on unknown extra input key');

        # predict() in scalar context
        my $pred = $eng->predict($sample_input);
        isa_ok($pred, 'PDL', 'predict() returns a PDL ndarray in scalar context');
    };
}

sub is_estimator_compliant {
    my ($class, %opts) = @_;
    croak 'Estimator class name required' unless defined $class && length $class;
    my $X = $opts{X} // croak 'X option is required';
    my $y = $opts{y} // croak 'y option is required';
    my $X_test   = $opts{X_test}   // $X;
    my $new_opts = $opts{new_opts} // {};
    my $tol      = $opts{tol}      // 1e-4;
    my $ext      = $opts{ext}      // '.model';

    subtest "PDL::ML estimator compliance: $class" => sub {
        for my $meth (qw(
            engine_name backend_version new fit predict save load CLONE_SKIP
        )) {
            can_ok($class, $meth);
        }

        my $name = $class->engine_name;
        like($name, qr/./, "engine_name returns non-empty string ('$name')");

        my $ver = $class->backend_version;
        like($ver, qr/./, "backend_version returns non-empty string ('$ver')");

        is($class->CLONE_SKIP, 1, 'CLONE_SKIP returns 1');

        my $est = $class->new(%{$new_opts});
        ok(defined $est && ref($est), "$class->new returned an object");

        eval { $est->predict($X_test) };
        ok($@, 'predict() before fit() croaks');

        my $fitted = $est->fit($X, $y);
        ok(defined $fitted && ref($fitted), 'fit() returns estimator object');

        my $preds = $fitted->predict($X_test);
        isa_ok($preds, 'PDL', 'predict($X_test) returns a PDL ndarray');

        my $dir  = tempdir(CLEANUP => 1);
        my $path = "$dir/estimator$ext";
        ok($fitted->save($path), 'save($path) succeeded');
        ok(-s $path, 'saved model file is non-empty');

        my $reloaded = $class->load($path);
        ok(defined $reloaded && ref($reloaded), "$class->load returned an object");
        my $preds2 = $reloaded->predict($X_test);
        isa_ok($preds2, 'PDL', 'reloaded predict($X_test) returns a PDL ndarray');
        my $max_diff = abs($preds->double - $preds2->double)->max;
        ok($max_diff <= $tol, "reloaded predictions match original within $tol (max diff=$max_diff)");
    };
}

sub is_ndarray_backend_compliant {
    my ($backend, %opts) = @_;
    croak 'Backend class name required' unless defined $backend && length $backend;
    my $sample = $opts{sample_pdl};
    my $device = $opts{device} // 'cpu';

    subtest "PDL::ML ndarray backend compliance: $backend" => sub {
        for my $meth (qw(name is_available supports_device from_pdl to_pdl shape dtype nelem data_ptr clone)) {
            can_ok($backend, $meth);
        }
        my $name = $backend->name;
        like($name, qr/./, "name() returns non-empty string ('$name')");
        ok($backend->is_available, 'is_available() returns true');
        ok($backend->supports_device($device), "supports_device('$device') returns true");

        if (defined $sample) {
            my $h = $backend->from_pdl($sample, device => $device);
            ok(defined $h, 'from_pdl() returned a handle');
            is_deeply([$backend->shape($h)], [$sample->dims], 'shape() matches PDL dims');
            is($backend->nelem($h), $sample->nelem, 'nelem() matches PDL nelem');
            my $rt = $backend->to_pdl($h);
            isa_ok($rt, 'PDL', 'to_pdl() returns a PDL ndarray');
            is_deeply([$rt->dims], [$sample->dims], 'to_pdl() dims match');
        }
    };
}

sub is_checkpoint_compatible {
    my ($class, %opts) = @_;
    croak 'Checkpoint class name required' unless defined $class && length $class;
    my $fixture = $opts{fixture_path};
    my $load_opts = $opts{load_opts} // {};

    subtest "PDL::ML checkpoint compatibility: $class" => sub {
        can_ok($class, 'save');
        can_ok($class, 'load');
        can_ok($class, 'load_state_dict');
        if (defined $fixture) {
            my $obj = $class->load($fixture, %{$load_opts});
            ok(defined $obj && ref($obj), "$class->load('$fixture') returned an object");
        }
    };
}

1;
__END__

=head1 NAME

Test::PDL::ML - Shared compliance test suite for PDL::ML inference engines

=head1 SYNOPSIS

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

=head1 DESCRIPTION

C<Test::PDL::ML> mirrors L<Test::PDL> by providing the shared compliance test
function C<is_runner_compliant($class, %opts)> directly inside C<PDL-ML>.
Backend distributions C<use Test::PDL::ML;> directly without skip guards.

=head1 FUNCTIONS

=head2 is_runner_compliant($class, %opts)

Runs a L<Test::More/subtest> verifying the full C<PDL::ML> runner contract
against C<$class>. Required options: C<model_path>, C<sample_input>. Optional:
C<load_opts> (hashref passed to C<< $class->load >>).

=head2 is_estimator_compliant($class, %opts)

Runs a L<Test::More/subtest> verifying the C<PDL::ML> stateful estimator
contract (C<engine_name>, C<backend_version>, C<new>, C<fit>, C<predict>,
C<save>, C<load>, C<CLONE_SKIP>) against C<$class>. Required options: C<X>,
C<y>. Optional: C<X_test>, C<new_opts>, C<tol>, C<ext>.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
