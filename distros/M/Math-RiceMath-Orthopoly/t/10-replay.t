package main;

use strict;
use warnings;
use Test2::V0;
use Carp       qw(croak);
use File::Temp ();
use File::Spec ();
use FindBin    ();

BEGIN {
    my $up = File::Spec->catdir( $FindBin::Bin, File::Spec->updir, File::Spec->updir );
    if ( !-e File::Spec->catfile( $up, '.git' ) && !defined $ENV{RICEMATH_ORTHOPOLY_RESULTS} ) {
        plan( skip_all => 'repository checkout or RICEMATH_ORTHOPOLY_RESULTS required' );
    }
}
use lib "$FindBin::Bin/lib";
use Replay qw(results_path read_results replay_call public_names);

{
    local $ENV{RICEMATH_ORTHOPOLY_RESULTS} = undef;
    delete $ENV{RICEMATH_ORTHOPOLY_RESULTS};
    like(
        dies { results_path() },
        qr/RICEMATH_ORTHOPOLY_RESULTS/xms,
        'an unset RICEMATH_ORTHOPOLY_RESULTS fails with a message naming it'
    );
}

for my $text ( q{}, "CALL\tf16\tbad\t\t0\t\nEND\t1\n", "END\t0\nEND\t0\n", "END\t0\tx\n" ) {
    my $file = File::Temp->new;
    print {$file} $text or croak "write: $!";
    close $file         or croak "close: $!";
    ok( dies { read_results( $file->filename ) }, 'a bad results file is rejected' );
}

my $path = results_path();
my ( $calls, $end ) = read_results($path);
my ( @diff, %seen, %count );
for my $call ( @{$calls} ) {
    $count{ $call->{type} }++;
    $seen{ $call->{type} }{ $call->{routine} } = 1;
    my ( $status, $output, @problem ) = replay_call($call);
    next if $status == $call->{status} && $output eq $call->{output} && !@problem;
    push @diff,
        join q{ }, "line $call->{line}: $call->{type} $call->{routine}:",
        "status $status/$call->{status},",
        ( $output eq $call->{output} ? 'output equal' : 'output differs' ), @problem;
}
note "replayed $_ lines: $count{$_}" for sort keys %count;
note 'END says ' . $end;
note "differences: " . scalar @diff;
note $_ for @diff[ 0 .. ( $#diff < 9 ? $#diff : 9 ) ];
diag $_ for @diff[ 0 .. ( $#diff < 9 ? $#diff : 9 ) ];

is( \@diff,           [],   'every line has the same status, bits and detail fields' );
is( scalar @{$calls}, $end, 'the CALL count equals END' );
for my $type (qw(f64 f32)) {
    my @missing = grep { !$seen{$type}{$_} } public_names($type);
    my %known   = map  { $_ => 1 } public_names($type);
    is( \@missing, [], "every $type function has a line" );
    is( [ grep { !$known{$_} } sort keys %{ $seen{$type} } ], [], "no unknown $type function" );
}

done_testing;

1;
