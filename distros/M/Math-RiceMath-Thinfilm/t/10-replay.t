package main;

use strict;
use warnings;

use English    qw( -no_match_vars );
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
use Carp       qw(croak);
use FindBin    qw($Bin);
use lib "$Bin/../lib", "$Bin/lib";

require Test2::V0;
Test2::V0->import;

skip_all('repository checkout required for fixture replay')
    if !-e "$Bin/../../.git" && !$ENV{RICEMATH_THINFILM_RESULTS};

my $path = $ENV{RICEMATH_THINFILM_RESULTS}
    or croak "RICEMATH_THINFILM_RESULTS must name the Rust fixture results file";

require Replay;

my ( $rows,  $end )         = Replay::load_rows($path);
my ( $count, $differences ) = ( 0, 0 );
my %seen;
for my $row ( @{$rows} ) {
    my $difference = Replay::compare_call($row);
    note($difference) if defined $difference && ++$differences <= 10;
    ++$seen{ $row->{precision} }{ $row->{name} };
    ++$count;
}
note("Replayed $count R lines; END $end; $differences differences (first ten shown)");
is( $differences, 0,
    "Given Rust rows, when Perl replays each R line, then bits and details agree" );
is( $count, $end, "Given the stream, when counted, then R count equals END" );

my @names = Replay::function_names();
for my $precision (qw(f64 f32)) {
    my @missing = grep { !$seen{$precision}{$_} } @names;
    is( \@missing, [],
        "Given the stream, when counted, then every $precision function has a line" );
}
my @public = sort map { ( $_, "${_}_f32" ) } @names;
is( \@public,
    [ sort @Math::RiceMath::Thinfilm::EXPORT_OK ],
    "Replay table covers every public sub"
);

# Given a matching row, changing each expected component must expose a difference.
for my $precision (qw(f64 f32)) {
    my ($row)
        = grep { $_->{precision} eq $precision && $_->{name} eq 'brewster_angle' && !$_->{status} }
        @{$rows};
    ok( defined $row, "$precision has a successful scalar row for comparison checks" );
    next if !defined $row;
    is( scalar Replay::compare_call($row), undef, "$precision unchanged row agrees" );
    my $bits = $row->{expected};
    substr $bits, -1, 1, substr( $bits, -1, 1 ) eq '0' ? '1' : '0';
    for my $change ( { expected => $bits }, { status => 1 }, { field => 'unexpected_field' } ) {
        my %changed    = ( %{$row}, %{$change} );
        my $difference = Replay::compare_call( \%changed );
        like(
            $difference,
            qr/\Q$precision $row->{name} $row->{label}\E/xms,
            "$precision altered expectation reports the function and fixture row"
        );
    }
}

# Given an unset variable, the runner must fail before reading any results.
{
    local $ENV{RICEMATH_THINFILM_RESULTS} = undef;
    delete $ENV{RICEMATH_THINFILM_RESULTS};
    my ( $stdout, $stderr ) = ( gensym(), gensym() );
    my $pid    = open3( undef, $stdout, $stderr, $EXECUTABLE_NAME, "$Bin/10-replay.t" );
    my @output = <$stdout>;
    my @error  = <$stderr>;
    close $stdout or croak "Cannot close child stdout: $OS_ERROR";
    close $stderr or croak "Cannot close child stderr: $OS_ERROR";
    waitpid $pid, 0;
    isnt( $CHILD_ERROR, 0, "Given no results variable, when the runner starts, then it fails" );
    like(
        join( q{}, @output, @error ),
        qr/RICEMATH_THINFILM_RESULTS/xms,
        "The failure names RICEMATH_THINFILM_RESULTS"
    );
}

done_testing();

1;
