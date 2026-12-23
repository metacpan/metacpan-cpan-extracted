#!/usr/bin/env perl

use strict;
use warnings;

use Test2::V0;

plan 13;

use Capture::Tiny qw(capture_stdout);
use Carp qw(confess);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Util qw(
    args_for_spawn
    lazy_confess
    lazy_decode_json
    lazy_longmess
    lazy_realpath
    lib_root_for_module
    natural_sort_cmp
    perl_file_to_pkg
    perl_pkg_to_file
    perl_quote
    shell_quote
    whole_word_regex
);

use Local::NamedArgs;
use Local::PerlcTest qw(
    skip_reason_for_symlinks
    temp_dir
);

subtest natural_sort_cmp => sub {
    plan 6;

    is( natural_sort_cmp( 'Foo2',  'Foo10' ), -1, 'numbers compare by value' );
    is( natural_sort_cmp( 'Foo10', 'Foo2' ),   1, 'and in reverse' );
    is( natural_sort_cmp( 'Foo',   'Foo' ),    0, 'equal strings' );
    is( natural_sort_cmp( 'Bar',   'Foo' ),   -1, 'plain strings compare as cmp' );

    is( [ sort { natural_sort_cmp( $a, $b ) } qw(V10 V9 V1 V100 V2) ], [qw(V1 V2 V9 V10 V100)], 'sorts a list naturally', );

    is( [ sort { natural_sort_cmp( $a, $b ) } qw(A/B10/C A/B2/C) ],
        [qw(A/B2/C A/B10/C)], 'each run of digits within a path is padded',
      );
};

subtest perl_file_to_pkg => sub {
    my @cases = (
        {   test_name    => 'top level package',
            file         => 'Foo.pm',
            expected_pkg => 'Foo',
        },
        {   test_name    => 'nested package',
            file         => 'Foo/Bar.pm',
            expected_pkg => 'Foo::Bar',
        },
        {   test_name    => 'leading ./ is removed',
            file         => './Foo/Bar.pm',
            expected_pkg => 'Foo::Bar',
        },
        {   test_name    => 'directory becomes a namespace',
            file         => 'Foo/Bar',
            expected_pkg => 'Foo::Bar::',
        },
        {   test_name    => 'directory with a trailing slash',
            file         => 'Foo/Bar/',
            expected_pkg => 'Foo::Bar::',
        },
        {   test_name    => 'repeated trailing slashes',
            file         => 'Foo/Bar//',
            expected_pkg => 'Foo::Bar::',
        },
        {   test_name    => 'top level directory from find',
            file         => './Foo',
            expected_pkg => 'Foo::',
        },
        {   test_name    => 'the lib directory itself',
            file         => '.',
            expected_pkg => '',
        },
        {   test_name    => 'the lib directory itself with a slash',
            file         => './',
            expected_pkg => '',
        },
        {   test_name    => 'digits in the name',
            file         => 'Foo/Bar/Baz2.pm',
            expected_pkg => 'Foo::Bar::Baz2',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args         = Local::NamedArgs->new(%$case);
        my $test_name    = $args->get_r('test_name');
        my $file         = $args->get_r('file');
        my $expected_pkg = $args->get_r('expected_pkg');

        $args->done;

        is( perl_file_to_pkg($file), $expected_pkg, "$test_name: $file" );
    }
};

subtest perl_pkg_to_file => sub {
    my @cases = (
        {   test_name     => 'top level package',
            pkg           => 'Foo',
            expected_file => 'Foo.pm',
        },
        {   test_name     => 'nested package',
            pkg           => 'Foo::Bar',
            expected_file => 'Foo/Bar.pm',
        },
        {   test_name     => 'namespace becomes a directory',
            pkg           => 'Foo::Bar::',
            expected_file => 'Foo/Bar',
        },
        {   test_name     => 'top level namespace',
            pkg           => 'Foo::',
            expected_file => 'Foo',
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args          = Local::NamedArgs->new(%$case);
        my $test_name     = $args->get_r('test_name');
        my $pkg           = $args->get_r('pkg');
        my $expected_file = $args->get_r('expected_file');

        $args->done;

        is( perl_pkg_to_file($pkg), $expected_file, "$test_name: $pkg" );
    }
};

subtest 'round trips' => sub {
    my @pkgs  = qw(Foo Foo::Bar Foo::Bar::Baz Foo:: Foo::Bar::);
    my @files = qw(Foo.pm Foo/Bar.pm Foo/Bar/Baz.pm);

    plan @pkgs + @files;

    for my $pkg (@pkgs) {
        is( perl_file_to_pkg( perl_pkg_to_file($pkg) ), $pkg, "pkg -> file -> pkg: $pkg" );
    }

    for my $file (@files) {
        is( perl_pkg_to_file( perl_file_to_pkg($file) ), $file, "file -> pkg -> file: $file" );
    }
};

subtest lib_root_for_module => sub {
    my @cases = (
        {   test_name     => 'top level package',
            file          => 'lib/Foo.pm',
            content       => "package Foo;\n",
            expected_root => 'lib',
        },
        {   test_name     => 'nested package',
            file          => 'lib/Foo/Bar.pm',
            content       => "package Foo::Bar;\n",
            expected_root => 'lib',
        },
        {   test_name     => 'nested lib directory',
            file          => 'perl/lib/Foo/Bar.pm',
            content       => "package Foo::Bar;\n",
            expected_root => 'perl/lib',
        },
        {   test_name     => 'the file is the package file',
            file          => 'Foo/Bar.pm',
            content       => "package Foo::Bar;\n",
            expected_root => '.',
        },
        {   test_name     => 'package with a version',
            file          => 'lib/Foo.pm',
            content       => "package Foo 1.002;\n",
            expected_root => 'lib',
        },
        {   test_name     => 'package block',
            file          => 'lib/Foo.pm',
            content       => "package Foo {\n}\n",
            expected_root => 'lib',
        },
        {   test_name     => 'indented package',
            file          => 'lib/Foo.pm',
            content       => "  package Foo;\n",
            expected_root => 'lib',
        },
        {   test_name     => 'the package matching the path',
            file          => 'lib/Foo.pm',
            content       => "package Foo::Helper;\npackage Foo;\n",
            expected_root => 'lib',
        },
        {   test_name     => 'no package matches the path',
            file          => 'lib/Foo.pm',
            content       => "package Bar;\n",
            expected_root => undef,
        },
        {   test_name     => 'no package',
            file          => 'lib/Foo.pm',
            content       => "1;\n",
            expected_root => undef,
        },
        {   test_name     => 'only whole path components match',
            file          => 'lib/XFoo.pm',
            content       => "package Foo;\n",
            expected_root => undef,
        },
        {   test_name     => 'a comment is not a package',
            file          => 'lib/Foo.pm',
            content       => "# package Foo;\n",
            expected_root => undef,
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $file      = $args->get_r('file');
        my $content   = $args->get_r('content');

        confess 'expected_root is required' if !exists $case->{expected_root};    # undef: no root
        my $expected_root = $args->get_o('expected_root');

        $args->done;

        is( lib_root_for_module( $file, $content ), $expected_root, "$test_name: $file" );
    }
};

subtest perl_quote => sub {
    my @cases = (
        {   test_name => 'plain string',
            string    => 'Foo::Bar',
            expected  => q{'Foo::Bar'},
        },
        {   test_name => 'empty string',
            string    => '',
            expected  => q{''},
        },
        {   test_name => 'single quote is escaped',
            string    => q{it's},
            expected  => q{'it\'s'},
        },
        {   test_name => 'backslash is escaped',
            string    => 'a\\b',
            expected  => q{'a\\\\b'},
        },
        {   test_name => 'trailing backslash is escaped',
            string    => 'a\\',
            expected  => q{'a\\\\'},
        },
        {   test_name => 'sigils and newline are left alone',
            string    => "\$x \@y\n",
            expected  => "'\$x \@y\n'",
        },
    );

    plan 2 * @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $string    = $args->get_r('string');
        my $expected  = $args->get_r('expected');

        $args->done;

        my $quoted_string    = perl_quote($string);
        my $evaluated_string = eval($quoted_string);    ## no critic (ProhibitStringyEval)
        confess "Unable to eval $quoted_string: $@" unless defined $evaluated_string;

        is( $quoted_string,    $expected, "$test_name: quoted" );
        is( $evaluated_string, $string,   "$test_name: evaluates back to the string" );
    }
};

subtest shell_quote => sub {
    plan 9;

    is( shell_quote('plain'),             'plain',             'plain word is left alone' );
    is( shell_quote('Foo::Bar'),          'Foo::Bar',          'package name is left alone' );
    is( shell_quote('./bin/x.sh'),        './bin/x.sh',        'simple path is left alone' );
    is( shell_quote('KEY=value,a+b@c%d'), 'KEY=value,a+b@c%d', 'other safe punctuation' );
    is( shell_quote('two words'),         q{'two words'},      'space is quoted' );
    is( shell_quote(''),                  q{''},               'empty string is quoted' );
    is( shell_quote(q{it's}),             q{'it'\''s'},        'single quote is escaped' );
    is( shell_quote('{"A":1}'),           q{'{"A":1}'},        'json is quoted' );
    is( shell_quote('$HOME'),             q{'$HOME'},          'dollar is quoted' );
};

subtest whole_word_regex => sub {
    my @cases = (
        {   test_name => 'the word alone',
            word      => 'DATABASE',
            string    => 'DATABASE',
            expected  => 1,
        },
        {   test_name => 'beside punctuation',
            word      => 'DATABASE',
            string    => 'My::Setup=DATABASE',
            expected  => 1,
        },
        {   test_name => 'not inside a longer word',
            word      => 'DATABASE',
            string    => 'DATABASES MYDATABASE',
            expected  => 0,
        },
        {   test_name => 'regex characters are taken literally',
            word      => 'a.b',
            string    => 'axb',
            expected  => 0,
        },
    );

    plan scalar @cases;

    for my $case (@cases) {
        my $args      = Local::NamedArgs->new(%$case);
        my $test_name = $args->get_r('test_name');
        my $word      = $args->get_r('word');
        my $string    = $args->get_r('string');
        my $expected  = $args->get_r('expected');

        $args->done;

        is( $string =~ whole_word_regex($word) ? 1 : 0, $expected, $test_name );
    }
};

subtest lazy_confess => sub {
    plan 2;

    my $error = dies { lazy_confess('bad call') };

    my ($message) = split /\n/, $error;

    like( $message, qr{\Abad[ ]call[ ]at[ ]\Q$0\E[ ]line[ ]\d+[.]\z}x, "confesses at the caller's line" );
    like( $error,   qr{^\s+main::__ANON__\(\)}mx,                      'with a stack trace' );
};

subtest lazy_decode_json => sub {
    plan 2;

    is( lazy_decode_json('{"A":"a","B":1,"C":null}'), { A => 'a', B => 1, C => undef }, 'decodes json' );
    ok( dies { lazy_decode_json('{not json') }, 'dies on bad json' );
};

subtest lazy_longmess => sub {
    plan 2;

    my $longmess_from_helper = sub { return lazy_longmess() };

    my $longmess = $longmess_from_helper->();

    like( $longmess, qr{\A[ ]at[ ]\Q$0\E[ ]line[ ]\d+[.]$}mx,       "starts at the helper's caller" );
    like( $longmess, qr{^\s+main::__ANON__\(\)[ ]called[ ]at[ ]}mx, 'with a stack trace' );
};

subtest lazy_realpath => sub {
    if ( my $skip_reason = skip_reason_for_symlinks() ) {
        plan skip_all => $skip_reason;
    }
    plan 1;

    my $dir = temp_dir();
    $dir->child('real')->mkdir;
    symlink $dir->child('real'), $dir->child('link')
        or confess "Unable to make the symlink: $!";

    is( lazy_realpath( $dir->child('link')->stringify ), $dir->child('real')->realpath->stringify, 'resolves a symlink' );
};

# Loads in checked process, so nothing but Exporter and pragmas.  The pragmas
# load more on some Perls: warnings.pm loads Carp and Exporter on 5.8.
subtest 'loads only Exporter' => sub {
    plan 1;

    my $print_loaded_files = 'binmode STDOUT; print map {"$_\n"} sort keys %INC';
    my $pragma_files       = capture_stdout {
        system args_for_spawn( $^X, '-Mstrict', '-Mwarnings', '-e', $print_loaded_files );
    };
    my $loaded_files = capture_stdout {
        system args_for_spawn( $^X, "-I$Bin/../../lib", '-MApp::perlc::Util', '-e', $print_loaded_files );
    };

    my %expected_files = map { $_ => 1 } split( /\n/, $pragma_files ), 'App/perlc/Util.pm', 'Exporter.pm';
    is( [ split /\n/, $loaded_files ], [ sort keys %expected_files ], 'loads nothing else' );
};
