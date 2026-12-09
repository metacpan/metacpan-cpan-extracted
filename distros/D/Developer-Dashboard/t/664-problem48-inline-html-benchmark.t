use strict;
use warnings;

use Capture::Tiny qw(capture);
use File::Spec;
use FindBin;
use lib File::Spec->catdir( $FindBin::Bin, 'lib' );
use Local::Problem48::InlineHtmlEscapeBenchmark ();
use Test::More;

my $script = \&Local::Problem48::InlineHtmlEscapeBenchmark::run;
my $dashboard_modules_available = eval {
    require Developer::Dashboard::HtmlEscape;
    require Developer::Dashboard::Web::App;
    1;
};
plan skip_all => 'built Dashboard XS bundle is unavailable or out of date'
  if !$dashboard_modules_available;

my ( $help_out, $help_err, $help_exit ) = _run('--help');
is( $help_exit, 0, 'help exits before optional native benchmark modules load' );
like( $help_out, qr/--runs ODD_N/, 'help documents the sample count option' );
is( $help_err, '', 'help emits no diagnostics' );

my ( $invalid_out, $invalid_err, $invalid_exit ) = _run('--runs', '2');
isnt( $invalid_exit, 0, 'even sample counts are rejected' );
like( $invalid_err, qr/odd positive integer/, 'invalid run count explains the constraint' );

my $native_available = eval {
    require Inline;
    require Inline::C;
    1;
};
my $native_skip_reason
    = 'Inline::C and a compiler are optional benchmark dependencies';
if ($native_available) {

    # Presence is not enough: a machine can carry Inline::C
    # with a toolchain that cannot compile, and the benchmark
    # then fails instead of skipping (item 71, from the Mac
    # investigation). Probe with a trivial Inline compile in a
    # scratch directory; if it cannot complete, skip with that
    # reason.
    my $compile_ok = eval {
        require File::Temp;
        my $probe_dir = File::Temp::tempdir( CLEANUP => 1 );
        local $ENV{PERL_INLINE_DIRECTORY} = $probe_dir;
        capture {
            Inline->bind(
                C => 'int d2_item71_probe(void) { return 42; }' );
        };
        1;
    };
    if ( !$compile_ok ) {
        $native_available   = 0;
        $native_skip_reason
            = 'Inline::C is present but a trivial Inline compile cannot complete on this machine';
    }
}
SKIP: {
    skip $native_skip_reason, 9
      if !$native_available;
    my ( $bench_out, $bench_err, $bench_exit ) = _run('--runs', '1');
    is( $bench_exit, 0, 'small native escaping benchmark completes' );
    like( $bench_out, qr/chunked_parity=yes/, 'chunk-scanning XS candidate matches Perl output and UTF-8 flags' );
    like( $bench_out, qr/lookup_table_parity=yes/, 'lookup-table XS candidate matches Perl output and UTF-8 flags' );
    like( $bench_out, qr/adaptive_dispatch_parity=yes/, 'production dispatch policy matches Perl output and UTF-8 flags' );
    like( $bench_out, qr/workload=dense/, 'benchmark includes dense escapable input' );
    like( $bench_out, qr/workload=sparse/, 'benchmark includes sparse escapable input' );
    like( $bench_out, qr/workload=prefix_sparse/, 'benchmark includes input with an early but rare escape' );
    like( $bench_out, qr/workload=plain/, 'benchmark includes text with no escapable bytes' );
    SKIP: {
        skip 'optional Inline::Python native extension is incompatible with the installed Python runtime', 1
          if $bench_err =~ /Inline\/Python.*Python\.bundle.*symbol not found.*_PyBool_Type/s;
        is( $bench_err, '', 'successful benchmark emits no diagnostics' );
    }
}

done_testing;

# _run(@arguments)
# Runs the native HTML-escape benchmark while capturing its two output streams.
# Input: command-line argument strings.
# Output: stdout, stderr, and process exit status.
sub _run {
    my (@arguments) = @_;
    my ( $stdout, $stderr, $exit ) = capture {
        my $rc = eval { $script->(@arguments) };
        if ( !defined $rc ) {
            print STDERR $@;
            $rc = 255;
        }
        return $rc;
    };
    return ( $stdout, $stderr, $exit );
}

__END__

=pod

=head1 NAME

664-problem48-inline-html-benchmark.t - test the native HTML escape benchmark

=head1 PURPOSE

Checks benchmark help, argument validation, and exact output parity for the
Inline::C chunk-scanning and lookup-table candidates plus reporting for dense,
late-sparse, early-sparse, and plain-text distributions when optional compiler
dependencies are available. It also verifies the adaptive production dispatch
candidate's exact parity marker.

=head1 WHY IT EXISTS

Problem 48 is evaluating whether native scanning can improve the measured
HTML body escaper without changing bytes or Perl UTF-8 flags.

=head1 WHEN TO USE

Run when changing the Inline::C HTML escaping benchmark or its options.

=head1 HOW TO USE

  prove -lv t/664-problem48-inline-html-benchmark.t

=head1 WHAT USES IT

The repository test suite runs this benchmark contract test; production code
does not load the research script.

=head1 EXAMPLES

  d2 docker compose -p dd-problem48-profile-next -f /tmp/d2-problem48-bench.yml run --rm bench prove -lv t/664-problem48-inline-html-benchmark.t

=cut
