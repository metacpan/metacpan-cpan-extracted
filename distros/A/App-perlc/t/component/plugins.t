#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 15;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(make_lib_dir new_perlc);

use App::perlc::RelativeFile;

my $lib_dir = make_lib_dir(
    {   'A.pm'          => "package A;\n1;\n",
        'B.pm'          => "package B;\n1;\n",
        'QA/Helper.pm'  => "package QA::Helper;\n1;\n",
        'Z10.pm'        => "package Z10;\n1;\n",
        'Z2.pm'         => "package Z2;\n1;\n",
        'Legacy/Old.pm' => "package Legacy::Old;\n1;\n",
    }
);

subtest 'no plugins: natural sort' => sub {
    plan 1;

    my $perlc = new_perlc($lib_dir);

    is( pkgs_to_compile_check($perlc), [qw(A B Z2 Z10 Legacy::Old QA::Helper)], 'Z2 before Z10, packages before subdirs' );
};

subtest Ignore => sub {
    plan 1;

    my $perlc = new_perlc($lib_dir);

    for my $ignored (qw(B Legacy::)) {
        $perlc->process_plugin( 'App::perlc::Plugin::Ignore', $ignored );
    }

    is( pkgs_to_compile_check($perlc), [qw(A Z2 Z10 QA::Helper)], 'package, and everything beneath namespace, left out' );
};

subtest IsolatedNamespace => sub {
    plan 5;

    my $perlc = new_perlc($lib_dir);
    $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', 'Legacy' );

    is( pkgs_to_compile_check($perlc), [qw(A B Z2 Z10 QA::Helper Legacy::Old)], 'isolated namespace after the others' );

    $perlc = new_perlc($lib_dir);
    $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', 'QA' );

    is( pkgs_to_compile_check($perlc), [qw(A B Z2 Z10 Legacy::Old QA::Helper)], 'isolated namespace sorts last' );

    my $plugin = $perlc->instance_for_plugin->{'App::perlc::Plugin::IsolatedNamespace'};
    my $qa     = App::perlc::RelativeFile->new( pkg => 'QA::' );

    ok( lives { $plugin->on_runtime_namespace_start($qa) }, 'nothing loaded yet' );

    local $INC{'QA/Helper.pm'}    = 'loaded early';
    local $INC{'QA/Sub/Thing.pm'} = 'loaded early';

    my $loaded_error = dies { $plugin->on_runtime_namespace_start($qa) };

    my $expected_error
        = "--isolated-namespace QA:: was incorrectly loaded by other code.\n"
        . "Only code in QA:: may use it.  Loaded:\n"
        . "    QA::Helper\n"
        . "    QA::Sub::Thing\n"
        . "Rerun with --isolated-namespace-require to see the code that used it.\n";

    is( $loaded_error, $expected_error, 'loaded by other code is an error, listing each package, suggesting the option' );

    $plugin->require_override(1);

    my $loaded_with_require_error = dies { $plugin->on_runtime_namespace_start($qa) };

    my $expected_with_require_error
        = "--isolated-namespace QA:: was incorrectly loaded by other code.\n"
        . "Only code in QA:: may use it.  Loaded:\n"
        . "    QA::Helper\n"
        . "    QA::Sub::Thing\n";

    is( $loaded_with_require_error, $expected_with_require_error, 'with --isolated-namespace-require, no suggestion' );
};

subtest 'Ignore and IsolatedNamespace together' => sub {
    plan 1;

    my $perlc = new_perlc($lib_dir);
    $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', 'QA::' );
    $perlc->process_plugin( 'App::perlc::Plugin::Ignore',            'A' );

    is( pkgs_to_compile_check($perlc), [qw(B Z2 Z10 Legacy::Old QA::Helper)], 'filtered, then sorted' );
};

subtest 'on_build_filter' => sub {
    plan 2;

    my $perlc = new_perlc($lib_dir);

    push @{ $perlc->plugins }, map { plugin_with_config( 'Local::FilterPlugin', $_ ) } qw(B QA::Helper);

    is( pkgs_to_compile_check($perlc), [qw(A Z2 Z10 Legacy::Old)], 'a package is kept if every plugin keeps it' );

    push @{ $perlc->plugins }, map { plugin_with_config( 'Local::FilterPlugin', $_ ) } qw(A Z2 Z10 Legacy::Old);

    is( pkgs_to_compile_check($perlc), [], 'none kept' );
};

subtest 'isolated namespaces deep in the tree' => sub {
    my $deep_lib_dir = make_lib_dir(
        {   'A/B/Base.pm'   => "package A::B::Base;\n1;\n",
            'A/B/QA/S/T.pm' => "package A::B::QA::S::T;\n1;\n",
            'A/B/QA/T.pm'   => "package A::B::QA::T;\n1;\n",
            'A/B/QA/Z/T.pm' => "package A::B::QA::Z::T;\n1;\n",
            'A/C/Other.pm'  => "package A::C::Other;\n1;\n",
            'D/E/F/Base.pm' => "package D::E::F::Base;\n1;\n",
            'D/E/F/QA/T.pm' => "package D::E::F::QA::T;\n1;\n",
        }
    );

    my @cases = (
        {   test_name        => 'none',
            isolated         => [],
            expected_ordered => [
                'A::B::Base',  'A::B::QA::T',   'A::B::QA::S::T', 'A::B::QA::Z::T',
                'A::C::Other', 'D::E::F::Base', 'D::E::F::QA::T',
            ],
        },
        {   test_name        => 'after namespaces higher up',
            isolated         => ['A::B::QA'],
            expected_ordered => [
                'A::B::Base',  'A::C::Other',    'D::E::F::Base', 'D::E::F::QA::T',
                'A::B::QA::T', 'A::B::QA::S::T', 'A::B::QA::Z::T',
            ],
        },
        {   test_name        => 'two, both after everything outside',
            isolated         => [ 'A::B::QA', 'D::E::F::QA' ],
            expected_ordered => [
                'A::B::Base',     'A::C::Other',    'D::E::F::Base', 'A::B::QA::T',
                'A::B::QA::S::T', 'A::B::QA::Z::T', 'D::E::F::QA::T',
            ],
        },
        {   test_name        => 'one inside another, after the rest of that one',
            isolated         => [ 'A::B::QA', 'A::B::QA::S' ],
            expected_ordered => [
                'A::B::Base',  'A::C::Other',    'D::E::F::Base', 'D::E::F::QA::T',
                'A::B::QA::T', 'A::B::QA::Z::T', 'A::B::QA::S::T',
            ],
        },
        {   test_name        => 'and with one given twice, as when saved and on the command line',
            isolated         => [ 'A::B::QA', 'A::B::QA/', 'A::B::QA::S' ],
            expected_ordered => [
                'A::B::Base',  'A::C::Other',    'D::E::F::Base', 'D::E::F::QA::T',
                'A::B::QA::T', 'A::B::QA::Z::T', 'A::B::QA::S::T',
            ],
        },
        {   test_name        => 'one of two given twice, still in the order of two given once',
            isolated         => [ 'A::B::QA', 'A::B::QA', 'D::E::F::QA' ],
            expected_ordered => [
                'A::B::Base',     'A::C::Other',    'D::E::F::Base', 'A::B::QA::T',
                'A::B::QA::S::T', 'A::B::QA::Z::T', 'D::E::F::QA::T',
            ],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $isolated         = delete $case->{isolated}         // confess 'isolated is required';
        my $expected_ordered = delete $case->{expected_ordered} // confess 'expected_ordered is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $perlc = new_perlc($deep_lib_dir);

        for my $isolated_namespace (@$isolated) {
            $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', $isolated_namespace );
        }

        is( pkgs_to_compile_check($perlc), $expected_ordered, $test_name );
    }
};

subtest 'on_build_sort by build_sort_priority' => sub {
    my @cases = (
        {   test_name        => 'one plugin decides, natural sort after',
            sort_plugins     => [ ['first_pkg=Z10'] ],
            expected_ordered => [qw(Z10 A B Z2 Legacy::Old QA::Helper)],
        },
        {   test_name        => 'ahead of packages in other dirs',
            sort_plugins     => [ ['first_pkg=QA::Helper'] ],
            expected_ordered => [qw(QA::Helper A B Z2 Z10 Legacy::Old)],
        },
        {   test_name        => 'higher priority asked first',
            sort_plugins     => [ [qw(first_pkg=Z10 build_sort_priority=1)], ['first_pkg=B'] ],
            expected_ordered => [qw(Z10 B A Z2 Legacy::Old QA::Helper)],
        },
        {   test_name        => 'higher priority asked first, though added last',
            sort_plugins     => [ ['first_pkg=Z10'], [qw(first_pkg=B build_sort_priority=1)] ],
            expected_ordered => [qw(B Z10 A Z2 Legacy::Old QA::Helper)],
        },
        {   test_name        => 'negative priority asked after the default',
            sort_plugins     => [ [qw(first_pkg=Z10 build_sort_priority=-1)], ['first_pkg=B'] ],
            expected_ordered => [qw(B Z10 A Z2 Legacy::Old QA::Helper)],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $sort_plugins     = delete $case->{sort_plugins}     // confess 'sort_plugins is required';
        my $expected_ordered = delete $case->{expected_ordered} // confess 'expected_ordered is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $perlc = new_perlc($lib_dir);

        for my $sort_plugin_config (@$sort_plugins) {
            push @{ $perlc->plugins }, plugin_with_config( 'Local::TestPlugin', @$sort_plugin_config );
        }

        is( pkgs_to_compile_check($perlc), $expected_ordered, $test_name );
    }
};

subtest 'on_build_sort plugins with the same build_sort_priority' => sub {
    my @cases = (
        {   test_name      => 'both left at the default',
            isolated       => [],
            sort_plugins   => [ Local::TestPlugin->new, Local::FewestInDirFirstPlugin->new ],
            expected_error => 'The plugins Local::TestPlugin and Local::FewestInDirFirstPlugin'
                . " both have build_sort_priority 0, so their sort order is ambiguous.\n"
                . "Drop one, or give one a different build_sort_priority.\n",
        },
        {   test_name      => 'one of them a perlc plugin',
            isolated       => ['QA'],
            sort_plugins   => [ plugin_with_config( 'Local::TestPlugin', 'build_sort_priority=100' ) ],
            expected_error => 'The plugins App::perlc::Plugin::IsolatedNamespace and Local::TestPlugin'
                . " both have build_sort_priority 100, so their sort order is ambiguous.\n"
                . "Drop one, or give one a different build_sort_priority.\n",
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name      = delete $case->{test_name}      // confess 'test_name is required';
        my $isolated       = delete $case->{isolated}       // confess 'isolated is required';
        my $sort_plugins   = delete $case->{sort_plugins}   // confess 'sort_plugins is required';
        my $expected_error = delete $case->{expected_error} // confess 'expected_error is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $perlc = new_perlc($lib_dir);

        for my $isolated_namespace (@$isolated) {
            $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', $isolated_namespace );
        }

        push @{ $perlc->plugins }, @$sort_plugins;

        my $tie_error = dies { $perlc->packages_to_compile_check };

        is( $tie_error, $expected_error, "$test_name: dies naming both plugins and the fix" );
    }
};

subtest 'IsolatedNamespace ahead of the default build_sort_priority' => sub {
    plan 1;

    my $perlc = new_perlc($lib_dir);

    push @{ $perlc->plugins }, plugin_with_config( 'Local::TestPlugin', 'first_pkg=QA::Helper' );
    $perlc->process_plugin( 'App::perlc::Plugin::IsolatedNamespace', 'QA' );

    is( pkgs_to_compile_check($perlc), [qw(A B Z2 Z10 Legacy::Old QA::Helper)], 'isolated namespace still sorts last' );
};

subtest 'on_build_sort_setup' => sub {
    my @cases = (
        {   test_name        => 'sorts from what it saw of every package',
            filtered_out     => [],
            expected_ordered => [qw(Legacy::Old QA::Helper A B Z2 Z10)],
        },
        {   test_name        => 'sees only the packages kept by on_build_filter',
            filtered_out     => [qw(A B Z2)],
            expected_ordered => [qw(Z10 Legacy::Old QA::Helper)],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $filtered_out     = delete $case->{filtered_out}     // confess 'filtered_out is required';
        my $expected_ordered = delete $case->{expected_ordered} // confess 'expected_ordered is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $perlc = new_perlc($lib_dir);

        for my $filtered_out_pkg (@$filtered_out) {
            push @{ $perlc->plugins }, plugin_with_config( 'Local::FilterPlugin', $filtered_out_pkg );
        }

        push @{ $perlc->plugins }, Local::FewestInDirFirstPlugin->new;

        is( pkgs_to_compile_check($perlc), $expected_ordered, $test_name );
    }
};

# Lib dir: Aaa.pm with aaa_source, and Zzz.pm, which it may use; natural sort is
# Aaa, Zzz, so Zzz first shows the use counted
subtest 'SortMostUsed: what counts as a use' => sub {
    my @cases = (
        {   test_name        => 'use',
            aaa_source       => "package Aaa;\nuse Zzz;\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => 'use with an import list',
            aaa_source       => "package Aaa;\nuse Zzz qw(zap);\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => 'require, indented',
            aaa_source       => "package Aaa;\nsub load {\n    require Zzz;\n}\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => 'use parent',
            aaa_source       => "package Aaa;\nuse parent -norequire, 'Zzz';\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => 'use base',
            aaa_source       => "package Aaa;\nuse base qw(Zzz);\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => "Moose's extends",
            aaa_source       => "package Aaa;\nextends 'Zzz';\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => "Moose's with, over several lines",
            aaa_source       => "package Aaa;\nwith qw(\n    Other::Role\n    Zzz\n);\n1;\n",
            expected_ordered => [qw(Zzz Aaa)],
        },
        {   test_name        => 'not in a comment',
            aaa_source       => "package Aaa;\n# use Zzz;\n1;\n",
            expected_ordered => [qw(Aaa Zzz)],
        },
        {   test_name        => 'not in POD',
            aaa_source       => "package Aaa;\n1;\n\n=head1 SYNOPSIS\n\n    use Zzz;\n\n=cut\n",
            expected_ordered => [qw(Aaa Zzz)],
        },
        {   test_name        => 'not after __END__',
            aaa_source       => "package Aaa;\n1;\n__END__\nuse Zzz;\n",
            expected_ordered => [qw(Aaa Zzz)],
        },
        {   test_name        => 'not a package outside the lib directory',
            aaa_source       => "package Aaa;\nuse strict;\nuse Zzz::Missing;\n1;\n",
            expected_ordered => [qw(Aaa Zzz)],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name        = delete $case->{test_name}        // confess 'test_name is required';
        my $aaa_source       = delete $case->{aaa_source}       // confess 'aaa_source is required';
        my $expected_ordered = delete $case->{expected_ordered} // confess 'expected_ordered is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $use_lib_dir = make_lib_dir(
            {   'Aaa.pm' => $aaa_source,
                'Zzz.pm' => "package Zzz;\n1;\n",
            }
        );

        my $perlc = new_perlc($use_lib_dir);
        $perlc->process_plugin('App::perlc::Plugin::SortMostUsed');

        is( pkgs_to_compile_check($perlc), $expected_ordered, $test_name );
    }
};

subtest 'SortMostUsed: most users first' => sub {
    plan 1;

    # Util used by 3 (Model counted once), View by 2, Model by 1; App and
    # Script by none, so natural sort between them.  Natural sort alone is
    # App Model Script Util View
    my $users_lib_dir = make_lib_dir(
        {   'App.pm'    => "package App;\nuse Model;\nuse View;\nuse Util;\n1;\n",
            'Model.pm'  => "package Model;\nuse Util ();\nuse parent -norequire, 'Util';\n1;\n",
            'Script.pm' => "package Script;\nuse View;\n1;\n",
            'Util.pm'   => "package Util;\n1;\n",
            'View.pm'   => "package View;\nuse Util;\n1;\n",
        }
    );

    my $perlc = new_perlc($users_lib_dir);
    $perlc->process_plugin('App::perlc::Plugin::SortMostUsed');

    is( pkgs_to_compile_check($perlc), [qw(Util View Model App Script)], 'most used first, then natural sort' );
};

subtest 'SortShuffle: a seed gives one order' => sub {
    plan 2;

    my @seeds = 1 .. 5;

    my %pkgs_for_seed;

    for my $seed (@seeds) {
        my $perlc = new_perlc($lib_dir);
        $perlc->process_plugin( 'App::perlc::Plugin::SortShuffle', $seed );

        $pkgs_for_seed{$seed} = pkgs_to_compile_check($perlc);
    }

    my $perlc = new_perlc($lib_dir);
    $perlc->process_plugin( 'App::perlc::Plugin::SortShuffle', 3 );

    is( pkgs_to_compile_check($perlc), $pkgs_for_seed{3}, 'same seed, same order' );

    my %is_seen_order = map { join( ' ', @{ $pkgs_for_seed{$_} } ) => 1 } @seeds;

    ok( keys %is_seen_order > 1, 'other seeds, other orders' ) or diag join "\n", keys %is_seen_order;
};

subtest 'SortShuffle below the default build_sort_priority' => sub {
    my @seeds = 1 .. 5;

    plan scalar @seeds;

    for my $seed (@seeds) {
        my $perlc = new_perlc($lib_dir);
        $perlc->process_plugin( 'App::perlc::Plugin::SortShuffle', $seed );
        push @{ $perlc->plugins }, plugin_with_config( 'Local::TestPlugin', 'first_pkg=Z10' );

        is( pkgs_to_compile_check($perlc)->[0], 'Z10', "seed $seed: the plugin at 0 still puts its package first" );
    }
};

subtest 'process_plugin reuses the instance' => sub {
    plan 3;

    my $perlc = new_perlc($lib_dir);

    my $first = $perlc->process_plugin( 'App::perlc::Plugin::Ignore', 'A' );
    my $again = $perlc->process_plugin( 'App::perlc::Plugin::Ignore', 'B' );

    ref_is( $first, $again, 'same singleton' );
    is( $first->config,              [qw(A B)], 'config accumulates' );
    is( scalar @{ $perlc->plugins }, 1,         'added once' );
};

# pkgs $perlc compile checks, in order
sub pkgs_to_compile_check {
    my ($perlc) = @_;

    my @pkgs_to_compile_check = map { $_->pkg } $perlc->packages_to_compile_check;

    return \@pkgs_to_compile_check;
}

# New $plugin_class instance, each of @config added, as for one --plugin each;
# its own instance, so a build can have several of one class
sub plugin_with_config {
    my ( $plugin_class, @config ) = @_;

    my $plugin = $plugin_class->new;

    for my $config_string (@config) {
        $plugin->build_add_config($config_string);
    }

    return $plugin;
}

# Plugin sorting first_pkg first, at build_sort_priority, each an optional
# config NAME=value
package Local::TestPlugin;

use Carp qw(confess);

use parent -norequire, 'App::perlc::Plugin';

sub on_build_setup {
    my $self = shift;

    my %setting = map { split /=/, $_, 2 } @{ $self->config };

    $self->{first_pkg}           = delete $setting{first_pkg}           // '';
    $self->{build_sort_priority} = delete $setting{build_sort_priority} // 0;

    confess "Unrecognized settings: @{[ keys %setting ]}" if keys %setting;

    return;
}

sub build_sort_priority {
    my $self = shift;

    return $self->{build_sort_priority};
}

sub on_build_sort {
    my ( $self, $relative_file_a, $relative_file_b ) = @_;

    my $first_pkg = $self->{first_pkg};

    my $first_pkg_cmp = ( $relative_file_b->pkg eq $first_pkg ) <=> ( $relative_file_a->pkg eq $first_pkg );

    return $first_pkg_cmp;
}

# Plugin leaving out each config, a package
package Local::FilterPlugin;    ## no critic (ProhibitMultiplePackages) test plugin, beside the others

use List::Util qw(none);

use parent -norequire, 'App::perlc::Plugin';

sub on_build_filter {
    my ( $self, $relative_file ) = @_;

    my $is_kept = none { $_ eq $relative_file->pkg } @{ $self->config };

    return $is_kept;
}

# Plugin sorting packages in dirs with the fewest packages first, counted in
# on_build_sort_setup
package Local::FewestInDirFirstPlugin;    ## no critic (ProhibitMultiplePackages) test plugin, beside the others

use parent -norequire, 'App::perlc::Plugin';

sub on_build_sort_setup {
    my $self = shift;

    my %pkg_count_for_dir;

    for my $relative_file ( $self->build->relative_files ) {
        $pkg_count_for_dir{ $relative_file->dirname }++;
    }

    $self->{pkg_count_for_dir} = \%pkg_count_for_dir;

    return;
}

sub on_build_sort {
    my ( $self, $relative_file_a, $relative_file_b ) = @_;

    my $pkg_count_for_dir = $self->{pkg_count_for_dir};

    my $fewest_in_dir_cmp
        = $pkg_count_for_dir->{ $relative_file_a->dirname } <=> $pkg_count_for_dir->{ $relative_file_b->dirname };

    return $fewest_in_dir_cmp;
}
