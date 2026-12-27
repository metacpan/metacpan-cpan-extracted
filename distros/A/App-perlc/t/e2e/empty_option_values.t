#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 4;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::CLI;

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
);

# Options given an empty value, as from --ignore "$PKG" with PKG unset.  An option
# taking several values isn't itself empty: one of its values is

my %files = ( 'Foo.pm' => "package Foo;\nuse strict;\nuse warnings;\n1;\n" );

subtest 'a check' => sub {
    my @options = grep { !$_->is_flag } App::perlc::CLI->meta->getopt_options;

    plan 2 * @options;

    my $lib_dir = make_lib_dir( \%files );

    for my $option (@options) {
        my $option_name    = $option->option_name;
        my $expected_error = $option->is_list      ? 'has an empty value' : 'is empty';
        my @lib_args       = $option_name eq 'lib' ? ()                   : ( '--lib', $lib_dir );

        my $result = run_perlc( @lib_args, "--$option_name", '' );

        is( $result->{exit}, 2, "--$option_name: is a usage error" );
        is( $result->{stderr}, "The --$option_name $expected_error\n\nRun perlc --help for usage.\n",
            "--$option_name: says why" );
    }
};

subtest 'perlc config add' => sub {
    my @options = grep { $_->is_config_only || $_->is_savable && !$_->is_flag } App::perlc::CLI->meta->getopt_options;

    plan 3 * @options;

    for my $option (@options) {
        my $option_name    = $option->option_name;
        my $expected_error = $option->is_list        ? 'has an empty value' : 'is empty';
        my @custom_option  = $option->is_config_only ? 'soap'               : ();
        my $lib_dir        = make_lib_dir( \%files );

        my $result = run_perlc( qw(config add), @custom_option, "--$option_name", '', '--lib', $lib_dir );

        is( $result->{exit}, 2, "--$option_name: is a usage error" );
        is( $result->{stderr},
            "The --$option_name $expected_error\n\nRun perlc config --help for usage.\n",
            "--$option_name: says why"
          );
        is( $lib_dir->child('.perlcrc')->slurp_utf8, '', "--$option_name: is not saved" );
    }
};

subtest 'one empty value of several' => sub {
    plan 2;

    my $result = run_perlc( '--lib', make_lib_dir( \%files ), '--setup-do', 'setup.pl', '--setup-do', '' );

    is( $result->{exit},   2,                                                                    'is a usage error' );
    is( $result->{stderr}, "The --setup-do has an empty value\n\nRun perlc --help for usage.\n", 'says why' );
};

subtest 'a custom option' => sub {
    plan 4;

    my $lib_dir = make_lib_dir( \%files );

    run_perlc( qw(config add skip=NAME --description x --ignore NAME --lib), $lib_dir );
    run_perlc( qw(config add db=NAME --description x --env-override-json), '{"DB":"NAME"}', '--lib', $lib_dir );

    my $result = run_perlc( '--lib', $lib_dir, '--skip', '' );
    is( $result->{exit},   2, 'a value that leaves an option empty' );
    is( $result->{stderr}, "The --ignore has an empty value\n\nRun perlc --help for usage.\n", 'says which' );

    $result = run_perlc( '--lib', $lib_dir, '--db', '' );
    is( $result->{exit}, 0, 'a value that is only part of an option' ) or diag $result->{stderr};
    unlike( $result->{stderr}, qr/empty/x, 'may be empty' );
};
