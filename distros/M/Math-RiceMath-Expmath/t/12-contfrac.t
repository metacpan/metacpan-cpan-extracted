package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Fixture                 qw(rows parse_number check_value error_matches);
use Math::RiceMath::Expmath qw(cf_terms convergents cf_value);

sub execute {
    my ($row) = @_;
    my @args  = split /,/xms, $row->{args} // q{};
    if ( $row->{function} eq 'cf_terms' ) {
        my @terms = (0) x $args[1];
        my ( $n, $done ) = cf_terms( parse_number( $args[0] ), \@terms );
        return [ $n, $done, @terms[ 0 .. $n - 1 ] ];
    }
    if ( $row->{function} eq 'convergents' ) {
        my ( $np, $nq, @terms ) = @args;
        my @p = (0) x $np;
        my @q = (0) x $nq;
        convergents( \@terms, \@p, \@q );
        return [ @p, @q ];
    }
    return [ cf_value( \@args ) ];
}

# Given generated rows, when replayed, then O, X and error names match Rust.
my $count = 0;
for my $file ( 'cases.tsv', 'cases_f32.tsv' ) {
    my $eps = $file eq 'cases.tsv' ? 2**-52 : 2**-23;
    my %cache;
    for my $row ( @{ rows( File::Spec->catfile( $Bin, 'fixtures', $file ) ) } ) {
        next if $row->{function} !~ /\A(?:cf_terms|convergents|cf_value)\z/xms;
        my $key = "$row->{function}:$row->{case}";
        if ( !exists $cache{$key} ) {
            my $values = eval { execute($row) };
            $cache{$key} = [ $values, $@ ];
        }
        my ( $values, $error ) = @{ $cache{$key} };
        my $ok
            = defined $row->{error}
            ? error_matches( $row->{error}, $error )
            : !$error && check_value( $row, $values->[ $row->{index} ], $eps );
        ok( $ok, "$file $key index $row->{index}" );
        $count++;
    }
}
is( $count, 903, 'every contfrac fixture row replayed' );
is( scalar @{ rows( File::Spec->catfile( $Bin, 'fixtures', 'data', 'farey.tsv' ) ) },
    173, 'alternate fixture columns' );
for my $path ( glob "$Bin/../../tests/data/*.tsv" ) {
    my $rows = rows($path);
    ok( @{$rows} && defined $rows->[0]{function}, "reads alternate fixture $path" );
}
ok( !defined parse_number('-'),                          'dash parses as none' );
ok( !POSIX::isfinite( parse_number('nan') ),             'nan parses' );
ok( parse_number('inf') > 0 && parse_number('-inf') < 0, 'signed infinities parse' );

# Given range edges, when expanded, then the endpoint and signed zero match Rust.
my @terms = (0) x 3;
is( [ cf_terms( 2**-62, \@terms ) ], [ 2, 1 ], 'lower endpoint completes' );
is( [ @terms[ 0, 1 ] ], [ 0, Math::BigInt->bone()->blsft(62)->bstr() ], 'large term stays exact' );
is( [ cf_terms( -0.0, \@terms ) ], [ 1, 1 ],                            'negative zero completes' );

# Given a short output, when convergents runs, then p is the first invalid argument.
my $error = dies { convergents( [1], [], [] ) };
isa_ok( $error, ['Math::RiceMath::Expmath::Error::InvalidInput'] );
is( $error->name,    'p',                                                  'output check order' );
is( "$error",        'invalid input p: must have one entry for each term', 'Rust Display' );
is( $error->kind,    'InvalidInput',                                       'variant kind' );
is( $error->message, "$error",                                             'message accessor' );

# Given repeated terms, when evaluated backwards, then sqrt(2) is approximated.
ok( abs( cf_value( [ 1, (2) x 11 ] ) - sqrt(2) ) < 1e-6, 'value edge from Rust test' );

# Given invalid terms, when evaluated, then the terms error is thrown.
isa_ok( dies { cf_value( [] ) }, ['Math::RiceMath::Expmath::Error::InvalidInput'] );
$error = dies { cf_terms( 2**62, \@terms ) };
isa_ok( $error, ['Math::RiceMath::Expmath::Error::NoValue'] );
is( "$error", 'no value: x is outside the range 2^-62 <= |x| < 2^62', 'NoValue Display' );

# Given overflow, when recurrence fails, then only completed pairs are written.
my $max = Math::BigInt->bone()->blsft(63)->bdec()->bstr();
my @p   = (7) x 2;
my @q   = (7) x 2;
$error = dies { convergents( [ $max, 2 ], \@p, \@q ) };
isa_ok( $error, ['Math::RiceMath::Expmath::Error::NoValue'] );
is( \@p, [ $max, 7 ], 'numerator prefix survives overflow' );
is( \@q, [ 1, 7 ], 'denominator prefix survives overflow' );
is( $error->reason, 'an integer result is outside i64', 'overflow reason' );

# Given oracle bounds, when perturbed, then the reader rejects bad results.
my ($float)
    = grep { $_->{function} eq 'cf_value' && defined $_->{x} }
    @{ rows( File::Spec->catfile( $Bin, 'fixtures', 'cases.tsv' ) ) };
ok( !check_value( $float, parse_number( $float->{o} ) + 1e-12, 2**-52 ), 'bad float rejected' );
ok( !check_value( { o => "$max" }, Math::BigInt->new($max)->bdec()->bstr(), 2**-52 ),
    'integer off by one rejected' );
ok( !check_value( { o => '0.0', scale => '0', k => '0' }, -0.0, 2**-52 ), 'signed zero checked' );
ok( !error_matches(
        'InvalidInput:q',
        Math::RiceMath::Expmath::Error::InvalidInput->new(
            name   => 'p',
            reason => 'test'
        )
    ),
    'wrong argument rejected'
);
done_testing;
1;
