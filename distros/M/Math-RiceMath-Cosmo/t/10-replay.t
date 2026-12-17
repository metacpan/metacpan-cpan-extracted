package main;

use strict;
use warnings;
use Carp           qw(croak);
use File::Basename qw(dirname);
use File::Spec     ();
use File::Temp     qw(tempfile);
use lib File::Spec->catdir( dirname(__FILE__), 'lib' );
use Test2::V0;
use Replay ();

# Outside a git clone, with no results file, the replay has nothing to read.
plan( skip_all => 'RICEMATH_COSMO_RESULTS is unset outside a repository checkout' )
    if !length( $ENV{RICEMATH_COSMO_RESULTS} // q{} )
    && !-e File::Spec->catfile( dirname(__FILE__), File::Spec->updir, File::Spec->updir, '.git' );

# Given RICEMATH_COSMO_RESULTS unset, when the path is read, then it dies naming the variable.
{
    local $ENV{RICEMATH_COSMO_RESULTS} = q{};
    delete $ENV{RICEMATH_COSMO_RESULTS};
    like( dies { Replay::results_path() }, qr/RICEMATH_COSMO_RESULTS/x, 'unset variable is named' );
}

# Without the variable the whole file stops here with the same message.
my $path = Replay::results_path();
my $data = Replay::read_results($path);
my @rows = @{ $data->{rows} };

# Given a transcript trailer, when parsed, then END is required and must be last.
for my $case (
    [ q{},              qr/missing\ END/x ],
    [ "END 0\nEND 0\n", qr/row\ after\ END/x ],
    [ "END 0\nR\n",     qr/row\ after\ END/x ],
    [ "END\t0\n",       qr/unknown\ line/x ]
    )
{
    my ( $file, $filename ) = tempfile( UNLINK => 1 );
    print {$file} $case->[0] or croak "cannot write transcript: $!";
    close $file              or croak "cannot close transcript: $!";
    like( dies { Replay::read_results($filename) }, $case->[1], 'reject malformed trailer' );
}

# Given the file, when counted, then the R count equals END and every function has a line.
is( scalar @rows, $data->{end}, 'R count equals END' );
for my $precision (qw(f64 f32)) {
    my %seen = map { $_->{name} => 1 } grep { $_->{precision} eq $precision } @rows;
    for my $name ( Replay::functions() ) {
        ok( $seen{$name}, "$precision $name has a line" );
    }
}

# Given each R line, when replayed, then status, result bits and detail field are the same.
my @diffs;
for my $row (@rows) {
    my $got = Replay::replay_row($row);
    my @bad = grep { $got->{$_} ne $row->{$_} } qw(status results input);
    next if !@bad;
    push @diffs,
        join q{ }, "$row->{precision} $row->{name} $row->{source}:",
        map {"$_ want $row->{$_} got $got->{$_}"} @bad;
}
note( 'replayed lines: ' . scalar @rows . ', differences: ' . scalar @diffs );
note($_) for @diffs[ 0 .. ( $#diffs < 9 ? $#diffs : 9 ) ];
is( scalar @diffs, 0, 'every R line has the same status, bits and detail field' );

done_testing;

1;
