package main;
use 5.020;
use strict;
use warnings;
use Carp                   qw(croak);
use English                qw(-no_match_vars $INPUT_RECORD_SEPARATOR);
use Math::RiceMath::Verify ();
use Test2::V0;
my $library = eval { Math::RiceMath::Verify::FFI::library_path() };

if ( !defined $library ) {
    my $error = $@;
    croak $error if !ref $error || !$error->isa('Math::RiceMath::Verify::Error::LibraryNotFound');
    skip_all("native library is not installed: $error");
}

# Expected values were checked by one native Rust core run for these inputs (2026-12-06).
my $eps64 = 2**-52;
my $eps32 = 2**-23;

sub same_bits {
    my ( $got, $want, $template, $name ) = @_;
    return is( unpack( q{H*}, pack $template, $got ), unpack( q{H*}, pack $template, $want ),
        $name );
}

sub invoke {
    my ( $name, @args ) = @_;
    no strict 'refs';    ## no critic (TestingAndDebugging::ProhibitNoStrict) -- looks up a public sub by name
    return &{ 'Math::RiceMath::Verify::' . $name }(@args);
}

my $inf = 9**9**9;
for my $suffix ( q{}, q{_f32} ) {
    my $t = $suffix ? q{f} : q{d};
    same_bits( invoke( "abs_error$suffix", 1, 1.25 ), 0.25, $t, "abs_error$suffix 1 1.25" );
    same_bits( invoke( "abs_error$suffix", 2, 1 ),    1,    $t, "abs_error$suffix 2 1" );
    same_bits( invoke( "rel_error$suffix", 1, 1.25 ), 0.25, $t, "rel_error$suffix 1 1.25" );
    same_bits( invoke( "rel_error$suffix", 1, 1 ),    0,    $t, "rel_error$suffix 1 1" );
    is( invoke( "class_match$suffix", 1, 1 ),    1, "class_match$suffix 1 1" );
    is( invoke( "class_match$suffix", 1, $inf ), 0, "class_match$suffix 1 inf" );
    is( invoke( "class$suffix", 1 ),             7, "class$suffix positive normal" );
    is( invoke( "class$suffix", $inf ),          8, "class$suffix positive infinity" );
}

for my $suffix ( q{}, q{_f32} ) {
    my ( $t, $eps ) = $suffix ? ( q{f}, $eps32 ) : ( q{d}, $eps64 );
    is( invoke( "ulp_distance$suffix", 1, 1 ),        0, "ulp_distance$suffix 1 1" );
    is( invoke( "ulp_distance$suffix", 1, 1 + $eps ), 1, "ulp_distance$suffix 1 1+eps" );
    same_bits( invoke( "ulp_size$suffix", 1 ), $eps,     $t, "ulp_size$suffix 1" );
    same_bits( invoke( "ulp_size$suffix", 2 ), 2 * $eps, $t, "ulp_size$suffix 2" );
    my $parse = $suffix ? q{parse_f32} : q{parse_f64};
    same_bits( invoke( $parse, q{2.5} ),     2.5,   $t, "$parse 2.5" );
    same_bits( invoke( $parse, q{-0.125} ), -0.125, $t, "$parse -0.125" );
}

for my $suffix ( q{}, q{_f32} ) {
    my $eps = $suffix ? $eps32 : $eps64;
    same_bits( invoke( "ulp_error$suffix", 1, 1 ),        0, q{d}, "ulp_error$suffix 1 1" );
    same_bits( invoke( "ulp_error$suffix", 1, 1 + $eps ), 1, q{d}, "ulp_error$suffix 1 1+eps" );
    same_bits( invoke( "signed_ulp_error$suffix", 1, 1 ), 0, q{d}, "signed_ulp_error$suffix 1 1" );
    same_bits( invoke( "signed_ulp_error$suffix", 1, 1 + $eps ),
        1, q{d}, "signed_ulp_error$suffix positive" );
    is( invoke( "max_ulp_error$suffix", [ 1, 2 ], [ 1, 2 ] ),
        { value => 0, index => 0 },
        "max_ulp_error$suffix of equal arrays"
    );
    is( invoke( "max_ulp_error$suffix", [ 1, 1 ], [ 1, 1 + $eps ] ),
        { value => 1, index => 1 },
        "max_ulp_error$suffix finds the first maximum"
    );
}

my $failure = dies { Math::RiceMath::Verify::parse_f64(q{2.5x}) };
isa_ok( $failure, ['Math::RiceMath::Verify::Error::InvalidInput'], q{parse error class} );
isa_ok( $failure, ['Math::RiceMath::Verify::Error'],               q{base class} );
is( [ map { $failure->$_ } qw(status kind kind_name position field reason expected) ],
    [ 257, 1, q{invalid_input}, 1, q{text}, q{invalid f64 text}, undef ],
    q{fields of the C detail}
);
like( "$failure", qr/invalid[ ]f64[ ]text/msx, q{stringifies to the message} );
$failure = dies { Math::RiceMath::Verify::max_ulp_error( [1], [ 1, 2 ] ) };
isa_ok( $failure, ['Math::RiceMath::Verify::Error::InvalidInput'], q{length mismatch class} );
$failure = dies { Math::RiceMath::Verify::Error::LibraryNotFound->throw( reason => q{missing} ) };
isa_ok( $failure, ['Math::RiceMath::Verify::Error::LibraryNotFound'], q{library class} );

for my $case (
    [ rel_error => [ 0, 1 ],    257, q{expected} ],
    [ ulp_size  => [$inf],      257, q{x} ],
    [ ulp_error => [ $inf, 1 ], 257, q{oracle} ],
    )
{
    my ( $name, $args, $status, $field ) = @{$case};
    my $error = dies { invoke( $name, @{$args} ) };
    isa_ok( $error, ['Math::RiceMath::Verify::Error::InvalidInput'], "$name error class" );
    is( [ $error->status, $error->field ], [ $status, $field ], "$name detail" );
    ok( length $error->reason, "$name reason" );
}

my $source = $INC{'Math/RiceMath/Verify.pm'};
open my $input, q{<}, $source or croak "Cannot open $source: $!";
my $text = do { local $INPUT_RECORD_SEPARATOR = undef; <$input> };
close $input or croak "Cannot close $source: $!";
my @exports = @Math::RiceMath::Verify::EXPORT_OK;
is( scalar @exports, 52, q{fifty-two names are exported} );
for my $name (@exports) {
    like( $text, qr/^=item[ ].*\b\Q$name\E\(/msx, "POD for $name" );
}
like( $text, qr/^=head1[ ]ERRORS/msx, q{POD has ERRORS} );
done_testing();
1;
