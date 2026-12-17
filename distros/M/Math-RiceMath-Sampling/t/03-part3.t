package main;

use 5.020;
use strict;
use warnings;
use autodie qw(open close);
use FindBin qw($Bin);

BEGIN {
    for my $module ( [ 'Test2::V0', 'Test2::V0' ], [ 'FFI::Platypus', 'FFI::Platypus::Buffer' ] ) {
        next if eval { require "$_.pm" =~ s{::}{/}grmsx for @{$module}; 1 };    ## no critic (Modules::RequireBarewordIncludes) -- loads test dependencies by name
        print "1..0 # SKIP $module->[0] is not installed\n";
        exit 0;
    }
    Test2::V0->import;
    plan( skip_all => 'repository checkout required and RICEMATH_SAMPLING_RESULTS unset' )
        if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_SAMPLING_RESULTS};
    require Math::RiceMath::Sampling;
}

my @NAMES = qw(gamma beta chi_squared student_t dirichlet fisher_f poisson binomial bernoulli
    bernoulli_ratio geometric hypergeometric multinomial stratified latin_hypercube
    latin_hypercube_centered latin_hypercube_centred jittered_grid choose_sorted reservoir_offer reservoir_skip_start
    reservoir_skip_next weighted_reservoir_offer);

# Given the part 3 API, when loaded, then all functions and precision twins exist.
for my $name (@NAMES) {
    can_ok( 'Math::RiceMath::Sampling', [ $name, "${name}_f32" ] );
}

# Expected bits come from one run of the Rust core via its fixture_results example.
# f32 outputs are widened in that stream; compare after pack 'f'. No expected value is typed here.
sub word_of  { return unpack 'Q>', pack 'H16', $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- decode full-width words without hex portability warnings
sub float_of { return unpack 'd',  pack 'Q',   $_[0] }    ## no critic (Subroutines::RequireArgUnpacking) -- single-value decoding helper
my %WANTED = map { $_ => 1 } @NAMES;
my %SHARED = map { $_ => 1 } qw(bernoulli_ratio hypergeometric choose_sorted reservoir_offer);

sub parameters {
    my ( $name, $raw ) = @_;
    my @r     = @{$raw};
    my $float = sub { return float_of( shift @r ) };
    my $size  = sub { return int $float->() };
    my $list  = sub {
        my ($integer) = @_;
        my $n = $size->();
        return [ map { $integer ? shift @r : $float->() } 1 .. $n ];
    };
    my ( @p, @outputs, @integer );
    my %decode = (
        dirichlet => sub {
            my $alpha = $list->(0);
            my $out   = [ (0) x @{$alpha} ];
            @p       = ( $alpha, $out );
            @outputs = ($out);
        },
        multinomial => sub {
            my $n   = shift @r;
            my $w   = $list->(0);
            my $out = [ (0) x $size->() ];
            @p       = ( $n, $w, $out );
            @outputs = ($out);
            @integer = (1) x @{$out};
        },
        latin_hypercube => sub {
            my $n    = $size->();
            my $out  = [ (0) x $size->() ];
            my $perm = [ (0) x $n ];
            @p       = ( $n, $out, $perm );
            @outputs = ($out);
        },
        jittered_grid => sub {
            my ( $k, $d ) = ( $size->(), $size->() );
            my $out = [ (0) x ( $k**$d * $d ) ];
            @p       = ( $k, $d, $out );
            @outputs = ($out);
        },
        stratified => sub {
            my $out = [ (0) x $size->() ];
            @p       = ($out);
            @outputs = ($out);
        },
        choose_sorted => sub {
            my $n   = shift @r;
            my $out = [ (0) x $size->() ];
            @p       = ( $n, $out );
            @outputs = ($out);
            @integer = (1) x @{$out};
        },
        reservoir_offer => sub {
            my $items = $list->(1);
            my ( $seen, $item ) = ( shift @r, shift @r );
            @p       = ( $items, \$seen, $item );
            @outputs = ( $items, \$seen );
            @integer = (1) x ( @{$items} + 1 );
        },
        weighted_reservoir_offer => sub {
            my $items  = $list->(1);
            my $keys   = $list->(0);
            my $len    = $size->();
            my $item   = shift @r;
            my $weight = $float->();
            @p       = ( $items, $keys, \$len, $item, $weight );
            @outputs = ( $items, $keys, \$len );
            @integer = ( (1) x @{$items}, (0) x @{$keys}, 2 );
        },
        reservoir_skip_next => sub {
            my $k = shift @r;
            my $w = $float->();
            @p       = ( $k, \$w );
            @outputs = ( \$w );
            @integer = ( 0, 1, 1 );
        },
    );
    $decode{latin_hypercube_centered} = $decode{latin_hypercube};
    $decode{latin_hypercube_centred}  = $decode{latin_hypercube};
    if ( $decode{$name} ) { $decode{$name}->() }
    else {
        my $count
            = $name =~ /\A(?:gamma|beta|fisher_f|binomial|bernoulli_ratio)\z/msx ? 2
            : $name eq 'hypergeometric'                                          ? 3
            :                                                                      1;
        for my $i ( 0 .. $count - 1 ) {
            my $int
                = $SHARED{$name}
                || $name eq 'reservoir_skip_start'
                || ( $name eq 'binomial' && $i == 0 );
            push @p, $int ? shift @r : $float->();
        }
        @integer = (1) if $name =~ /\A(?:poisson|binomial|geometric|hypergeometric)\z/msx;
    }
    push @p, \@r;
    return ( \@p, \@outputs, \@integer );
}

# Given two distinct valid inputs per function and precision, when called, then every output
# agrees with the Rust core, including mutated scalar references and reservoir keys.
sub check_case {
    my ( $ty, $name, $args, $expected, $case_number ) = @_;
    my $key = "$ty $name";
    my @raw = $args eq q{-} ? () : map { word_of($_) } split /,/msx, $args;
    my ( $p, $outputs, $integer ) = parameters( $name, \@raw );
    my $sub = Math::RiceMath::Sampling->can( $name . ( $ty eq 'f32' ? '_f32' : q{} ) );
    return if !$sub;
    my @result = $sub->( @{$p} );
    if ( $name =~ /\Alatin_hypercube/msx ) {
        is( [ sort { $a <=> $b } @{ $p->[2] } ], [ 0 .. $p->[0] - 1 ], "$key perm is updated" );
    }
    my @actual = map { ref $_ eq 'ARRAY' ? @{$_} : ${$_} } @{$outputs};
    push @actual, grep {defined} @result if !@actual || $name eq 'reservoir_skip_next';
    my @bits   = $expected eq q{-} ? () : map { word_of($_) } split /,/msx, $expected;
    my $format = $ty eq 'f32' ? 'f' : 'd';
    my @want   = map { $integer->[$_] && $integer->[$_] == 1 ? $bits[$_] : float_of( $bits[$_] ) }
        0 .. $#bits;
    my @got = map { $integer->[$_] ? $actual[$_] : unpack 'H*', pack $format, $actual[$_] }
        0 .. $#actual;
    @want
        = map { $integer->[$_] ? $want[$_] : unpack 'H*', pack $format, $want[$_] } 0 .. $#want;
    is( \@got, \@want, "$key Rust output $case_number" );
    return;
}

sub replay {
    my ( %counts, %seen );
    my $path = $ENV{RICEMATH_SAMPLING_RESULTS} // "$Bin/../../target/perl/fixture_results.tsv";
    open my $source, '<', $path;    ## no critic (InputOutput::RequireBriefOpen) -- stream is consumed below
    while ( my $line = <$source> ) {
        my ( $tag, $precision, $name, undef, $args, $expected, $status ) = split q{ }, $line;
        next if $tag ne 'R' || !$WANTED{$name} || $status ne '0';
        for my $ty ( $precision, $SHARED{$name} ? 'f32' : () ) {
            my $key = "$ty $name";
            next if ( $counts{$key} // 0 ) >= 2 || $seen{"$key $args"}++;
            $counts{$key}++;
            check_case( $ty, $name, $args, $expected, $counts{$key} );

      # Given centered fixtures, when the deprecated alias runs, then both precisions preserve bits.
            if ( $name eq 'latin_hypercube_centered' ) {
                check_case( $ty, 'latin_hypercube_centred', $args, $expected, $counts{$key} );
                $counts{"$ty latin_hypercube_centred"}++;
            }
        }
    }
    close $source;
    for my $name (@NAMES) {
        is( $counts{"$_ $name"}, 2, "two distinct Rust cases: $_ $name" ) for qw(f64 f32);
    }

    return;
}
replay();

# Given invalid inputs in each module, when called, then the class and all C detail fields agree.
for my $suffix ( q{}, '_f32' ) {
    for my $case (
        [ 'latin_hypercube_centered', [ 0, [], [], [] ], 'n',  'must be in 1..2^32',           0 ],
        [ 'latin_hypercube_centred',  [ 0, [], [], [] ], 'n',  'must be in 1..2^32',           0 ],
        [ 'gamma',                    [ -1, 1, [] ],  'shape', 'must be finite and positive',  0 ],
        [ 'bernoulli',                [ -1, [] ],     'p',     'must be finite and in [0, 1]', 0 ],
        [ 'stratified',               [ [], [] ],     'out',   'length must be in 1..2^32',    0 ],
        [ 'choose_sorted',            [ 0, [0], [] ], 'out',   'length must not exceed n',     1 ],
        [   'weighted_reservoir_offer', [ [], [], \( my $len = 0 ), 1, 1, [] ],
            'items', 'must not be empty', 0
        ]
        )
    {
        my ( $name, $p, $field, $reason, $position ) = @{$case};
        my $sub = Math::RiceMath::Sampling->can("$name$suffix");
        next if !$sub;
        my $draws = 0;
        $p->[-1] = sub { ++$draws; return 0 };
        my $caught = dies { $sub->( @{$p} ) };
        is( $draws, 0, "$name$suffix validates before drawing" );
        isa_ok( $caught, ['Math::RiceMath::Sampling::Error::InvalidInput'] );
        is( [ @{$caught}{qw(status kind kind_name field reason position)} ],
            [ 1 + 256 * ( $position + 1 ), 1, 'invalid_input', $field, $reason, $position ],
            "$name$suffix C details"
        );
        is( [ @{$caught}{qw(expected found index expected_value found_value)} ],
            [ (undef) x 5 ],
            "$name$suffix unset numerical detail fields"
        );
    }
}

# Given the export list, when the POD is read, then every exported name is documented.
my $text = do { local ( @ARGV, $/ ) = "$Bin/../lib/Math/RiceMath/Sampling.pm"; <> };
like( $text, qr/^=item\s[^\n]*\b\Q$_\E\b/msx, "POD for $_" )
    for @Math::RiceMath::Sampling::EXPORT_OK;

# Given the guide and POD, when centered names are documented, then legacy names are deprecated.
like( $text, qr/Deprecated:\s+use\s+C<latin_hypercube_centered>/msx, 'POD deprecation marker' );
my $guide = do { local ( @ARGV, $/ ) = "$Bin/../../docs/perl.md"; <> };
like( $guide, qr/`latin_hypercube_centred`.*deprecated/msx, 'guide identifies deprecated aliases' );

done_testing;

1;
