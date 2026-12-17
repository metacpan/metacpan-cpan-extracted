package main;
use strict;
use warnings;
use Carp qw(croak);
use Test2::V0;
use FindBin    qw($Bin);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);
use lib "$Bin/lib";
use Replay;

# Given a standalone tarball, when no native results exist, then replay is skipped.
my $repository = -e "$Bin/../../.git";
if ( !$repository && !defined $ENV{RICEMATH_EXTREME_RESULTS} ) {
    plan skip_all => q{repository checkout required for native fixture results};
}

my $path = $ENV{RICEMATH_EXTREME_RESULTS}
    // croak q{RICEMATH_EXTREME_RESULTS must name the native fixture results};

# Given the native stream, when every public Perl function runs, then all bits and errors agree.
open my $fh, q{<}, $path or croak "RICEMATH_EXTREME_RESULTS: $!";
my $report = Replay::replay($fh);
close $fh or croak $!;
note $_ for @{ $report->{differences} };
note
    "Perl replay: $report->{count} rows, $report->{errors} errors, $report->{mismatches} differences";
is( $report->{mismatches}, 0, q{every R line has equal status, bits and detail field} );
is( $report->{count},      $report->{end}, q{R count equals END} );
is( $report->{missing},    [],             q{every function has a line in both precisions} );

# Given no results variable in a checkout, when this test starts, then it fails and names it.
if ($repository) {
    local $ENV{RICEMATH_EXTREME_RESULTS} = undef;
    delete $ENV{RICEMATH_EXTREME_RESULTS};
    my $stderr = gensym;
    my $pid    = open3( my $in, my $out, $stderr, $^X, q{-I}, "$Bin/../lib", "$Bin/10-replay.t" );
    close $in or croak $!;
    my $message = do { local $/ = undef; <$stderr> };
    close $stderr or croak $!;
    close $out    or croak $!;
    waitpid $pid, 0;
    isnt( $?, 0, q{missing variable fails} );
    like( $message, qr/RICEMATH_EXTREME_RESULTS/xms, q{failure names required variable} );
}

# Given a damaged stream, when read, then truncation and records after END are rejected.
for my $stream ( q{}, "END 0\nEND 0\n", "END 0\nR\n", "R\tbad\n" ) {
    open my $input, q{<}, \$stream or croak $!;
    ok( dies { Replay::replay($input) }, q{malformed stream fails} );
    close $input or croak $!;
}

# Given a real row with changed status, when repeated, then all mismatches are counted,
# only ten diagnostics are kept, and missing functions and a wrong END remain observable.
open my $source, q{<}, $path or croak $!;
my $row = <$source>;
close $source or croak $!;
my @fields = split /\t/xms, $row;
$fields[6] = $fields[6] ? 0 : 1;
my $damaged = ( join( "\t", @fields ) x 11 ) . "END 12\n";
open my $input, q{<}, \$damaged or croak $!;
my $bad = Replay::replay($input);
close $input or croak $!;
is( $bad->{mismatches},              11, q{all differences counted} );
is( scalar @{ $bad->{differences} }, 10, q{first ten differences retained} );
isnt( $bad->{count}, $bad->{end}, q{wrong END differs from actual count} );
ok( @{ $bad->{missing} }, q{missing functions reported} );
done_testing;
1;
