#!/usr/bin/env perl

use strict;
use warnings;

## no critic (ProhibitEscapedCharacters) characters and bytes given by number, as they are what is tested

use Test2::V0;

plan 8;

use File::Spec ();
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);

use Local::NamedArgs;
use Local::PerlcTest qw(
    skip_reason_for_making_symlinks
    temp_dir
);

subtest 'path(...)' => sub {
    my @cases = (
        { test_name => 'one part',               parts => ['lib'],                    expected => 'lib' },
        { test_name => 'several parts',          parts => [ 'lib', 'Foo', 'Bar.pm' ], expected => 'lib/Foo/Bar.pm' },
        { test_name => 'a trailing /',           parts => ['lib/'],                   expected => 'lib' },
        { test_name => 'doubled / and a .',      parts => ['./lib//Foo/./Bar.pm'],    expected => 'lib/Foo/Bar.pm' },
        { test_name => 'the cwd',                parts => ['.'],                      expected => '.' },
        { test_name => 'a part in the root dir', parts => [ '/', 'lib' ],             expected => '/lib' },
        { test_name => 'another path',           parts => [ path('lib'), 'Foo' ],     expected => 'lib/Foo' },
        { test_name => '~ not at the start',     parts => ['lib/~'],                  expected => 'lib/~' },
        { test_name => '~ in a later part',      parts => [ 'lib', '~' ],             expected => 'lib/~' },
        { test_name => 'a file named ~',         parts => ['./~'],                    expected => './~' },
    );

    plan 1 + @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $parts     = $args->get_r('parts');
        my $expected  = $args->get_r('expected');

        $args->done;

        is( path(@$parts)->stringify, $expected, $test_name );
    }

    my ($message) = split /\n/, dies { path( 'lib', '' ) };
    like( $message, qr/\Aevery[ ]part[ ]of[ ]a[ ]path[ ]must[ ]have[ ]a[ ]length/x, 'an empty part dies' );
};

subtest '~ at the start is a home dir' => sub {
    plan 3;

    local $ENV{HOME} = temp_dir('home')->stringify;

    is( path('~')->stringify,     $ENV{HOME},       'alone' );
    is( path('~/lib')->stringify, "$ENV{HOME}/lib", 'and a path in it' );

    # Its string read as ~ would be the home dir
    my $named_tilde = path('.')->child('~');
    is( path("$named_tilde")->stringify, './~', 'but not from the string of a file named ~' );
};

subtest 'parent($levels)' => sub {
    my @cases = (
        { path => 'lib/Foo/Bar.pm', levels => 1, expected => 'lib/Foo' },
        { path => 'lib/Foo/Bar.pm', levels => 2, expected => 'lib' },
        { path => 'lib/Foo/Bar.pm', levels => 3, expected => '.' },
        { path => 'lib',            levels => 1, expected => '.' },
        { path => '.',              levels => 1, expected => '..' },
        { path => '..',             levels => 1, expected => '../..' },
        { path => '../lib',         levels => 1, expected => '..' },
        { path => '../lib/Foo.pm',  levels => 3, expected => '../..' },
        { path => 'lib/..foo',      levels => 1, expected => 'lib' },
        { path => '/lib',           levels => 1, expected => '/' },
        { path => '/',              levels => 1, expected => '/' },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args     = Local::NamedArgs->new(%$case);
        my $path     = $args->get_r('path');
        my $levels   = $args->get_r('levels');
        my $expected = $args->get_r('expected');

        $args->done;

        is( path($path)->parent($levels)->stringify, $expected, "$path, $levels up" );
    }
};

subtest 'basename, sibling and is_rootdir' => sub {
    plan 6;

    is( path('lib/Foo.pm')->basename,                     'Foo.pm',     'basename' );
    is( path( File::Spec->rootdir )->basename,            '',           'basename of the root dir' );
    is( path('lib/Foo.pm')->sibling('Bar.pm')->stringify, 'lib/Bar.pm', 'sibling' );

    ok( path( File::Spec->rootdir )->is_rootdir,              'the root dir' );
    ok( !path( File::Spec->rootdir )->child('a')->is_rootdir, 'a dir in it is not' );
    ok( !path('.')->is_rootdir,                               'the cwd is not' );
};

subtest 'absolute, relative and realpath' => sub {
    plan 6;

    my $dir = temp_dir('absolute');
    my $cwd = App::perlc::Path->cwd;

    is( path('lib')->absolute->stringify,                   "$cwd/lib", 'absolute, from the cwd' );
    is( path("$cwd/lib")->absolute->stringify,              "$cwd/lib", 'absolute already' );
    is( path("$cwd/lib")->relative->stringify,              'lib',      'relative to the cwd' );
    is( $dir->child( 'a', 'b' )->relative($dir)->stringify, 'a/b',      'relative to a dir' );

    my $missing = $dir->child( 'missing', 'dir' );
    like(
        dies { $missing->realpath },
        qr/\ACould[ ]not[ ]find[ ]the[ ]real[ ]path[ ]of[ ]\Q$missing\E:/x,
        'realpath of nothing dies'
    );

    # On Windows too, though Cwd's realpath alone doesn't follow a link to a dir there
    subtest 'realpath follows symlinks' => sub {
        if ( my $skip_reason = skip_reason_for_making_symlinks() ) {
            skip_all $skip_reason;
        }

        plan 5;

        my $target = $dir->child( 'target', 'inner' )->mkdir;
        $dir->child( 'other', 'dir' )->mkdir;

        my %target_for_link = (
            absolute => "$target",
            up       => '..',
            other    => '../../other',
            one      => 'two',
            two      => 'one',
        );

        for my $link ( sort keys %target_for_link ) {
            symlink $target_for_link{$link}, $target->child($link) or die "Unable to link $link: $!";
        }

        is( $target->child('absolute')->realpath->stringify, $target->realpath->stringify,         'to a dir' );
        is( $target->child('up')->realpath->stringify,       $target->parent->realpath->stringify, 'to the dir above' );

        is( $target->child( 'up', 'inner' )->realpath->stringify,
            $target->realpath->stringify,
            'to a dir reached through a link'
          );

        # From the link's own path, it would be target/inner/target, which isn't there
        symlink '../target', $dir->child( 'other', 'back' ) or die "Unable to link back: $!";
        is( $target->child( 'other', 'back' )->realpath->stringify,
            $target->parent->realpath->stringify,
            'a relative link reached through a link, from its real dir'
          );

        my $loop = $target->child('one');
        is( dies { $loop->realpath }, "Could not find the real path of $loop: its symlinks loop\n", 'dies on a loop' );
    };
};

subtest 'what is there' => sub {
    plan 12;

    my $dir  = temp_dir('children');
    my $file = $dir->child( 'New', 'Dir', 'Foo.pm' )->touchpath;
    $dir->child('.hidden')->touchpath;

    ok( $file->exists,              'touchpath makes the file and the dirs above it' );
    ok( $file->is_file,             'is_file' );
    ok( !$file->is_dir,             'a file is not a dir' );
    ok( $file->parent->is_dir,      'is_dir' );
    ok( !$file->parent->is_file,    'a dir is not a file' );
    ok( !$dir->child('No')->exists, 'nothing there' );

    is( [ sort map { $_->stringify } $dir->children ],     [ "$dir/.hidden", "$dir/New" ], 'children, dotfiles too' );
    is( [ map { $_->stringify } $dir->children(qr/\AN/) ], ["$dir/New"],                   'children with matching names' );

    my $missing = $dir->child('missing');
    like( dies { $missing->children }, qr/\ACould[ ]not[ ]read[ ]\Q$missing\E:[ ]/x, 'children of nothing dies' );

    $file->remove;
    ok( !$file->exists,          'remove' );
    ok( lives { $file->remove }, 'which is fine if it is gone already' );

    $dir->child('New')->remove_tree;
    ok( !$dir->child('New')->exists, 'remove_tree' );
};

subtest 'reading and writing' => sub {
    plan 13;

    my $dir  = temp_dir('content');
    my $file = $dir->child('file');

    # Not ascii or latin-1, so wrong encoding shows
    my $text  = "caf\x{e9} \x{263a}\nline 2\n";
    my $bytes = "caf\xc3\xa9 \xe2\x98\xba\nline 2\n";

    is( $file->spew_utf8($text)->stringify, "$file", 'spew_utf8 returns the path' );
    is( $file->slurp_utf8,                  $text,   'slurp_utf8 reads the text written' );
    is( $file->slurp_raw,                   $bytes,  'as utf-8, with no added line endings' );

    $file->spew_raw("short\r\nlast");
    is( $file->slurp_raw,                       "short\r\nlast", 'spew_raw replaces it, as given' );
    is( [ $file->lines_raw ],                   [ "short\r\n", 'last' ], 'lines_raw' );
    is( [ $file->lines_raw( { chomp => 1 } ) ], [ 'short',     'last' ], 'chomp takes off either line ending' );

    $file->spew_utf8("a\n\n\x{263a}\n");
    is( [ $file->lines_utf8( { chomp => 1 } ) ], [ 'a', '', "\x{263a}" ], 'lines_utf8 keeps empty lines' );

    my $fh = $file->openw;
    print {$fh} 'opened';
    close $fh or die "close: $!";
    is( $file->slurp_raw, 'opened', 'openw' );

    my $copy = $file->copy( $dir->child('copy') );
    is( $copy->slurp_raw, 'opened', 'copy returns the new path' );

    my $moved = $copy->move( $dir->child('moved') );
    is( [ $moved->slurp_raw, $copy->exists ? 1 : 0 ], [ 'opened', 0 ], 'move returns the new path, and leaves nothing' );

    my $missing = $dir->child( 'missing', 'file' );
    like( dies { $missing->slurp_utf8 },    qr/\ACould[ ]not[ ]read[ ]\Q$missing\E:[ ]/x,     'reading nothing dies' );
    like( dies { $missing->spew_utf8('') }, qr/\ACould[ ]not[ ]write[ ]\Q$missing\E:[ ]/x,    'writing in a missing dir dies' );
    like( dies { $missing->move($file) },   qr/\ACould[ ]not[ ]move[ ]\Q$missing\E[ ]to[ ]/x, 'moving nothing dies' );
};

subtest 'tempfile' => sub {
    plan 5;

    my $dir = temp_dir('tempfile');

    my $kept_name = do {
        my %options = ( TEMPLATE => 'perlc_XXXXXX', SUFFIX => '.pl', UNLINK => 0 );
        my $kept    = $dir->tempfile(%options);                                     ## no code_audit (temp_dirs) the method tested
        $kept->basename;
    };
    like( $kept_name, qr/\Aperlc_\w{6}[.]pl\z/x, 'named from the template, in the dir' );
    ok( $dir->child($kept_name)->is_file, 'kept with UNLINK => 0' );

    my $removed_name = do {
        my $removed = $dir->tempfile;                                               ## no code_audit (temp_dirs) the method tested
        ok( $removed->is_file, 'made without a template' );
        $removed->basename;
    };
    ok( !$dir->child($removed_name)->exists, 'removed with its path' );

    my $system_temp_dir = App::perlc::Path->tempfile->parent;                       ## no code_audit (temp_dirs) the method tested
    is( $system_temp_dir->stringify, path( File::Spec->tmpdir )->absolute->stringify,
        "in the system's temp dir, from the class" );
};
