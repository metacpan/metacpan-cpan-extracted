package main;

use strict;
use warnings;
use Test2::V0;
use FindBin    ();
use File::Spec ();
use Carp       qw(croak);
use lib "$FindBin::Bin/lib";
use Replay ();

# Given a standalone tarball and no reference path, nothing can be replayed.
plan( skip_all => 'repository checkout required for the replay reference' )
    if !-e "$FindBin::Bin/../../.git" && !defined $ENV{RICEMATH_SKY_RESULTS};

# Given no reference path, loading must fail and identify the missing variable.
{
    local $ENV{RICEMATH_SKY_RESULTS} = undef;
    like( dies { Replay::load_rows() },
        qr/RICEMATH_SKY_RESULTS/msx, 'missing native reference path fails explicitly' );
}

# Given the native stream, replay every public call and compare status, bits and field.
my ( $legacy, $legacy_end ) = Replay::load_rows();
my $target = $ENV{CARGO_TARGET_DIR} // "$FindBin::Bin/../../target";
my $native = File::Spec->catfile( $target, 'debug', 'examples', 'fixture_results' );
open my $stream, '-|', $native, '--perl' or croak "native reference: $!";
my ( $rows, $end ) = Replay::load_rows($stream);
close $stream or croak "native reference failed: $!";

# Given the expanded stream, the original 3484 rows remain byte-identical.
is( $legacy_end,                      3484,    'legacy reference count is unchanged' );
is( [ @{$rows}[ 0 .. $#{$legacy} ] ], $legacy, 'legacy rows remain byte-identical' );

# Given every fixture family, each data row must appear once with its source line ID.
my @expected_ids;
for my $path ( sort glob "$FindBin::Bin/../../tests/{fixtures/values,data/*}.tsv" ) {
    open my $fixture, '<', $path or croak "fixture $path: $!";
    my ($family) = $path =~ m{([^/]+)\z}msx;
    while ( my $line = <$fixture> ) {
        next if $line =~ /\A(?:[ #]|function\t|\s*\z)/msx;
        push @expected_ids, "$family:$.";
    }
    close $fixture or croak "fixture $path: $!";
}
is( [ sort map { $_->[2] } @{$rows} ],
    [ sort @expected_ids ],
    'every row of every fixture family is present exactly once'
);
my ( %seen, @differences );
for my $row ( @{$rows} ) {
    $seen{ $row->[1] }++;
    my $difference = Replay::replay_row($row);
    push @differences, "$row->[1] $row->[2]: $difference" if defined $difference;
}
note( join "\n", @differences[ 0 .. ( $#differences < 9 ? $#differences : 9 ) ] )
    if @differences;
note( scalar( @{$rows} ) . ' replayed lines; ' . scalar(@differences) . ' differences' );
is( scalar(@differences), 0, 'every native row has equal status, result bits and detail field' );

# Given a complete stream, its END count and all 50 public functions must be covered.
is( scalar( @{$rows} ),  $end,                                 'R count equals END' );
is( [ sort keys %seen ], [ sort( Replay::function_names() ) ], 'every function has a line' );
is( scalar( Replay::function_names() ), 50, 'all 50 reference functions are covered' );
is( [ sort keys %seen ],
    [ sort @Math::RiceMath::Sky::EXPORT_OK ],
    'every public function is replayed'
);

# Given changed reference cells, comparisons must detect each kind of mismatch.
my ($success) = grep { $_->[4] == 0 } @{$rows};
my ($failure) = grep { $_->[4] != 0 } @{$rows};
{
    my @changed = @{$success};
    substr $changed[5], -1, 1, substr( $changed[5], -1 ) eq '0' ? '1' : '0';
    like( Replay::replay_row( \@changed ), qr/result\s+bits/msx, 'changed result bit is detected' );
}
{
    my @changed = @{$success};
    $changed[4] = $failure->[4];
    like( Replay::replay_row( \@changed ), qr/status/msx, 'changed status is detected' );
}
{
    my @changed = @{$failure};
    $changed[6] .= '_changed';
    like(
        Replay::replay_row( \@changed ),
        qr/detail\s+field/msx,
        'changed error field is detected'
    );
}

done_testing;

1;
