package PDL::ML::Engine::Trivial;

use 5.010;
use strict;
use warnings;
use Carp qw(croak);
use PDL::LiteF;
use PDL::Types ();

our $VERSION = '0.006';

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

=head1 AUTHOR

C.J. Collier E<lt>cjac@google.comE<gt>

=head1 COPYRIGHT AND LICENSE

Copyright (c) 2026 Google LLC and contributors.

This library is free software; you can redistribute it and/or modify it under
the same terms as Perl itself.

=cut
