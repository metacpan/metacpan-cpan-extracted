#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 7;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::LibEntry;

use Local::PerlcTest qw(
    skip_reason_for_symlinks
    temp_dir
);

# Each lib dir made from a list of its files

subtest 'what an entry is, from its pkg' => sub {
    my $lib_dir = temp_dir('lib');

    my @cases = (
        {   pkg          => '',
            is_lib_dir   => 1,
            is_namespace => 1,
            name         => '',
            file         => '.',
            path         => "$lib_dir",
        },
        {   pkg          => 'Foo::',
            is_lib_dir   => 0,
            is_namespace => 1,
            name         => 'Foo',
            file         => 'Foo',
            path         => "$lib_dir/Foo",
        },
        {   pkg          => 'Foo::Bar',
            is_lib_dir   => 0,
            is_namespace => 0,
            name         => 'Foo::Bar',
            file         => 'Foo/Bar.pm',
            path         => "$lib_dir/Foo/Bar.pm",
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $pkg          = delete $case->{pkg}          // confess 'pkg is required';
        my $is_lib_dir   = delete $case->{is_lib_dir}   // confess 'is_lib_dir is required';
        my $is_namespace = delete $case->{is_namespace} // confess 'is_namespace is required';
        my $name         = delete $case->{name}         // confess 'name is required';
        my $file         = delete $case->{file}         // confess 'file is required';
        my $path         = delete $case->{path}         // confess 'path is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $entry = App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => $pkg );

        is( {   is_lib_dir   => $entry->is_lib_dir   ? 1 : 0,
                is_namespace => $entry->is_namespace ? 1 : 0,
                is_package   => $entry->is_package   ? 1 : 0,
                name         => $entry->name,
                file         => $entry->file,
                path         => $entry->path->stringify,
            },
            {   is_lib_dir   => $is_lib_dir,
                is_namespace => $is_namespace,
                is_package   => $is_namespace ? 0 : 1,
                name         => $name,
                file         => $file,
                path         => $path,
            },
            "pkg '$pkg'"
          );
    }
};

subtest 'a pkg that is not a package or namespace' => sub {
    my @pkgs = ( 'Foo-Bar', '::Foo', 'Foo:::', 'Foo::::', 'Foo/Bar' );

    plan scalar @pkgs;

    my $lib_dir = temp_dir('lib');

    for my $pkg (@pkgs) {
        my ($message) = split /\n/, dies { App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => $pkg ) };

        like( $message, qr/\Apkg '\Q$pkg\E' is not a package or namespace at /, "'$pkg' dies" );
    }
};

subtest exists => sub {
    my $lib_dir = make_lib_dir( 'Foo.pm', 'Bar/Baz.pm' );

    my @cases = (
        {   test_name       => 'the lib dir',
            pkg             => '',
            expected_exists => 1,
        },
        {   test_name       => 'a package with its .pm',
            pkg             => 'Foo',
            expected_exists => 1,
        },
        {   test_name       => 'a namespace with its dir',
            pkg             => 'Bar::',
            expected_exists => 1,
        },
        {   test_name       => 'a package without its .pm',
            pkg             => 'Bar',
            expected_exists => 0,
        },
        {   test_name       => 'a namespace without its dir',
            pkg             => 'Foo::',
            expected_exists => 0,
        },
        {   test_name       => 'a package in a namespace',
            pkg             => 'Bar::Baz',
            expected_exists => 1,
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $test_name       = delete $case->{test_name}       // confess 'test_name is required';
        my $pkg             = delete $case->{pkg}             // confess 'pkg is required';
        my $expected_exists = delete $case->{expected_exists} // confess 'expected_exists is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $entry = App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => $pkg );

        is( $entry->exists ? 1 : 0, $expected_exists, $test_name );
    }
};

subtest children => sub {
    plan 7;

    my $lib_dir
        = make_lib_dir( 'Foo.pm', 'Foo/Bar.pm', 'Bar.pm', 'Baz/notes.txt', 'notes.txt', 'not-a-package/X.pm', 'Qux.pm.orig' );

    my $lib = App::perlc::LibEntry->new( lib_dir => $lib_dir );

    is( [ map { $_->pkg } $lib->children ],
        [ 'Bar', 'Baz::', 'Foo', 'Foo::' ],
        'of the lib dir: sorted by name, a package before its namespace, only names of packages'
      );
    is( [ map { $_->pkg } App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => 'Foo::' )->children ],
        ['Foo::Bar'], 'of a namespace: named in full' );
    is( [ App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => 'Baz::' )->children ], [], 'none without packages' );

    is( [ map { $_->pkg } $lib->children( is_or_contains_package => 1 ) ],
        [ 'Bar', 'Foo', 'Foo::' ],
        'is_or_contains_package: only packages, and namespaces with one beneath'
      );
    is( [ map { $_->pkg } $lib->children( unique_name => 1 ) ],
        [ 'Bar', 'Baz::', 'Foo' ],
        'unique_name: one per name, the package over its namespace'
      );

    my ($unrecognized) = split /\n/, dies { $lib->children( unique => 1 ) };
    like( $unrecognized, qr/\AUnrecognized parameters: unique at /, 'an unrecognized option dies' );

    my ($message) = split /\n/, dies { App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => 'Foo' )->children };
    like( $message, qr/\Achildren of package 'Foo' at /, 'a package has none, so asking dies' );
};

subtest contains_package => sub {
    my @cases = (
        {   test_name                 => 'a package of its own',
            files                     => ['Foo.pm'],
            expected_contains_package => 1,
        },
        {   test_name                 => 'one deep beneath it',
            files                     => ['Foo/Bar/Baz.pm'],
            expected_contains_package => 1,
        },
        {   test_name                 => 'only other files',
            files                     => [ 'notes.txt', 'Foo/notes.txt' ],
            expected_contains_package => 0,
        },
        {   test_name                 => 'a .pm only beneath a dir not named as a package',
            files                     => ['not-a-package/X.pm'],
            expected_contains_package => 0,
        },
        {   test_name                 => 'nothing',
            files                     => [],
            expected_contains_package => 0,
        },
    );

    plan @cases + 1;

    for my $case (@cases) {
        my $test_name                 = delete $case->{test_name} // confess 'test_name is required';
        my $files                     = delete $case->{files}     // confess 'files is required';
        my $expected_contains_package = delete $case->{expected_contains_package}
            // confess 'expected_contains_package is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $lib = App::perlc::LibEntry->new( lib_dir => make_lib_dir(@$files) );

        is( $lib->contains_package ? 1 : 0, $expected_contains_package, $test_name );
    }

    my $lib_dir   = make_lib_dir('Foo.pm');
    my ($message) = split /\n/, dies { App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => 'Foo' )->contains_package };
    like( $message, qr/\Acontains_package of package 'Foo' at /, 'asking a package dies' );
};

subtest 'symlinks: followed, as perl does, but never round a loop' => sub {
    if ( my $skip_reason = skip_reason_for_symlinks() ) {
        plan skip_all => $skip_reason;
    }

    # Each lib dir: Foo/Baz.pm, plus any files.  Outside, beside it: real/Bar.pm.
    # Links relative to lib dir.
    my @cases = (
        {   name     => 'a symlinked .pm is a package',
            links    => { 'Qux.pm' => '../real/Bar.pm' },
            expected => [ 'Foo::', 'Foo::Baz', 'Qux' ],
        },
        {   name     => 'a symlinked dir is a namespace, with its packages',
            links    => { 'Linked' => '../real' },
            expected => [ 'Foo::', 'Foo::Baz', 'Linked::', 'Linked::Bar' ],
        },
        {   name     => 'two links to one dir are two namespaces, not a loop',
            links    => { 'Linked' => '../real', 'Again' => '../real' },
            expected => [ 'Again::', 'Again::Bar', 'Foo::', 'Foo::Baz', 'Linked::', 'Linked::Bar' ],
        },
        {   name     => 'a link to its own dir is not followed',
            links    => { 'Foo/Self' => '.' },
            expected => [ 'Foo::', 'Foo::Baz' ],
        },
        {   name     => 'a link to the lib dir is not followed',
            links    => { 'Foo/Up' => '..' },
            expected => [ 'Foo::', 'Foo::Baz' ],
        },
        {   name     => 'a link above the lib dir is followed, but not back into the lib dir',
            links    => { 'Foo/Out' => '../..' },
            expected => [ 'Foo::', 'Foo::Baz', 'Foo::Out::', 'Foo::Out::real::', 'Foo::Out::real::Bar' ],
        },
        {   name     => 'a ring of links through sibling dirs is followed once round, from each',
            files    => [ 'Bar/Bar.pm', 'Qux/Qux.pm' ],
            links    => { 'Foo/FooX' => '../Bar', 'Bar/BarX' => '../Qux', 'Qux/QuxX' => '../Foo' },
            expected => [
                qw(Bar:: Bar::Bar Bar::BarX:: Bar::BarX::Qux Bar::BarX::QuxX:: Bar::BarX::QuxX::Baz),
                qw(Foo:: Foo::Baz Foo::FooX:: Foo::FooX::Bar Foo::FooX::BarX:: Foo::FooX::BarX::Qux),
                qw(Qux:: Qux::Qux Qux::QuxX:: Qux::QuxX::Baz Qux::QuxX::FooX:: Qux::QuxX::FooX::Bar),
            ],
        },
    );

    plan @cases + 2;

    for my $case (@cases) {
        my $name     = delete $case->{name}     // confess 'name is required';
        my $links    = delete $case->{links}    // confess 'links is required';
        my $files    = delete $case->{files}    // [];
        my $expected = delete $case->{expected} // confess 'expected is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $lib_dir = make_linked_lib_dir( $links, @$files );
        my $lib     = App::perlc::LibEntry->new( lib_dir => $lib_dir );

        is( [ pkgs_beneath($lib) ], $expected, $name );
    }

    my $looped = make_lib_dir();
    $looped->child('A')->mkdir;
    symlink '..', $looped->child( 'A', 'Up' );

    is( App::perlc::LibEntry->new( lib_dir => $looped )->contains_package ? 1 : 0,
        0, 'contains_package: no package round a loop' );

    my $linked_lib = App::perlc::LibEntry->new( lib_dir => make_linked_lib_dir( { 'Linked' => '../real', 'Foo/Up' => '..' } ) );

    is( [ map { $_->pkg } $linked_lib->all_packages ],
        [ 'Foo::Baz', 'Linked::Bar' ],
        'all_packages: links followed, but not round a loop'
      );
};

subtest all_packages => sub {
    my @cases = (
        {   test_name     => 'of the lib dir: packages at every depth, no namespaces',
            files         => [ 'Foo.pm', 'Foo/Bar.pm', 'Foo/Baz/Qux.pm', 'Zed.pm', 'Zed/Two.pm', 'notes.txt' ],
            expected_pkgs => [ 'Foo',    'Foo::Bar',   'Foo::Baz::Qux',  'Zed',    'Zed::Two' ],
        },
        {   test_name     => 'of a namespace: only those beneath it',
            files         => [ 'Foo.pm', 'Foo/Bar.pm', 'Foo/Baz/Qux.pm', 'Zed.pm' ],
            pkg           => 'Foo::',
            expected_pkgs => [ 'Foo::Bar', 'Foo::Baz::Qux' ],
        },
        {   test_name     => 'none beneath namespaces without packages',
            files         => [ 'Foo/notes.txt', 'Foo/Bar/notes.txt', 'not-a-package/X.pm' ],
            expected_pkgs => [],
        },
    );

    plan @cases + 1;

    for my $case (@cases) {
        my $test_name     = delete $case->{test_name}     // confess 'test_name is required';
        my $files         = delete $case->{files}         // confess 'files is required';
        my $pkg           = delete $case->{pkg}           // '';
        my $expected_pkgs = delete $case->{expected_pkgs} // confess 'expected_pkgs is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $namespace = App::perlc::LibEntry->new( lib_dir => make_lib_dir(@$files), pkg => $pkg );

        is( [ map { $_->pkg } $namespace->all_packages ], $expected_pkgs, $test_name );
    }

    my $lib_dir   = make_lib_dir('Foo.pm');
    my ($message) = split /\n/, dies { App::perlc::LibEntry->new( lib_dir => $lib_dir, pkg => 'Foo' )->all_packages };
    like( $message, qr/\Aall_packages of package 'Foo' at /, 'a package has none beneath it, so asking dies' );
};

# A new lib dir holding @files
sub make_lib_dir {
    my @files = @_;

    my $lib_dir = temp_dir('lib');

    for my $file (@files) {
        $lib_dir->child($file)->touchpath->spew_utf8("1;\n");
    }

    return $lib_dir;
}

# New lib dir, in own parent: lib/Foo/Baz.pm, @files; beside it real/Bar.pm.
# $links: link path in lib => target.
sub make_linked_lib_dir {
    my ( $links, @files ) = @_;

    my $root    = temp_dir('links');
    my $lib_dir = $root->child('lib');

    for my $file ( 'lib/Foo/Baz.pm', 'real/Bar.pm' ) {
        $root->child($file)->touchpath->spew_utf8("1;\n");
    }

    for my $file (@files) {
        $lib_dir->child($file)->touchpath->spew_utf8("1;\n");
    }

    for my $link ( sort keys %$links ) {
        symlink $links->{$link}, $lib_dir->child($link)
            or die "Unable to link $link to $links->{$link}: $!";
    }

    return $lib_dir;
}

# pkg of every entry beneath $namespace, each namespace before what is in it
sub pkgs_beneath {
    my ($namespace) = @_;

    my @pkgs = map { ( $_->pkg, $_->is_namespace ? pkgs_beneath($_) : () ) } $namespace->children;

    return @pkgs;
}
