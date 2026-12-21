#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 2;

use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::LibEntry;

use Local::PerlcTest qw(temp_dir);

# Namespaces in a lib dir; each case is its files
subtest namespaces => sub {
    my @cases = (
        {   name     => 'a top level package',
            files    => ['Foo.pm'],
            expected => ['Foo'],
        },
        {   name     => 'a directory without a package of its own, holding a single namespace, is followed down',
            files    => [ 'App/perlc.pm', 'App/perlc/CLI.pm' ],
            expected => ['App::perlc'],
        },
        {   name     => 'through every level that holds a single namespace',
            files    => [ 'Company/Team/Tool/Run.pm', 'Company/Team/Tool/Stop.pm' ],
            expected => ['Company::Team::Tool'],
        },
        {   name     => 'but not past a package of its own',
            files    => [ 'Foo.pm', 'Foo/Bar.pm' ],
            expected => ['Foo'],
        },
        {   name     => 'nor a directory holding several namespaces',
            files    => [ 'App/perlc.pm', 'App/Ack.pm' ],
            expected => ['App'],
        },
        {   name     => 'each top level namespace separately',
            files    => [ 'Foo/Thing.pm',   'Bar/Baz/Quux.pm', 'Bar/Baz/Quux/More.pm' ],
            expected => [ 'Bar::Baz::Quux', 'Foo::Thing' ],
        },
        {   name     => 'a directory without a module beneath it does not count',
            files    => [ 'App/perlc.pm', 'App/notes/todo.txt', 'auto/App/perlc/.packlist' ],
            expected => ['App::perlc'],
        },
        {   name     => 'nor one whose modules are only beneath a directory not named as a package',
            files    => [ 'App/perlc.pm', 'Foo/not-a-package/X.pm' ],
            expected => ['App::perlc'],
        },
        {   name     => 'only .pm files and directories named as packages count',
            files    => [ 'Foo.pm', 'notes.txt', '.perlcrc', 'not-a-package/X.pm', 'Bar.pm.orig' ],
            expected => ['Foo'],
        },
        {   name     => 'none in an empty directory',
            files    => [],
            expected => [],
        },

        # as_finely_as: named as finely as the namespaces given
        {   name         => 'as_finely_as: into a namespace holding one given, beside others',
            files        => [ 'App/perlc.pm', 'App/perlc/CLI.pm', 'App/Ack.pm', 'Moose.pm' ],
            as_finely_as => ['App::perlc'],
            expected     => [ 'App::Ack', 'App::perlc', 'Moose' ],
        },
        {   name         => 'as_finely_as: not past a namespace given',
            files        => [ 'Company/Team/Tool/Run.pm', 'Company/Team/Tool/Stop.pm' ],
            as_finely_as => ['Company::Team'],
            expected     => ['Company::Team'],
        },
        {   name         => 'as_finely_as: a namespace given that is not there changes nothing',
            files        => [ 'App/perlc.pm', 'App/Ack.pm' ],
            as_finely_as => ['Old::Gone'],
            expected     => ['App'],
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $name         = delete $case->{name}     // confess 'name is required';
        my $files        = delete $case->{files}    // confess 'files is required';
        my $expected     = delete $case->{expected} // confess 'expected is required';
        my $as_finely_as = delete $case->{as_finely_as};

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my $lib = App::perlc::LibEntry->new( lib_dir => make_lib_dir(@$files) );

        my @args = $as_finely_as ? ( as_finely_as => $as_finely_as ) : ();

        is( [ $lib->namespaces(@args) ], $expected, $name );
    }
};

subtest lib_dirs_sharing_namespaces => sub {
    my @cases = (
        {   name     => 'a lib dir with the same namespace is included',
            of       => ['Foo.pm'],
            among    => [ ['Foo.pm'] ],
            expected => [0],
        },
        {   name     => 'one with another namespace is left out',
            of       => ['Foo.pm'],
            among    => [ ['Bar.pm'] ],
            expected => [],
        },
        {   name     => 'one namespace in common is enough',
            of       => [ 'Foo.pm', 'Bar.pm' ],
            among    => [ [ 'Bar.pm', 'Baz.pm' ] ],
            expected => [0],
        },
        {   name     => 'namespaces match exactly, not by containing one another',
            of       => [ 'App/perlc.pm', 'App/Ack.pm' ],
            among    => [ ['App/perlc.pm'] ],
            expected => [],
        },
        {   name     => 'those sharing a namespace, in their order among the others',
            of       => ['Foo.pm'],
            among    => [ ['Foo.pm'], ['Bar.pm'], [ 'Foo.pm', 'Baz.pm' ] ],
            expected => [ 0, 2 ],
        },
        {   name     => 'none from a lib dir without modules',
            of       => [],
            among    => [ ['Foo.pm'] ],
            expected => [],
        },
        {   name     => 'none among none',
            of       => ['Foo.pm'],
            among    => [],
            expected => [],
        },
    );

    plan @cases + 2;

    for my $case (@cases) {
        my $name        = delete $case->{name}     // confess 'name is required';
        my $of_files    = delete $case->{of}       // confess 'of is required';
        my $among_files = delete $case->{among}    // confess 'among is required';
        my $expected    = delete $case->{expected} // confess 'expected is required';

        confess "Unrecognized keys: @{[ keys %$case ]}" if keys %$case;

        my ( $of, @among ) = map { make_lib_dir(@$_) } $of_files, @$among_files;

        my $lib = App::perlc::LibEntry->new( lib_dir => $of );

        is( [ $lib->lib_dirs_sharing_namespaces( among => \@among ) ], [ @among[@$expected] ], $name );
    }

    my $lib = App::perlc::LibEntry->new( lib_dir => make_lib_dir() );

    like( dies { $lib->lib_dirs_sharing_namespaces() }, qr/\Aamong is required /, 'among is required' );
    like(
        dies { $lib->lib_dirs_sharing_namespaces( among => [], from => [] ) },
        qr/\AUnrecognized parameters: from /,
        'other parameters die'
    );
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
