package main;
use strict;
use warnings;
use Carp qw(croak);
use if !$^C, 'Test2::V0';
## no critic (Modules::ProhibitConditionalUseStatements) -- Syntax checks run without optional test dependencies.
use Cwd            qw(abs_path);
use File::Basename qw(dirname);
my $repo    = dirname( dirname( dirname( abs_path(__FILE__) ) ) );
my $fixture = "$repo/tests/fixtures_polynomial/polynomial_roots.tsv";
plan( skip_all => 'repository checkout required for the polynomial fixture' ) if !-f $fixture;
my $loaded = eval { require Math::RiceMath::Roots; 1; };

if ( !$loaded ) {
    my $error = $@;
    croak $error if $ENV{RICEMATH_ROOTS_LIB} || "$error" !~ /LibraryNotFound/x;
    plan( skip_all => 'native library is not installed' );
}
Math::RiceMath::Roots->import(
    qw(quadratic_roots cubic_roots polynomial_roots polynomial_root_errors
        polynomial_roots_work_len)
);
## no critic (ErrorHandling::RequireCheckingReturnValueOfEval, ErrorHandling::RequireCarping, References::ProhibitDoubleSigils) -- Exception tests inspect the saved error directly.
my $eps = 2.220446049250313e-16;

sub read_rows {
    open my $in, '<', $fixture or croak $!;
    my @lines = grep { !/\A\#/x } <$in>;
    close $in or croak $!;
    shift @lines;
    my @rows;
    for my $line (@lines) {
        chomp $line;
        my @f = split /\t/x, $line;
        push @rows,
            {
            id    => $f[0],
            c     => [ split /,/x,                        $f[3] ],
            roots => [ map { [ split /:/x ] } split /;/x, $f[4] ],
            kappa => [ split /;/x,                        $f[5] ],
            mult  => [ split /;/x,                        $f[6] ],
            };
    }
    return @rows;
}

sub tolerance {
    my ( $row, $k ) = @_;
    my $n    = @{ $row->{c} } - 1;
    my $z    = $row->{roots}[$k];
    my $size = sqrt( $z->[0]**2 + $z->[1]**2 );
    return 16 * ( 4 * $n * $eps * $row->{kappa}[$k] )**( 1 / $row->{mult}[$k] ) + 4 * $eps * $size;
}

# Given the fixture row, when roots are computed, then each is within the Rust tolerance.
sub matches {
    my ( $row, $got ) = @_;
    my %used;
    for my $k ( 0 .. $#{ $row->{roots} } ) {
        my $want = $row->{roots}[$k];
        my ( $best, $dist );
        for my $j ( 0 .. $#{$got} ) {
            next if $used{$j};
            my $d = sqrt( ( $got->[$j][0] - $want->[0] )**2 + ( $got->[$j][1] - $want->[1] )**2 );
            ( $best, $dist ) = ( $j, $d ) if !defined $dist || $d < $dist;
        }
        $used{$best} = 1;
        return 0 if $dist > tolerance( $row, $k );
    }
    return 1;
}
for my $row ( read_rows() ) {
    my $c   = $row->{c};
    my $got = polynomial_roots($c);
    ok( matches( $row, $got ), "$row->{id} polynomial_roots" );
    my $bounds = polynomial_root_errors( $c, $got );
    is( scalar @{$bounds}, scalar( @{$c} ) - 1, "$row->{id} bounds count" );
    ok( matches( $row, quadratic_roots( @{$c}[ 2, 1, 0 ] ) ), "$row->{id} quadratic_roots" )
        if @{$c} == 3;
    ok( matches( $row, cubic_roots( @{$c}[ 3, 2, 1, 0 ] ) ), "$row->{id} cubic_roots" )
        if @{$c} == 4;
}
is( polynomial_roots_work_len(4), 15, 'work length' );

# Given invalid input, when called, then an InvalidInput error carries a reason.
eval { quadratic_roots( 0, 1, 1 ); };
isa_ok( $@, ['Math::RiceMath::Roots::Error::InvalidInput'], 'zero leading coefficient' );
ok( length $@->reason, 'reason is set' );
eval { polynomial_roots( [ 1, 'nan' + 0, 1 ] ); };
ok( $@, 'NaN coefficient fails' );
done_testing();
1;
