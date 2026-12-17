package main;
use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use English                qw(-no_match_vars $INPUT_RECORD_SEPARATOR);
use File::Temp             qw(tempfile);
use Math::RiceMath::Verify ();
use Test2::V0;
my $library = eval { Math::RiceMath::Verify::FFI::library_path() };

if ( !defined $library ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Verify::Error::LibraryNotFound');
    skip_all("native library is not installed: $error");
}

sub invoke {
    my ( $name, @args ) = @_;
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- exercises public functions by name
    return &{ 'Math::RiceMath::Verify::' . $name }(@args);
}

sub bits {
    my ( $got, $want, $t, $name ) = @_;
    return is( pack( $t, $got ), pack( $t, $want ), $name );
}

# Given valid inputs, when both C precisions run, then they match a native Rust core run.
# Numeric expectations and writer text checked by one Rust core run on 2026-12-06.
my $empty_report
    = "## sample\n\n| measure | value |\n|---|---|\n| cases | 0 |\n| tier 1: 0 ULP | 0 |\n| tier 2: 1 ULP | 0 |\n| tier 3: 2 ULP | 0 |\n| failed | 0 |\n| class mismatch | 0 |\n| no verdict | 0 |\n| largest ULP distance | - |\n| largest absolute error | - |\n\n| input bin | e0 | e1 | e2 | e3 | e4 | e5 | e6 | e7 |\n|---|---|---|---|---|---|---|---|---|\n| 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |\n| 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |\n| 2 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |\n| 3 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |\n\noutside the input range: under 0, over 0, NaN 0\n";
my $tier = { kind => 1, ulps => 0 };

sub valid_inputs {
    for my $suffix ( q{}, '_f32' ) {
        my $t = $suffix ? 'f' : 'd';
        for my $scale ( 1, 2 ) {
            my ( $a, $b ) = ( [ 3, 4 ], [ 3 * $scale, 4 * $scale ] );
            bits( invoke( "l2_norm$suffix", $b ), 5 * $scale, $t, "l2 $suffix $scale" );
            bits( invoke( "l1_norm$suffix", $b ), 7 * $scale, $t, "l1 $suffix $scale" );
            for my $name (qw(rel_l2_error rel_max_error rel_l1_error)) {
                bits( invoke( "$name$suffix", $a, $b ), $scale - 1, $t, "$name $suffix $scale" );
            }
            my $max = invoke( "max_abs_error$suffix", $a, $b );
            bits( $max->{value}, 4 * ( $scale - 1 ), $t, "absolute maximum $suffix $scale" );
            is( $max->{index}, $scale - 1, 'first absolute maximum index' );
            is( invoke( "max_ulp_distance$suffix", $a, $b ),
                { value => ( $scale - 1 ) * ( $suffix ? 8388608 : 4503599627370496 ), index => 0 },
                'distance'
            );
            bits( invoke( "min_abs$suffix", 3, 3 * $scale ), 3 * ( $scale - 1 ), $t, 'min abs' );
            bits( invoke( "min_rel$suffix", 3, 3 * $scale ), $scale - 1, $t, 'minimum relative' );
            is( invoke( "check$suffix", $tier, 3, 3 * $scale ), 2 - $scale, 'tolerance verdict' );
            is( invoke( "first_passing$suffix", [$tier], 3, 3 * $scale ),
                $scale == 1 ? 0 : undef, 'tier' );
            my $fit
                = invoke( "growth_fit$suffix", [ 1, 2, 4 ],
                $scale == 1 ? [ 2, 4, 8 ] : [ 1, 4, 16 ] );
            bits( $fit->{exponent},  $scale,     $t, 'growth exponent' );
            bits( $fit->{intercept}, 2 - $scale, $t, 'growth intercept' );
        }
        my $bound = { kind => 0, abs => 0.25, rel => 0 };
        is( invoke( "check$suffix",         $bound,            1, 1.25 ), 1, 'AbsRel bound' );
        is( invoke( "first_passing$suffix", [ $tier, $bound ], 1, 1.25 ), 1, 'later tier' );
        for my $text ( "a\tb\n1\t2\n", "# header\nx\n3\n4\n" ) {
            is( invoke( "parse_table$suffix", $text ),
                $text =~ /header/msx
                ? { columns => 1, header => 1, records => 2 }
                : { columns => 2, header => 0, records => 1 },
                'table counts'
            );
        }
        for my $text ( q{}, "a\tb\n1\t2\n", "# header\nx\n3\n4\n", 'x' x 9000 ) {
            my ( $file, $path ) = tempfile( UNLINK => 1 );
            print {$file} $text or croak "Cannot write: $!";
            close $file         or croak "Cannot close: $!";
            is( invoke( "read_file$suffix", $path ), $text, 'file bytes' );
        }
    }
    return;
}
valid_inputs();

# Given writers, when called, then byte counts and callback errors are preserved.
for my $suffix ( q{}, '_f32' ) {
    my $score = {
        tiers => [ map { { kind => 1, ulps => $_ } } 0 .. 2 ],
        axis  => 0,
        lo    => 0,
        hi    => 1,
        cases => []
    };
    for my $populated ( 0, 1 ) {
        $score->{cases}
            = $populated ? [ { index => 7, input => 0.5, expected => 1, got => 1 } ] : [];
        for my $name (qw(write_summary write_markdown)) {
            my $text = q{};
            my @args = ( sub { $text .= $_[0] } );
            push @args, 'sample' if $name eq 'write_markdown';
            push @args, $score;
            my $count = invoke( "$name$suffix", @args );
            is( $count, length($text), "$name$suffix byte count" );
            my $expected = $empty_report;
            if ($populated) {
                $expected =~ s/[|][ ]cases[ ][|][ ]0/| cases | 1/msx;
                $expected =~ s/0[ ]ULP[ ][|][ ]0/0 ULP | 1/msx;
                $expected =~ s/distance[ ][|][ ]-/distance | 0 (case 7)/msx;
                $expected =~ s/error[ ][|][ ]-/error | 0.0 (case 7)/msx;
                $expected =~ s/[|][ ]2[ ][|][ ]0/| 2 | 1/msx;
            }
            if ( $name eq 'write_summary' ) {
                my $zero = $suffix ? '0x00000000' : '0x0000000000000000';
                $expected
                    = $populated
                    ? "cases=1;passed=1,0,0;failed=0;class=0;unscored=0;max_ulps=0@7;max_abs=$zero@7;cells=2:0:1;under=0;over=0;nan=0"
                    : 'cases=0;passed=0,0,0;failed=0;class=0;unscored=0;max_ulps=-;max_abs=-;cells=-;under=0;over=0;nan=0';
            }
            is( $text, $expected, "$name$suffix Rust bytes" );
        }
    }
    my $error = dies {
        invoke( "write_markdown$suffix", sub { croak 'writer failed' }, 'sample', $score )
    };
    isa_ok( $error, ['Math::RiceMath::Verify::Error::Io'], 'report error class' );
    is( [   map { $error->$_ }
                qw(status field reason expected found index expected_value found_value)
        ],
        [ 4, q{}, q{the writer failed}, undef, undef, undef, undef, undef ],
        'report C detail'
    );
}

# Given invalid inputs, when called, then each module preserves C detail fields.
for my $case (
    [ 'parse_table', [''], 'Format', 3, q{}, 'missing column line', 1 ],
    [   'min_rel', [ 0, 1 ],
        'InvalidInput', 257, 'expected', 'is 0 and the tolerance is relative only', undef
    ],
    [   'growth_fit',   [ [1], [1] ],
        'InvalidInput', 257, 'sizes', 'need at least two finite positive sizes', undef
    ],
    [   'rel_l2_error', [ [1], [ 1, 2 ] ],
        'InvalidInput', 769, 'got', 'must have the length of expected', undef
    ],
    )
{
    my ( $name, $args, $class, $status, $field, $reason, $index ) = @{$case};
    for my $suffix ( q{}, '_f32' ) {
        my $error = dies { invoke( "$name$suffix", @{$args} ) };
        isa_ok( $error, ["Math::RiceMath::Verify::Error::$class"], "$name error class" );
        is( [   map { $error->$_ }
                    qw(status field reason index expected found expected_value found_value)
            ],
            [ $status, $field, $reason, $index, undef, undef, undef, undef ],
            "$name C detail"
        );
    }
}
my $source = $INC{'Math/RiceMath/Verify.pm'};
open my $input, '<', $source or croak "Cannot open: $!";
my $pod = do { local $INPUT_RECORD_SEPARATOR = undef; <$input> };
close $input or croak "Cannot close: $!";
for my $name (@Math::RiceMath::Verify::EXPORT_OK) {
    like( $pod, qr/^=item[ ].*\b\Q$name\E\(/msx, "POD for $name" );
}
done_testing();
1;
