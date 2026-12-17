package Replay;
use strict;
use warnings;
use Carp         qw(croak);
use Scalar::Util qw(blessed);
use Math::RiceMath::Activity;

# Stable function-number order of the Rust wire; integers are public argument positions.
my @functions = (
    [ 'margules_ln_gamma',                  [] ],
    [ 'margules_gibbs_excess',              [] ],
    [ 'van_laar_ln_gamma',                  [] ],
    [ 'van_laar_gibbs_excess',              [] ],
    [ 'wilson_ln_gamma',                    [] ],
    [ 'wilson_gibbs_excess',                [] ],
    [ 'nrtl_ln_gamma',                      [] ],
    [ 'nrtl_gibbs_excess',                  [] ],
    [ 'uniquac_ln_gamma',                   [] ],
    [ 'uniquac_gibbs_excess',               [] ],
    [ 'regular_ln_gamma',                   [] ],
    [ 'regular_gibbs_excess',               [] ],
    [ 'regular_flory_huggins_ln_gamma',     [] ],
    [ 'regular_flory_huggins_gibbs_excess', [] ],
    [ 'unifac_ln_gamma',                    [] ],
    [ 'unifac_gibbs_excess',                [] ],
    [ 'unifac_dortmund_ln_gamma',           [] ],
    [ 'unifac_dortmund_gibbs_excess',       [] ],
    [ 'unifac_work_len',                    [ 0, 1 ] ],
    [ 'margules_ln_gamma_dx',               [] ],
    [ 'margules_stability',                 [] ],
    [ 'van_laar_ln_gamma_dx',               [] ],
    [ 'van_laar_stability',                 [] ],
    [ 'nrtl_ln_gamma_dn',                   [] ],
    [ 'regular_ln_gamma_dn',                [] ],
    [ 'regular_flory_huggins_ln_gamma_dn',  [] ],
    [ 'uniquac_ln_gamma_dn',                [] ],
    [ 'bubble_pressure',                    [] ],
    [ 'dew_pressure',                       [] ],
);

sub function_count { return scalar @functions }

sub decode {
    my ($text) = @_;
    return [] if $text eq '-';
    return [ map { unpack 'd<', pack 'Q<', unpack 'Q>', pack 'H*', $_ } split /,/xms, $text ];
}

sub bits {
    my ($values) = @_;
    return '-' if !@{$values};
    return join q{,}, map { sprintf '%016x', unpack 'Q<', pack 'd<', $_ } @{$values};
}

sub read_results {
    my $path = $ENV{RICEMATH_ACTIVITY_RESULTS};
    croak 'RICEMATH_ACTIVITY_RESULTS must name the Rust fixture_results.tsv' if !$path;
    open my $fh, '<', $path or croak "$path: $!";
    my @lines = <$fh>;
    close $fh or croak "close $path: $!";
    my ( @rows, $end );
    for my $line (@lines) {
        chomp $line;
        croak 'data after END' if defined $end;
        if ( $line =~ /\AEND[ ]([0-9]+)\z/xms ) { $end = 0 + $1; next }
        my @fields = split /\t/xms, $line, -1;
        croak 'invalid replay row' if @fields != 8 || $fields[0] ne 'R';
        croak 'invalid precision'  if $fields[1] !~ /\Af(?:32|64)\z/xms;
        croak 'invalid function number'
            if $fields[2] !~ /\A[0-9]+\z/xms || $fields[2] >= @functions;
        for my $column ( 4, 5 ) {
            croak 'invalid hex slots'
                if $fields[$column] !~ /\A(?:-|[0-9a-f]{16}(?:,[0-9a-f]{16})*)\z/xms;
        }
        croak 'invalid status' if $fields[6] !~ /\A[0-9]+\z/xms;
        push @rows, \@fields;
    }
    croak 'missing final END count' if !defined $end;
    return ( \@rows, $end );
}

sub take_array {
    my ($values) = @_;
    my $n = shift @{$values};
    croak 'invalid counted array' if !defined $n || $n < 0 || $n != int $n || $n > @{$values};
    return [ splice @{$values}, 0, $n ];
}

sub table {
    my ($values) = @_;
    my $table = { n => int shift @{$values} };
    for my $key (qw(a b e f)) { $table->{$key} = take_array($values) }
    return $table;
}

sub model_arguments {
    my ( $name, $values ) = @_;
    my ( @args, $n, $work );
    if ( $name =~ /\Aunifac/xms ) {
        my $groups = { n => int shift @{$values}, m => int shift @{$values} };
        for my $key (qw(r q main nu)) { $groups->{$key} = take_array($values) }
        $groups->{main} = [ map { int $_ } @{ $groups->{main} } ];
        @args           = ( $groups, table($values) );
        $n              = $groups->{n};
        $work           = $n + 3 * @{ $groups->{r} };
    }
    elsif ( $name =~ /\Aregular/xms ) {
        @args = ( take_array($values), take_array($values) );
        $n    = scalar @{ $args[0] };
    }
    else {
        push @args, take_array($values), take_array($values) if $name =~ /\Auniquac/xms;
        my $table = table($values);
        push @args, $table;
        push @args, take_array($values) if $name =~ /\Anrtl/xms;
        $n    = $table->{n};
        $work = $n * ( $name =~ /\Anrtl/xms ? 2 : 1 ) if $name =~ /ln_gamma/xms;
    }
    push @args, shift @{$values}, $values;
    push @args, [ (0) x $work ] if defined $work;
    my $out;
    if ( $name =~ /ln_gamma/xms ) {
        $out = [ (0) x ( $name =~ /_dn\z/xms ? $n * $n : $n ) ];
        push @args, $out;
    }
    return ( \@args, $out );
}

sub failed_host {
    my ( $x, $out ) = @_;
    @{$out} = ( 'NaN' + 0 ) x @{$out};
    return;
}

sub arguments_for {
    my ( $name, $integers, $values ) = @_;
    if ( $name =~ /\A(?:margules|van_laar|unifac_work_len)/xms ) {
        $values->[$_] = int $values->[$_] for @{$integers};
        return ( $values, undef );
    }
    if ( $name =~ /pressure\z/xms ) {
        my @args = ( take_array($values), take_array($values), \&failed_host );
        croak 'unsupported callback slot' if @{$values} != 1 || $values->[0] != 0;
        my $n = scalar @{ $args[0] };
        push @args, [ (0) x $n ] if $name eq 'dew_pressure';
        my $phase = [ (0) x $n ];
        push @args, $phase;
        return ( \@args, $phase );
    }
    return model_arguments( $name, $values );
}

sub compare_call {
    my ($row) = @_;
    my ( undef, $type, $number, $case, $input, $wanted, $status, $detail ) = @{$row};
    my ( $name, $integers ) = @{ $functions[$number] };
    my ( $args, $out )      = arguments_for( $name, $integers, decode($input) );
    my $call = Math::RiceMath::Activity->can( $name . ( $type eq 'f32' ? '_f32' : q{} ) );
    croak "missing public sub $name $type" if !$call;
    my ( $code, $field, $actual ) = ( 0, '-', '-' );
    my $ok = eval {
        my $result = $call->( @{$args} );
        my $values = ref $result eq 'ARRAY' ? $result : [$result];
        $values = [ @{$values}, @{$out} ] if $name =~ /pressure\z/xms;

        # The wire widens f32 outputs to f64 slots. Keep integer work lengths exact.
        if ( $type eq 'f32' && $name ne 'unifac_work_len' ) {
            my $rounded = [ map { unpack 'f<', pack 'L<', unpack 'L<', pack 'f<', $_ } @{$values} ];
            croak "$name result is not rounded to f32" if bits($rounded) ne bits($values);
        }
        $actual = bits($values);
        croak "$name returned values differ from output buffer"
            if defined $out && $name !~ /pressure\z/xms && bits($out) ne $actual;
        1;
    };
    if ( !$ok ) {
        my $error = $@;
        return "$type $name case $case: unexpected exception $error"
            if !blessed($error) || !$error->isa('Math::RiceMath::Activity::Error');
        $code  = $error->status & 255;
        $field = $error->field || '-';
    }
    return if "$status/$detail/$wanted" eq "$code/$field/$actual";
    return "$type $name case $case: Rust $status/$detail/$wanted; Perl $code/$field/$actual";
}

1;
__END__

=head1 NAME

Replay - decode Rust fixture wire calls for public Perl binding tests

=head1 DESCRIPTION

Reads the required C<RICEMATH_ACTIVITY_RESULTS> file and compares each public
call with its Rust status kind, detail field and widened result bits.

=cut
