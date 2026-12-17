package main;
use 5.020;
use File::Spec;
use strict;
use warnings;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay ();
require Test2::V0;
Test2::V0->import();

plan( skip_all => 'repository checkout required' )
    if !-e File::Spec->catfile( $Bin, '..', '..', '.git' )
    && !defined $ENV{RICEMATH_HT_CONV_RESULTS};

# Given native results, replay every row through the public Perl subs.
local $ENV{RICEMATH_HTCONV_LIB} = $ENV{RICEMATH_HTCONV_LIB};
my ( $rows, $end ) = Replay::read_results();
my ( %seen, %counts, @differences );
for my $row ( @{$rows} ) {
    $seen{ $row->{precision} }{ $row->{name} }++;
    $counts{ $row->{precision} }++;
    my $ok = eval { Replay::compare_call($row); 1 };
    push @differences, "$row->{precision} $row->{name} $row->{id}: $@" if !$ok;
}
note($_) for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note( "Replayed $counts{f64} f64 and $counts{f32} f32 rows; differences: " . scalar @differences );
is( scalar @differences, 0,    'every R line has equal status, bits and detail field' );
is( scalar @{$rows},     $end, 'R count equals END' );
is( $counts{f64},        4026, 'all f64 fixture rows' );
is( $counts{f32},        4026, 'all f32 fixture rows' );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} } ],
        [ sort( Replay::native_names() ) ],
        "$precision covers every native function"
    );
}
is( [ Replay::function_names() ],
    [ sort grep { !/_f32\z/xms } @Math::RiceMath::HtConv::EXPORT_OK ],
    'replay table covers the complete public API'
);
my $extra = Replay::extra_results();
@differences = ();
for my $row ( @{$extra} ) {
    $seen{ $row->{precision} }{ $row->{name} }++;
    $counts{ $row->{precision} }++;
    my $ok = eval { Replay::compare_call($row); 1 };
    push @differences, "$row->{precision} $row->{name} $row->{id}: $@" if !$ok;
}
note($_) for @differences[ 0 .. ( @differences < 10 ? $#differences : 9 ) ];
note( 'Additional rows: ' . scalar @{$extra} . '; differences: ' . scalar @differences );
is( scalar @{$extra},    2380, 'all additional fixture rows' );
is( scalar @differences, 0, 'additional fixtures have equal Rust bits, status and detail field' );
for my $precision (qw(f64 f32)) {
    is( [ sort keys %{ $seen{$precision} } ],
        [ sort( Replay::function_names() ) ],
        "$precision covers every public function"
    );
}
{
    local $ENV{RICEMATH_HT_CONV_RESULTS} = undef;
    delete $ENV{RICEMATH_HT_CONV_RESULTS};
    my $ok = eval { Replay::read_results(); 1 };
    ok( !$ok, 'missing results variable fails' );
    like( $@, qr/RICEMATH_HT_CONV_RESULTS/xms, 'failure names results variable' );
}

# Given mismatched expectations, comparison must fail for each observable field.
my ($success) = grep { $_->{status} == 0 } @{$rows};
my ($failure) = grep { $_->{status} != 0 } @{$rows};
for my $change (
    [ $success, 'result', '-' ],
    [ $success, 'status', 1 ],
    [ $failure, 'field',  'wrong_field' ],
    [ $failure, 'status', 0 ]
    )
{
    my ( $original, $key, $value ) = @{$change};
    my %changed = ( %{$original}, $key => $value );
    my $ok      = eval { Replay::compare_call( \%changed ); 1 };
    ok( !$ok, "replay rejects changed $key" );
}
done_testing();
1;
