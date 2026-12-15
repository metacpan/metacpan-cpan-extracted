package main;

use 5.020;
use strict;
use warnings;

BEGIN {
    if ( !eval { require Test2::V0; 1 } ) {
        require Test::More;
        Test::More::plan( skip_all => 'Test2::V0 is not installed' );
    }
    Test2::V0->import;
}
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                                   qw(read_fixture num same_error_kind);
use Math::RiceMath::EllipticModular           ();
use Math::RiceMath::EllipticModular::Complete qw(ellipk ellipe carlson_rf carlson_rd carlson_rc
    ellipf ellipe_incomplete carlson_rj carlson_rg ellippi ellippi_incomplete);

my $E        = 'Math::RiceMath::EllipticModular::Error';
my $fix      = "$Bin/fixtures";
my $data     = "$Bin/fixtures";
my $PI       = 4 * atan2 1, 1;
my $EPS      = 2**-52;
my $replayed = 0;

my %call = (
    ellipk             => sub { ellipk( $_[0] ) },
    ellipe             => sub { ellipe( $_[0] ) },
    carlson_rf         => sub { carlson_rf( @_[ 0 .. 2 ] ) },
    carlson_rd         => sub { carlson_rd( @_[ 0 .. 2 ] ) },
    carlson_rc         => sub { carlson_rc( @_[ 0, 1 ] ) },
    ellipf             => sub { ellipf( @_[ 0, 1 ] ) },
    ellipe_incomplete  => sub { ellipe_incomplete( @_[ 0, 1 ] ) },
    carlson_rj         => sub { carlson_rj( @_[ 0 .. 3 ] ) },
    carlson_rg         => sub { carlson_rg( @_[ 0 .. 2 ] ) },
    ellippi            => sub { ellippi( @_[ 0, 1 ] ) },
    ellippi_incomplete => sub { ellippi_incomplete( @_[ 0 .. 2 ] ) },
);

# Runs one row; $status is 'ok' or an error field; gives a failure text or undef.
sub run_row {
    my ( $name, $args, $status, $want, $bound ) = @_;
    my $got = eval { $call{$name}->( @{$args} ) };
    my $err = $@;
    if ( $status ne 'ok' ) {
        my $kind = $status eq 'NoValue' ? 'NoValue' : "InvalidInput:$status";
        $kind = $status if $status =~ /:/x || $status =~ /\A(?:NoValue|InvalidInput)/x;
        return ( ref $err && same_error_kind( $kind, $err ) ) ? undef : "$name(@{$args}): $err";
    }
    return "$name(@{$args}): $err" if $err ne q{};
    return Fixture::within( abs( $got - $want ), $bound )
        ? undef
        : "$name(@{$args}): $got != $want";
}

# Given the value rows of ellipk and ellipe, when replayed, then each is within k * eps * scale.
my @fail;
for my $r ( @{ read_fixture("$fix/values.tsv") } ) {
    next if $r->{function} !~ /\Aellip[ke]\z/x;
    my $status = $r->{error} eq q{-} ? 'ok' : $r->{error};
    my $f      = run_row(
        $r->{function}, [ num( $r->{a} ) ],
        $status,
        $status eq 'ok' ? num( $r->{o} ) : 0,
        $r->{k} eq q{-} ? 0 : $r->{k} * $EPS * ( $r->{scale} eq q{-} ? 1 : num( $r->{scale} ) )
    );
    push @fail, $f if defined $f;
    $replayed++;
}
is \@fail, [], 'values.tsv ellipk and ellipe rows';

# Given the incomplete file, when replayed, then each row is within k * eps * scale.
@fail = ();
for my $r ( @{ read_fixture_plain("$data/incomplete.tsv") } ) {
    my @f = @{$r};
    my $x = run_row(
        $f[0], [ map { num($_) } @f[ 1 .. 3 ] ],
        $f[4],
        $f[4] eq 'ok' ? num( $f[5] )                : 0,
        $f[4] eq 'ok' ? $f[7] * $EPS * num( $f[6] ) : 0
    );
    push @fail, $x if defined $x;
    $replayed++;
}
is \@fail, [], 'incomplete.tsv rows';

# Given the third-kind file, when replayed, then each row is within k * eps * scale.
@fail = ();
for my $r ( @{ read_fixture_plain("$data/third_kind.tsv") } ) {
    my @f = @{$r};
    my $x = run_row(
        $f[0], [ map { num($_) } @f[ 1 .. 4 ] ],
        $f[5],
        $f[5] eq 'ok' ? num( $f[6] )                : 0,
        $f[5] eq 'ok' ? $f[8] * $EPS * num( $f[7] ) : 0
    );
    push @fail, $x if defined $x;
    $replayed++;
}
is \@fail, [], 'third_kind.tsv rows';
note "replayed $replayed rows";

sub read_fixture_plain {
    my ($path) = @_;
    open my $fh, '<', $path or die "$path: $!\n";
    my @lines = <$fh>;
    chomp @lines;
    my @rows = map { [ split /\t/x, $_, -1 ] } grep { !/\A\#/x && /\S/x } @lines;
    close $fh;
    return \@rows;
}

# Given the Rust unit test edge inputs, when run, then the values and error classes agree.
sub throws {
    my ( $code, $kind, $name ) = @_;
    my $err = eval { $code->(); 1 } ? undef : $@;
    return ref $err && $err->isa("${E}::$kind") && ( !defined $name || $err->name eq $name );
}

ok abs( ellipk(0) - $PI / 2 ) <= 2 * $EPS, 'ellipk(0) = pi/2';
is ellipe(1), 1, 'ellipe(1) = 1';
ok throws( sub { ellipk(1.5) }, 'InvalidInput', 'm' ),                 'ellipk above 1';
ok throws( sub { ellipk(1) }, 'NoValue' ),                             'ellipk(1) has no value';
ok throws( sub { ellipe( 9**9**9 - 9**9**9 ) }, 'InvalidInput', 'm' ), 'ellipe NaN';
is carlson_rf( 1, 1, 1 ), 1, 'carlson_rf(1,1,1)';
ok throws( sub { carlson_rf( 0, 0, 1 ) }, 'InvalidInput', 'x' ), 'carlson_rf two zeros';
is carlson_rd( 1, 1, 1 ), 1, 'carlson_rd(1,1,1)';
ok throws( sub { carlson_rd( 1, 1, 0 ) }, 'InvalidInput', 'z' ), 'carlson_rd z zero';
is carlson_rc( 1,  1 ), 1, 'carlson_rc(1,1)';
is carlson_rc( 0, -1 ), 0, 'carlson_rc principal value at x = 0';
ok throws( sub { carlson_rc( 1, 0 ) }, 'InvalidInput', 'y' ), 'carlson_rc y zero';
is ellipf( 0.5, 0 ), 0.5, 'ellipf(phi, 0) = phi';
ok throws( sub { ellipf( $PI, 1 ) }, 'NoValue' ), 'ellipf crosses the singularity at m = 1';
is ellipe_incomplete( 0.5, 0 ), 0.5, 'ellipe_incomplete(phi, 0) = phi';
ok abs( carlson_rj( 1, 1, 1, 1 ) - 1 ) <= 16 * $EPS,                'carlson_rj(1,1,1,1)';
ok throws( sub { carlson_rj( 1, 1, 1, 0 ) }, 'InvalidInput', 'p' ), 'carlson_rj p zero';
ok abs( carlson_rg( 1, 1, 1 ) - 1 ) <= 16 * $EPS,                   'carlson_rg(1,1,1)';
is carlson_rg( 0, 0, 4 ), 1, 'carlson_rg with two zeros';
ok ellippi( 0.5, 0.5 ) > 2,                                  'ellippi(0.5, 0.5)';
ok throws( sub { ellippi( 0.5, 1 ) }, 'InvalidInput', 'm' ), 'ellippi at m = 1';
ok ellippi_incomplete( 0.5, 0.2, 0.5 ) > 0.2,                'ellippi_incomplete(0.5, 0.2, 0.5)';
ok throws( sub { ellippi_incomplete( 0.5, $PI, 1 ) }, 'NoValue' ), 'ellippi_incomplete at m = 1';

done_testing;

1;
