package main;
use 5.020;
use strict;
use warnings;
use Test2::V0;
use FindBin qw($Bin);
use lib "$Bin/lib";
use Replay ();

plan skip_all => 'repository results required'
    if !-e "$Bin/../../.git" && !defined $ENV{RICEMATH_STABILITY_RESULTS};

my ( $rows,  $end )         = Replay::load_rows();
my ( $count, $differences ) = ( 0, 0 );
my %seen;

# Given native results, when every row is replayed, then bits, status and field match.
for my $row ( @{$rows} ) {
    my $difference = Replay::compare_case($row);
    if ( defined $difference ) {
        note($difference) if $differences < 10;
        $differences++;
    }
    $seen{ $row->{precision} }{ $row->{name} }++;
    $count++;
}
note("Replayed $count R lines; $differences differences; END $end");
is( $differences, 0, 'every fixture row has equal bits, status and detail field' );

# Given the complete file, when counted, then END and both precisions cover every function.
is( $count, $end, 'R count equals END' );
for my $precision (qw(f64 f32)) {
    for my $name ( Replay::function_names() ) {
        ok( $seen{$precision}{$name}, "$precision $name has a fixture row" );
    }
}

# Given the public exports, when compared with dispatch, then no function is omitted.
is( [ sort @Math::RiceMath::Stability::EXPORT_OK ],
    [ sort map { ( $_, "${_}_f32" ) } Replay::function_names() ],
    'dispatch covers exactly the public exports'
);

# Given changed reference fields, when compared, then each mismatch is reported.
my ($success) = grep { !$_->{status} } @{$rows};
ok( $success, 'native results contain a successful call' );
if ($success) {
    for my $change ( [ results => '-' ], [ status => 100 ], [ field => 'unexpected' ] ) {
        my ( $key, $value ) = @{$change};
        my %changed = ( %{$success}, $key => $value );
        like(
            Replay::compare_case( \%changed ),
            qr/expected .+ got/xms,
            "a changed $key produces a diagnostic"
        );
    }
}

# Given malformed transport, when decoded, then invalid records fail explicitly.
for my $case (
    [ 'R', 'eight R columns' ],
    [ join( "\t", qw(X f64 0 label - - 0 -) ),       'R tag' ],
    [ join( "\t", qw(R f16 0 label - - 0 -) ),       'precision' ],
    [ join( "\t", qw(R f64 999 label - - 0 -) ),     'function ID' ],
    [ join( "\t", qw(R f64 0 label - - 100 -) ),     'status' ],
    [ join( "\t", qw(R f64 0 label invalid - 0 -) ), 'transport bits' ],
    [ join( "\t", qw(R f64 0 label - invalid 0 -) ), 'transport bits' ],
    )
{
    my ( $line, $message ) = @{$case};
    like( dies { Replay::decode_line($line) }, qr/\Q$message\E/xms, "reject malformed $message" );
}

# Given no results variable, when loaded, then the failure names the variable.
{
    local $ENV{RICEMATH_STABILITY_RESULTS} = undef;
    delete $ENV{RICEMATH_STABILITY_RESULTS};
    like(
        dies { Replay::load_rows() },
        qr/RICEMATH_STABILITY_RESULTS/xms,
        'missing results variable is a named failure'
    );
}

done_testing;
1;
