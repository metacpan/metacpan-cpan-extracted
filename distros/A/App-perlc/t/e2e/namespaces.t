#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

subtest '--isolated-namespace anywhere in the tree' => sub {
    my %files = (
        'A/Base.pm'     => "package A::Base;\n1;\n",
        'A/QA/T.pm'     => "package A::QA::T;\n1;\n",
        'A/QA/X/S/T.pm' => "package A::QA::X::S::T;\n1;\n",
        'A/QA/Y/Z.pm'   => "package A::QA::Y::Z;\n1;\n",
        'B/Base.pm'     => "package B::Base;\n1;\n",
        'B/QA/T.pm'     => "package B::QA::T;\n1;\n",
    );

    my @error_cases = (
        {   test_name => 'used by code in a later namespace',
            isolated  => ['A::QA'],
            using_pkg => 'B::Base',
            used_pkg  => 'A::QA::T',
            error_pkg => 'A::QA::',
        },
        {   test_name => 'and with one isolated in that namespace too',
            isolated  => [ 'A::QA', 'B::QA' ],
            using_pkg => 'B::Base',
            used_pkg  => 'A::QA::T',
            error_pkg => 'A::QA::',
        },
        {   test_name => 'one inside another, used by the rest of that one',
            isolated  => [ 'A::QA', 'A::QA::X::S' ],
            using_pkg => 'A::QA::Y::Z',
            used_pkg  => 'A::QA::X::S::T',
            error_pkg => 'A::QA::X::S::',
        },
    );

    plan 1 + 2 * @error_cases;

    my $lib_dir = make_lib_dir( \%files );
    my $result  = run_perlc( '--lib', $lib_dir, map { ( '--isolated-namespace' => $_ ) } qw(A::QA A::QA::X::S B::QA) );

    is( $result->{exit}, 0, 'passes when nothing else uses them' ) or diag $result->{stderr};

    for my $error_case (@error_cases) {
        my $test_name = delete $error_case->{test_name} // confess 'test_name is required';
        my $isolated  = delete $error_case->{isolated}  // confess 'isolated is required';
        my $using_pkg = delete $error_case->{using_pkg} // confess 'using_pkg is required';
        my $used_pkg  = delete $error_case->{used_pkg}  // confess 'used_pkg is required';
        my $error_pkg = delete $error_case->{error_pkg} // confess 'error_pkg is required';

        confess "Unrecognized keys: @{[ keys %$error_case ]}" if keys %$error_case;

        ( my $using_file = "$using_pkg.pm" ) =~ s{::}{/}g;

        $lib_dir = make_lib_dir( { %files, $using_file => "package $using_pkg;\nuse $used_pkg;\n1;\n" } );
        $result  = run_perlc( '--lib', $lib_dir, map { ( '--isolated-namespace' => $_ ) } @$isolated );

        my $expected_error
            = "--isolated-namespace $error_pkg was incorrectly loaded by other code.\n"
            . "Only code in $error_pkg may use it.  Loaded:\n"
            . "    $used_pkg\n"
            . "Rerun with --isolated-namespace-require to see the code that used it.\n";

        isnt( $result->{exit}, 0, "$test_name: fails" );
        like( $result->{stderr}, qr/^\Q$expected_error\E/m, "$test_name: explains why" );
    }
};

subtest 'on_runtime_namespace_start before the first package in the namespace' => sub {
    plan 2;

    my $recorder = <<'END_OF_PM';
package Recorder;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_namespace_start { print "start @{[ $_[1]->pkg ]}\n" }
sub on_runtime_preprocess_use { print "use @{[ $_[1]->pkg ]}\n" }
1;
END_OF_PM

    my $mixing_recorder = <<'END_OF_PM';
package MixingRecorder;
use strict;
use warnings;
use parent 'Recorder';
sub on_build_sort { return $_[2]->basename cmp $_[1]->basename }
1;
END_OF_PM

    my $lib_dir = make_lib_dir(
        {   'Recorder.pm'       => $recorder,
            'MixingRecorder.pm' => $mixing_recorder,
            'A.pm'              => "package A;\n1;\n",
            'A/B/M.pm'          => "package A::B::M;\n1;\n",
            'A/B/Z.pm'          => "package A::B::Z;\n1;\n",
            'C/N.pm'            => "package C::N;\n1;\n",
            'Empty/README'      => '',
        }
    );

    my @args = ( '--lib', $lib_dir, '--ignore', 'Recorder', '--ignore', 'MixingRecorder' );

    my $result = run_perlc( @args, '--plugin', 'Recorder' );

    is( [ split /\n/, $result->{stdout} ],
        [ 'use A',    'start A::', 'start A::B::', 'use A::B::M', 'use A::B::Z', 'start C::', 'use C::N' ],
        'a namespace starts once, after those holding it',
      );

    $result = run_perlc( @args, '--plugin', 'MixingRecorder' );

    is( [ split /\n/,  $result->{stdout} ],
        [ 'start A::', 'start A::B::', 'use A::B::Z', 'start C::', 'use C::N', 'use A::B::M', 'use A' ],
        "a sort mixing packages of different namespaces can't start one late or twice",
      );
};
