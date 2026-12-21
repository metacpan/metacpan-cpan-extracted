#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 2;

use Carp qw(confess);
use FindBin qw($Bin);
use Path::Tiny qw(path);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    skip_reason_for_symlinks
    temp_dir
);

# Lib dir: Builder, a plugin keeping what build gives each build hook and
# printing it in on_runtime_setup; App, and App::Model beneath it
my $lib_dir = make_lib_dir(
    {   'Builder.pm' => <<'END_OF_PM',
package Builder;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_build_setup {
    my $self = shift;
    $self->{setup_pkgs} = join ' ', sort map { $_->pkg } $self->build->relative_files;
    return;
}
sub on_build_filter_setup {
    my $self = shift;
    $self->{filter_setup_pkgs} = join ' ', sort map { $_->pkg } $self->build->relative_files;
    return;
}
sub on_build_sort_setup {
    my $self = shift;
    $self->{sort_setup_pkgs} = join ' ', sort map { $_->pkg } $self->build->relative_files;
    return;
}
sub on_build_finish {
    my $self = shift;
    $self->{finish_pkgs} = join ' ', map { $_->pkg } $self->build->relative_files;
    $self->{lib_path}    = $self->build->lib_path;
    return;
}
sub on_runtime_setup {
    my $self = shift;
    print "$_\n" for @$self{qw(setup_pkgs filter_setup_pkgs sort_setup_pkgs finish_pkgs lib_path)};
    return;
}
1;
END_OF_PM
        'App.pm'       => "package App;\nuse strict;\nuse warnings;\n1;\n",
        'App/Model.pm' => "package App::Model;\nuse strict;\nuse warnings;\n1;\n",
    }
);

subtest 'build, from each build hook to the runtime' => sub {
    my @cases = (
        {   test_name                => 'every package',
            options                  => [ '--plugin' => 'Builder' ],
            expected_sort_setup_pkgs => 'App App::Model Builder',
            expected_finish_pkgs     => 'App Builder App::Model',
        },
        {   test_name                => 'a package ignored',
            options                  => [ '--plugin' => 'Builder', '--ignore' => 'App::Model' ],
            expected_sort_setup_pkgs => 'App Builder',
            expected_finish_pkgs     => 'App Builder',
        },
    );

    plan 6 * @cases;

    for my $case (@cases) {
        my $test_name                = delete $case->{test_name}                // confess 'test_name is required';
        my $options                  = delete $case->{options}                  // confess 'options is required';
        my $expected_sort_setup_pkgs = delete $case->{expected_sort_setup_pkgs} // confess 'expected_sort_setup_pkgs is required';
        my $expected_finish_pkgs     = delete $case->{expected_finish_pkgs}     // confess 'expected_finish_pkgs is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib_dir, @$options );

        is( $result->{exit}, 0, "$test_name: passes" ) or diag $result->{stderr};

        my ( $setup_pkgs, $filter_setup_pkgs, $sort_setup_pkgs, $finish_pkgs, $lib_path ) = split /\n/, $result->{stdout};

        is( $setup_pkgs,        'App App::Model Builder',  "$test_name: on_build_setup sees every package found" );
        is( $filter_setup_pkgs, 'App App::Model Builder',  "$test_name: on_build_filter_setup sees every package found" );
        is( $sort_setup_pkgs,   $expected_sort_setup_pkgs, "$test_name: on_build_sort_setup sees those on_build_filter kept" );
        is( $finish_pkgs,       $expected_finish_pkgs,     "$test_name: on_build_finish sees them in their final order" );
        is( $lib_path,          path($lib_dir)->realpath->stringify, "$test_name: lib_path is the lib dir's real path" );
    }
};

subtest 'build lib_path, from a --lib through a symlink' => sub {
    if ( my $skip_reason = skip_reason_for_symlinks() ) {
        plan skip_all => $skip_reason;
    }
    plan 2;

    my $linked_lib_dir = temp_dir('link')->child('lib');
    symlink $lib_dir, $linked_lib_dir or die "Unable to link lib: $!";

    my $result = run_perlc( '--lib', $linked_lib_dir, '--plugin' => 'Builder' );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    my $lib_path = ( split /\n/, $result->{stdout} )[4];

    is( $lib_path, path($lib_dir)->realpath->stringify, "lib_path is the lib dir's real path, as the runtime's is" );
};
