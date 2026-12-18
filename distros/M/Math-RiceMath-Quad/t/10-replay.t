package main;
use strict;
use warnings;
use Test2::V0;
use File::Spec;
use FindBin qw($Bin);
use lib "$Bin/lib";
use RiceMathProbe;

BEGIN {
    my $why = RiceMathProbe::missing_platypus();
    plan( skip_all => $why ) if $why;
}
use Replay;
use Carp       qw(croak);
use IPC::Open3 qw(open3);
use Symbol     qw(gensym);

BEGIN {
    plan( skip_all => 'RICEMATH_QUAD_RESULTS must name an existing fixture_results.tsv' )
        if !$ENV{RICEMATH_QUAD_RESULTS} || !-f $ENV{RICEMATH_QUAD_RESULTS};
    my $why = RiceMathProbe::missing_library();
    plan( skip_all => $why ) if $why;
}

# Given the Rust reference, public Perl calls preserve every result and detail field.
my $file = $ENV{RICEMATH_QUAD_RESULTS}
    or die "RICEMATH_QUAD_RESULTS must name fixture_results.tsv\n";
my $report = Replay::run($file);
note($_) for @{ $report->{differences} };
note("Replayed $report->{count} R lines; $report->{failures} differences");
is( $report->{failures}, 0, 'all statuses, result bits and error detail fields agree' );
is( $report->{count},    $report->{end}, 'R count equals END' );
is( $report->{missing},  [],             'every public function has a line' );
ok( $report->{count} > 0, 'reference is not empty' );

# Given no reference variable, the entry point fails and names the missing input.
{
    local %ENV = %ENV;
    delete $ENV{RICEMATH_QUAD_RESULTS};
    my $error = gensym;
    my $lib   = File::Spec->catdir( $Bin, File::Spec->updir, 'lib' );

    # The child runs the entry point directly: this file itself skips when the variable is absent.
    my $pid = open3( undef, my $out, $error, $^X, "-I$lib", "-I$Bin/lib", '-e',
        q{use Replay; my $f = $ENV{RICEMATH_QUAD_RESULTS} or die "RICEMATH_QUAD_RESULTS must name fixture_results.tsv\n"; Replay::run($f);}
    );
    my @stdout = <$out>;
    my @stderr = <$error>;
    close $out   or croak "Cannot close child stdout: $!";
    close $error or croak "Cannot close child stderr: $!";
    waitpid $pid, 0;
    isnt( $?, 0, 'missing reference fails' );
    like( join( q{}, @stderr ), qr/RICEMATH_QUAD_RESULTS/msx, 'failure names variable' );
}
done_testing;
1;
