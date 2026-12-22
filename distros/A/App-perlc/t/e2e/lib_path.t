#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 1;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    run_perlc
    skip_reason_for_making_symlinks
    temp_dir
);

# Lib dir: Matcher, a plugin printing, once App is used, whether App's %INC
# path is runtime->lib_path's App.pm; App
my $lib_dir = make_lib_dir(
    {   'Matcher.pm' => <<'END_OF_PM',
package Matcher;
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_postprocess_use {
    my ( $self, $file_being_checked ) = @_;
    return if $file_being_checked->pkg ne 'App';
    my $is_match = $INC{'App.pm'} eq $self->runtime->lib_path . '/App.pm';
    print $is_match ? "matches\n" : "differs: $INC{'App.pm'}\n";
}
1;
END_OF_PM
        'App.pm' => "package App;\nuse strict;\nuse warnings;\n1;\n",
    }
);

subtest 'runtime->lib_path' => sub {
    my $can_make_symlinks = !skip_reason_for_making_symlinks();

    my @cases = (
        {   test_name => 'the lib dir',
            lib       => $lib_dir->stringify,
        },
        {   test_name => 'the lib dir, given relative',
            lib       => $lib_dir->relative->stringify,
        },
        $can_make_symlinks
        ? { test_name => 'the lib dir, reached through a symlink',
            lib       => symlink_to($lib_dir),
          }
        : (),
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $test_name = delete $case->{test_name} // confess 'test_name is required';
        my $lib       = delete $case->{lib}       // confess 'lib is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $result = run_perlc( '--lib', $lib, '--plugin', 'Matcher' );

        is( $result->{exit},   0,           "$test_name: passes" ) or diag $result->{stderr};
        is( $result->{stdout}, "matches\n", "$test_name: begins the %INC path of a package loaded from it" );
    }
};

# Symlink to $dir in a new temp_dir
sub symlink_to {
    my ($dir) = @_;

    my $link = temp_dir('link')->child('lib');

    symlink $dir, $link
        or confess "Can't symlink $link to $dir: $!";

    return $link->stringify;
}
