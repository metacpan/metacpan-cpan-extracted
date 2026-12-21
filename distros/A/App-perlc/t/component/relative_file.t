#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 9;

use Capture::Tiny qw(capture_stdout);
use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Local::PerlcTest qw(
    make_lib_dir
    new_perlc
);

use App::perlc::RelativeFile;
use App::perlc::UsageError;

# Lib dir: Foo.pm, Foo/Bar.pm, Foo/Bazaar.pm, Foo/Baz/Qux.pm; so namespaces Foo:: and Foo::Baz::
my $lib_dir = make_lib_dir(
    {   'Foo.pm'         => "package Foo;\n1;\n",
        'Foo/Bar.pm'     => "package Foo::Bar;\n1;\n",
        'Foo/Bazaar.pm'  => "package Foo::Bazaar;\n1;\n",
        'Foo/Baz/Qux.pm' => "package Foo::Baz::Qux;\n1;\n",
    }
);

my $lib_path = $lib_dir->absolute;

new_perlc($lib_dir);

subtest 'new([invalid args])' => sub {
    my @cases = (
        {   args             => [],
            expected_message => 'one and only one value, file or pkg is required',
        },
        {   args             => [ pkg => undef ],
            expected_message => 'one and only one value, file or pkg is required',
        },
        {   args             => [ value => 'Foo' ],
            expected_message => 'option is required with value',
        },
        {   args             => [ value => 'Foo', pkg => 'Foo' ],
            expected_message => 'one and only one value, file or pkg is required',
        },
        {   args             => [ file => 'Foo.pm', pkg => 'Foo' ],
            expected_message => 'one and only one value, file or pkg is required',
        },
        {   args             => [ pkg => 'Foo', namespace => 1 ],
            expected_message => 'Unrecognized parameters: namespace',
        },
    );

    plan scalar @cases;

    confesses_like(%$_) for @cases;
};

subtest 'new(value => ?, ...)' => sub {
    my @cases = (
        {   args                  => [ option => '--test', value => 'Foo' ],
            expected_pkg          => 'Foo',
            expected_file         => 'Foo.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Foo.pm',
            expected_dirname      => '.',
        },
        {   args                  => [ option => '--test', value => 'Foo::Bar' ],
            expected_pkg          => 'Foo::Bar',
            expected_file         => 'Foo/Bar.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Bar.pm',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => 'Foo::' ],
            expected_pkg          => 'Foo::',
            expected_file         => 'Foo',
            expected_is_namespace => T(),
            expected_basename     => 'Foo',
            expected_dirname      => '.',
        },
        {   args                  => [ option => '--test', value => 'Foo::Baz::' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => 'Foo.pm' ],
            expected_pkg          => 'Foo',
            expected_file         => 'Foo.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Foo.pm',
            expected_dirname      => '.',
        },
        {   args                  => [ option => '--test', value => 'Foo/Bar.pm' ],
            expected_pkg          => 'Foo::Bar',
            expected_file         => 'Foo/Bar.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Bar.pm',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => 'Foo/' ],
            expected_pkg          => 'Foo::',
            expected_file         => 'Foo',
            expected_is_namespace => T(),
            expected_basename     => 'Foo',
            expected_dirname      => '.',
        },
        {   args                  => [ option => '--test', value => 'Foo/Baz' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => './Foo/Baz/' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => 'Foo//Bar.pm' ],
            expected_pkg          => 'Foo::Bar',
            expected_file         => 'Foo/Bar.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Bar.pm',
            expected_dirname      => 'Foo',
        },

        # is_namespace makes a package a namespace
        {   args                  => [ option => '--test', value => 'Foo::Baz', is_namespace => 1 ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ option => '--test', value => 'Foo/Baz', is_namespace => 1 ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
    );

    # A bad value is the user's: usage error naming the option, for perlc to print with the usage
    my @error_cases = (
        {   args             => [ option => '--ignore', value => 'Nope' ],
            expected_message => "--ignore Nope does not match anything in $lib_path",
        },

        # A package where only its namespace's dir exists: says how to name that
        {   args             => [ option => '--ignore', value => 'Foo::Baz' ],
            expected_message => "--ignore Foo::Baz does not match anything in $lib_path\n"
                . 'For the namespace, use Foo::Baz:: or Foo/Baz/',
        },

        # A path to a .pm names a file, so no hint
        {   args             => [ option => '--ignore', value => 'Foo/Baz.pm' ],
            expected_message => "--ignore Foo/Baz.pm does not match anything in $lib_path",
        },
        {   args             => [ option => '--ignore', value => '/etc/Foo.pm' ],
            expected_message => '--ignore path must be relative to the lib directory: /etc/Foo.pm',
        },
        {   args             => [ option => '--ignore', value => '../Foo.pm' ],
            expected_message => '--ignore path must be relative to the lib directory: ../Foo.pm',
        },
        {   args             => [ option => '--isolated-namespace', value => 'Foo.pm', is_namespace => 1 ],
            expected_message => '--isolated-namespace Foo.pm must be a namespace or directory, not a file',
        },
    );

    plan @cases + @error_cases;

    is_relative_file(%$_) for @cases;

    for my $error_case (@error_cases) {
        my $args             = delete $error_case->{args}             // confess 'args is required';
        my $expected_message = delete $error_case->{expected_message} // confess 'expected_message is required';

        confess "Unrecognized keys: @{[ keys %$error_case ]}" if keys %$error_case;

        my $error = dies { App::perlc::RelativeFile->new(@$args) };

        is( App::perlc::UsageError->caught($error) && "$error", $expected_message, "new(@$args): usage error" );
    }
};

subtest 'new(file => ?)' => sub {
    my @cases = (
        {   args                  => [ file => 'Foo.pm' ],
            expected_pkg          => 'Foo',
            expected_file         => 'Foo.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Foo.pm',
            expected_dirname      => '.',
        },
        {   args                  => [ file => 'Foo/Bar.pm' ],
            expected_pkg          => 'Foo::Bar',
            expected_file         => 'Foo/Bar.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Bar.pm',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ file => 'Foo' ],
            expected_pkg          => 'Foo::',
            expected_file         => 'Foo',
            expected_is_namespace => T(),
            expected_basename     => 'Foo',
            expected_dirname      => '.',
        },
        {   args                  => [ file => 'Foo/Baz' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ file => './Foo.pm' ],
            expected_pkg          => 'Foo',
            expected_file         => 'Foo.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Foo.pm',
            expected_dirname      => '.',
        },
        {   args                  => [ file => './Foo/Baz/' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
    );

    # A bad file is perlc's own: confesses
    my @error_cases = (
        {   args             => [ file => 'Nope.pm' ],
            expected_message => "pkg Nope (file Nope.pm) does not match anything in $lib_path",
        },
        {   args             => [ file => 'Foo/Bar' ],
            expected_message => "pkg Foo::Bar:: (file Foo/Bar) does not match anything in $lib_path",
        },
        {   args             => [ file => '/etc/Foo.pm' ],
            expected_message => "pkg ::etc::Foo (file /etc/Foo.pm) does not match anything in $lib_path",
        },
    );

    plan @cases + @error_cases;

    is_relative_file(%$_) for @cases;
    confesses_like(%$_)   for @error_cases;
};

subtest 'new(pkg => ?)' => sub {
    my @cases = (
        {   args                  => [ pkg => 'Foo' ],
            expected_pkg          => 'Foo',
            expected_file         => 'Foo.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Foo.pm',
            expected_dirname      => '.',
        },
        {   args                  => [ pkg => 'Foo::Bar' ],
            expected_pkg          => 'Foo::Bar',
            expected_file         => 'Foo/Bar.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Bar.pm',
            expected_dirname      => 'Foo',
        },
        {   args                  => [ pkg => 'Foo::' ],
            expected_pkg          => 'Foo::',
            expected_file         => 'Foo',
            expected_is_namespace => T(),
            expected_basename     => 'Foo',
            expected_dirname      => '.',
        },
        {   args                  => [ pkg => 'Foo::Baz::Qux' ],
            expected_pkg          => 'Foo::Baz::Qux',
            expected_file         => 'Foo/Baz/Qux.pm',
            expected_is_namespace => F(),
            expected_basename     => 'Qux.pm',
            expected_dirname      => 'Foo/Baz',
        },
        {   args                  => [ pkg => 'Foo::Baz::' ],
            expected_pkg          => 'Foo::Baz::',
            expected_file         => 'Foo/Baz',
            expected_is_namespace => T(),
            expected_basename     => 'Baz',
            expected_dirname      => 'Foo',
        },
    );

    # A bad pkg is perlc's own: confesses
    my @error_cases = (
        {   args             => [ pkg => 'Nope' ],
            expected_message => "pkg Nope (file Nope.pm) does not match anything in $lib_path",
        },
        {   args             => [ pkg => 'Foo::Bar::' ],
            expected_message => "pkg Foo::Bar:: (file Foo/Bar) does not match anything in $lib_path",
        },
        {   args             => [ pkg => 'Foo-Bar' ],
            expected_message => "pkg Foo-Bar (file Foo-Bar.pm) does not match anything in $lib_path",
        },
    );

    plan @cases + @error_cases;

    is_relative_file(%$_) for @cases;
    confesses_like(%$_)   for @error_cases;
};

subtest full_path => sub {
    plan 2;

    is( App::perlc::RelativeFile->new( pkg => 'Foo::Bar' )->full_path,   "$lib_path/Foo/Bar.pm", 'package: its file' );
    is( App::perlc::RelativeFile->new( pkg => 'Foo::Baz::' )->full_path, "$lib_path/Foo/Baz",    'namespace: its dir' );
};

subtest 'is_valid_pkg' => sub {
    plan 2;

    ok( App::perlc::RelativeFile->new( pkg => 'Foo::Bar' )->is_valid_pkg, 'package' );
    ok( App::perlc::RelativeFile->new( pkg => 'Foo::' )->is_valid_pkg,    'namespace' );
};

subtest namespaces => sub {
    my @cases = (
        {   pkg                 => 'Foo',
            expected_namespaces => [],
        },
        {   pkg                 => 'Foo::',
            expected_namespaces => [],
        },
        {   pkg                 => 'Foo::Bar',
            expected_namespaces => ['Foo::'],
        },
        {   pkg                 => 'Foo::Baz::',
            expected_namespaces => ['Foo::'],
        },
        {   pkg                 => 'Foo::Baz::Qux',
            expected_namespaces => [ 'Foo::', 'Foo::Baz::' ],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $pkg                 = delete $case->{pkg}                 // confess 'pkg is required';
        my $expected_namespaces = delete $case->{expected_namespaces} // confess 'expected_namespaces is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my @expected_relative_files;

        for my $expected_pkg (@$expected_namespaces) {
            push @expected_relative_files, object {
                prop blessed => 'App::perlc::RelativeFile';
                call pkg => $expected_pkg;
            };
        }

        is( [ App::perlc::RelativeFile->new( pkg => $pkg )->namespaces ], \@expected_relative_files, $pkg );
    }
};

subtest subsumes => sub {
    my @cases = (
        {   pkg      => 'Foo::',
            other    => 'Foo::',
            expected => T(),
        },
        {   pkg      => 'Foo::',
            other    => 'Foo::Bar',
            expected => T(),
        },
        {   pkg      => 'Foo::',
            other    => 'Foo::Baz::',
            expected => T(),
        },
        {   pkg      => 'Foo::',
            other    => 'Foo::Baz::Qux',
            expected => T(),
        },
        {   pkg      => 'Foo',
            other    => 'Foo',
            expected => T(),
        },

        # Foo.pm and Foo/ are apart
        {   pkg      => 'Foo::',
            other    => 'Foo',
            expected => F(),
        },
        {   pkg      => 'Foo',
            other    => 'Foo::',
            expected => F(),
        },
        {   pkg      => 'Foo',
            other    => 'Foo::Bar',
            expected => F(),
        },

        # Nor what is above, beside, or only starts the same
        {   pkg      => 'Foo::Baz::',
            other    => 'Foo::',
            expected => F(),
        },
        {   pkg      => 'Foo::Baz::',
            other    => 'Foo::Bar',
            expected => F(),
        },
        {   pkg      => 'Foo::Baz::',
            other    => 'Foo::Bazaar',
            expected => F(),
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $pkg      = delete $case->{pkg}      // confess 'pkg is required';
        my $other    = delete $case->{other}    // confess 'other is required';
        my $expected = delete $case->{expected} // confess 'expected is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $relative_file       = App::perlc::RelativeFile->new( pkg => $pkg );
        my $other_relative_file = App::perlc::RelativeFile->new( pkg => $other );

        is( $relative_file->subsumes($other_relative_file), $expected, "$pkg and $other" );
    }
};

# Generated generated script loads it, so it must not bring in perlc's Moose
subtest 'loads without Moose' => sub {
    plan 1;

    my $loaded_files = capture_stdout {
        system $^X, "-I$Bin/../../lib", '-MApp::perlc::RelativeFile', '-e', 'print map {"$_\n"} sort keys %INC';
    };

    unlike( $loaded_files, qr/^Moose[.]pm$/m, 'Moose is not loaded' );
};

# One test: RelativeFile from args has the expected values, and exists
sub is_relative_file {
    my %args = @_;

    my $args                  = delete $args{args}                  // confess 'args is required';
    my $expected_pkg          = delete $args{expected_pkg}          // confess 'expected_pkg is required';
    my $expected_file         = delete $args{expected_file}         // confess 'expected_file is required';
    my $expected_is_namespace = delete $args{expected_is_namespace} // confess 'expected_is_namespace is required';
    my $expected_basename     = delete $args{expected_basename}     // confess 'expected_basename is required';
    my $expected_dirname      = delete $args{expected_dirname}      // confess 'expected_dirname is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    is( App::perlc::RelativeFile->new(@$args),
        object {
            call pkg          => $expected_pkg;
            call file         => $expected_file;
            call is_namespace => $expected_is_namespace;
            call basename     => $expected_basename;
            call dirname      => $expected_dirname;
            call exists       => T();
        },
        "new(@$args)",
      );

    return;
}

# One test: RelativeFile from args confesses expected_message, first line only
sub confesses_like {
    my %args = @_;

    my $args             = delete $args{args}             // confess 'args is required';
    my $expected_message = delete $args{expected_message} // confess 'expected_message is required';

    confess "Unrecognized parameters: @{[ keys %args ]}" if keys %args;

    my $error     = dies { App::perlc::RelativeFile->new(@$args) };
    my ($message) = split /\n/, $error // '';

    my $args_name = join ' ', map { $_ // 'undef' } @$args;

    like( $message, qr/\A\Q$expected_message\E[ ]at[ ]/x, "new($args_name): confesses" );

    return;
}
