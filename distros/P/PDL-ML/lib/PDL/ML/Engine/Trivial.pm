package PDL::ML::Engine::Trivial;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use PDL::LiteF;
use PDL::Types ();

our $VERSION = '0.009';

sub load {
    my ($class, $path, %opts) = @_;
    my $device = $opts{device} // 'auto';
    if ($device ne 'auto' && $device ne 'cpu') {
        croak "PDL::ML::Engine::Trivial only supports device 'cpu' (requested '$device')";
    }
    my $multi_output = $opts{multi_output} ? 1 : 0;
    my $scale        = $opts{scale}        // 2.0;

    return bless {
        path         => $path,
        device       => 'cpu',
        multi_output => $multi_output,
        scale        => $scale,
    }, $class;
}

sub engine_name       { 'trivial' }
sub backend_version   { $VERSION }
sub available_devices { return ('cpu') }
sub device            { $_[0]->{device} }
sub integer_type      { PDL::indx() }

sub inputs {
    return [
        { name => 'x', dims => [-1], type => PDL::float() },
    ];
}

sub outputs {
    my ($self) = @_;
    my @out = (
        { name => 'y', dims => [-1], type => PDL::float() },
    );
    if ($self->{multi_output}) {
        push @out, { name => 'z', dims => [-1], type => PDL::float() };
    }
    return \@out;
}

sub run {
    my ($self, $in) = @_;
    croak 'run() requires a hashref of named input ndarrays'
        unless ref($in) eq 'HASH';
    croak "Missing required input 'x'" unless exists $in->{x};
    for my $k (keys %{$in}) {
        croak "Unknown input '$k'" unless $k eq 'x';
    }
    my $x = $in->{x};
    croak "Input 'x' must be a PDL ndarray"
        unless ref($x) && eval { $x->isa('PDL') };

    my $y = $x->float * float($self->{scale});
    my %res = (y => $y);
    if ($self->{multi_output}) {
        $res{z} = $x->float + float(1);
    }
    return \%res;
}

sub predict {
    my ($self, $input, $out) = @_;
    my $res = $self->run({ x => $input });
    my $y   = $res->{y};
    if (defined $out) {
        $out .= $y;
        $y = $out;
    }
    if ($self->{multi_output} && wantarray) {
        return ($y, $res->{z});
    }
    return $y;
}

sub CLONE_SKIP { return 1; }

1;
__END__

=head1 NAME

PDL::ML::Engine::Trivial - Pure-PDL reference runner for testing PDL::ML compliance

=head1 SYNOPSIS

    use PDL;
    use PDL::ML;

    # Opt-in only (PDL::ML->load never falls back to 'trivial' automatically)
    my $eng = PDL::ML->load('dummy.trivial', engine => 'trivial');
    my $y   = $eng->predict(float([1, 2, 3]));

=head1 DESCRIPTION

C<PDL::ML::Engine::Trivial> implements the full C<PDL::ML> runner contract
using pure L<PDL> operations with zero external native SDK dependencies. It is
used by L<Test::PDL::ML> and offline test suites to validate runner compliance
and tutorial code paths.

=head1 METHODS

=head2 load

=for ref

Create a trivial engine.

=for usage

    my $eng = PDL::ML::Engine::Trivial->load($path);
    my $eng = PDL::ML::Engine::Trivial->load($path,
        scale => 3, multi_output => 1);

C<$path> is stored but never opened. C<scale> is the factor for the output
C<y>, 2 by default. C<multi_output> adds a second output, C<z>. C<device> can
be C<auto> or C<cpu>; any other device dies.

=head2 engine_name

=for ref

Return the name of the engine, C<trivial>.

=for usage

    my $name = $eng->engine_name;

=head2 backend_version

=for ref

Return the version of this module.

=for usage

    my $version = $eng->backend_version;

=head2 available_devices

=for ref

Return the list of devices, which is only C<cpu>.

=for usage

    my @devices = $eng->available_devices;

=head2 device

=for ref

Return the device in use, always C<cpu>.

=for usage

    my $device = $eng->device;

=head2 integer_type

=for ref

Return the engine's integer type, the L<PDL::Type> C<indx>.

=for usage

    my $type = $eng->integer_type;

=head2 inputs

=for ref

Describe the inputs of the engine.

=for usage

    my $inputs = $eng->inputs;

Returns an arrayref with one hashref, for the input C<x>. It has the keys
C<name>, C<dims> (C<[-1]>), and C<type> (C<float>). L</run> does not enforce
the dimensions or the type.

=head2 outputs

=for ref

Describe the outputs of the engine.

=for usage

    my $outputs = $eng->outputs;

Returns an arrayref of hashrefs like those of L</inputs>: one for C<y>, and one
for C<z> if C<multi_output> is set.

=head2 run

=for ref

Compute the outputs for a hashref of named inputs.

=for usage

    my $out = $eng->run({ x => $x });

Returns a hashref with C<y>, which is C<$x> times C<scale>, and, if
C<multi_output> is set, C<z>, which is C<$x> plus 1. Both are C<float> with the
dimensions of C<$x>. Dies if C<x> is missing or not an ndarray, or if there is
another key.

=head2 predict

=for ref

Compute the output for a single input ndarray.

=for usage

    my $y       = $eng->predict($x);
    my $y       = $eng->predict($x, $out);
    my ($y, $z) = $eng->predict($x);    # with multi_output

Calls L</run> and returns C<y>. Given C<$out>, it assigns C<y> to that ndarray
and returns it. In list context with C<multi_output> set, it returns C<z> too.

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
