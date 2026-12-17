package main;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);

use FindBin qw($Bin);

BEGIN {
    for my $module ( [ 'Test2::V0', 'Test2::V0' ], [ 'FFI::Platypus', 'FFI::Platypus::Buffer' ] ) {
        next if eval { require "$_.pm" =~ s{::}{/}grmsx for @{$module}; 1 };    ## no critic (Modules::RequireBarewordIncludes) -- loads a module by a computed name
        print "1..0 # SKIP $module->[0] is not installed\n";
        exit 0;
    }
    Test2::V0->import;
    plan( skip_all => 'repository checkout required and RICEMATH_SAMPLING_RESULTS unset' )
        if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_SAMPLING_RESULTS};
    require Math::RiceMath::Sampling;
}

# Expected bits: one run of the Rust core (wasm example fixture_results), one "R" row per case.
# Floats of f32 rows are f64 bits of the f32 value; compare them after pack 'f'.
sub float_of { return unpack 'd', pack 'Q', hex $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- one-line helper on a single argument
my %NAMES = map { $_ => $Math::RiceMath::Sampling::ARGUMENTS{$_} }
    qw(uniform_open uniform_fine uniform_below shuffle alias_build alias_sample
    alias_weights_from_float alias_build_float exponential weibull gumbel logistic cauchy pareto
    standard_normal normal normal_tail normal_truncated normal_between cholesky_lower
    multivariate_normal unit_sphere unit_ball);
my %BUFFER_OUT = (
    alias_build              => 'threshold alias work',
    alias_weights_from_float => 'scaled',
    shuffle                  => 'items',
    alias_build_float        => 'scaled threshold alias work',
    cholesky_lower           => 'lower',
    multivariate_normal      => 'out',
    unit_sphere              => 'out',
    unit_ball                => 'out'
);
my %SPLIT = map { $_ => 1 } qw(alias_sample multivariate_normal cholesky_lower shuffle);
my %BOTH  = map { $_ => 1 } qw(uniform_below shuffle alias_build alias_sample);

sub cases {
    my ( %counts, %seen, @rows );
    my $path = $ENV{RICEMATH_SAMPLING_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
    open my $source, '<', $path;    ## no critic (InputOutput::RequireBriefOpen) -- the loop below reads the handle
    while ( my $line = <$source> ) {
        my @f = split q{ }, $line;
        next if !@f || $f[0] ne 'R';
        my ( undef, $precision, $name, undef, $arguments, $expected, $status ) = @f;
        my $key = "$precision $name";
        next
            if !$NAMES{$name}
            || $status ne '0'
            || ( $counts{$key} // 0 ) >= 2
            || $seen{"$key $arguments"}++;
        $counts{$key}++;
        push @rows, [ $precision, $name, $arguments, $expected ];
        push @rows, [ 'f32', $name, $arguments, $expected ] if $BOTH{$name};
    }
    close $source;
    is( scalar keys %counts, 2 * keys(%NAMES) - 4,
        'two Rust rows for each function and precision' );
    return @rows;
}

sub parameters {
    my ( $name, $raw, $values ) = @_;
    my %params;
    my $cursor = 0;
    my $build  = $name =~ /\Aalias_(?:build|build_float|weights_from_float)\z/msx;
    for my $param ( split q{ }, $NAMES{$name} ) {
        if    ( $param eq 'rng' ) { $params{$param} = [ @{$raw}[ $cursor .. $#{$raw} ] ] }    ## no critic (ControlStructures::ProhibitCascadingIfElse) -- one branch per parameter kind
        elsif ($build) {
            $params{$param}
                = $param eq 'weights'
                ? [ @{ $name eq 'alias_build' ? $raw : $values } ]
                : [ (0) x @{$values} ];
        }
        elsif ( $param eq 'lower' && $name eq 'cholesky_lower' ) {
            $params{$param} = [ (0) x $params{n}**2 ];
        }
        elsif ( $param eq 'out' ) { $params{$param} = [ (0) x int $values->[ $cursor++ ] ] }
        elsif ($SPLIT{$name}
            && $param =~ /\A(?:threshold|alias|covariance|mean|lower|items)\z/msx )
        {
            my $count   = int $values->[ $cursor++ ];
            my $integer = $name eq 'shuffle' || $param eq 'threshold';
            $params{$param} = [ @{ $integer ? $raw : $values }[ $cursor .. $cursor + $count - 1 ] ];
            $params{$param} = [ map {int} @{ $params{$param} } ] if $param eq 'alias';
            $cursor += $count;
        }
        else {
            my $word  = $param =~ /\A(?:bits|total)\z/msx || $name eq 'uniform_below';
            my $value = ( $word ? $raw : $values )->[ $cursor++ ];
            $params{$param} = $param eq 'n' ? int $value : $value;
        }
    }
    return \%params;
}

sub same_bits {    ## no critic (Subroutines::ProhibitManyArgs) -- test helper, named list from the caller
    my ( $precision, $name, $params, $index, $actual, $bits ) = @_;
    my $count = @{ $params->{weights} // [] };
    my $exact = ( $name =~ /\A(?:shuffle|uniform_below)\z/msx )
        || ( $name =~ /\Aalias_build(?:_float)?\z/msx
        && $index <= $count * ( $name eq 'alias_build_float' ? 2 : 1 ) )
        || ( $name eq 'alias_weights_from_float' && $index > 0 );
    return $actual == $bits if $exact;
    my $format = $precision eq 'f32' ? 'f' : 'd';
    return pack( $format, $actual ) eq pack( $format, float_of( sprintf '%016x', $bits ) );
}

# Given the C library and the Rust rows, when each function runs, then it gives the Rust bits.
for my $case ( cases() ) {
    my ( $precision, $name, $arguments, $expected ) = @{$case};
    my @raw    = $arguments eq q{-} ? () : map {hex} split /,/msx, $arguments;
    my @values = $arguments eq q{-} ? () : map { float_of($_) } split /,/msx, $arguments;
    my $params = parameters( $name, \@raw, \@values );
    my $function
        = \&{ 'Math::RiceMath::Sampling::' . $name . ( $precision eq 'f32' ? '_f32' : q{} ) };
    my $result  = $function->( @{$params}{ split q{ }, $NAMES{$name} } );
    my @outputs = (
        defined $result ? $result : (),
        map { @{ $params->{$_} } } split q{ },
        $BUFFER_OUT{$name} // q{}
    );
    my @bits = $expected eq q{-} ? () : map {hex} split /,/msx, $expected;
    is( scalar @outputs, scalar @bits, "$precision $name: output count ($arguments)" );
    my @bad = grep { !same_bits( $precision, $name, $params, $_, $outputs[$_], $bits[$_] ) }
        0 .. $#bits;
    is( \@bad, [], "$precision $name: every output has the Rust bits ($arguments)" );
}

# Given invalid input in each module, when called, then the class and the C detail fields come out.
for my $suffix ( q{}, '_f32' ) {
    my $nan = 9**9**9 / 9**9**9;
    for my $error (
        [ 'uniform_below', [ 0, [] ],          'n' ],
        [ 'exponential',   [ -1, [] ],         'rate' ],
        [ 'normal',        [ $nan, 1, [] ],    'mean' ],
        [ 'alias_build',   [ [], [], [], [] ], 'weights' ]
        )
    {
        my ( $name, $args, $field ) = @{$error};
        my $caught
            = dies { no strict 'refs'; &{"Math::RiceMath::Sampling::$name$suffix"}( @{$args} ) };  ## no critic (TestingAndDebugging::ProhibitNoStrict) -- calls by name
        isa_ok(
            $caught,
            ['Math::RiceMath::Sampling::Error::InvalidInput'],
            "$name$suffix throws InvalidInput"
        );
        is( [ @{$caught}{qw(status kind kind_name field position)} ],
            [ 257, 1, 'invalid_input', $field, 0 ],
            "$name$suffix detail"
        );
        like( "$caught", qr/invalid_input/msx, "$name$suffix stringifies to the message" );
    }
}
like(
    dies {
        Math::RiceMath::Sampling::uniform_fine( sub { die "boom\n" } )
    },
    qr/\Aboom/msx,
    'source error is rethrown'
);

# Given the exports, when the POD is read, then every name has an item.
my $text = do { local ( @ARGV, $/ ) = "$Bin/../lib/Math/RiceMath/Sampling.pm"; <> };
is( scalar @Math::RiceMath::Sampling::EXPORT_OK,
    2 * keys %Math::RiceMath::Sampling::ARGUMENTS,
    'EXPORT_OK has every function and twin'
);
like( $text, qr/^=item\s[^\n]*\b\Q$_\E\b/msx, "POD item for $_" ) for keys %NAMES;

done_testing;

1;
