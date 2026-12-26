#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 4;

use Capture::Tiny qw(capture);
use Config qw(%Config);
use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use App::perlc::Path qw(path);
use App::perlc::Util qw(args_for_spawn);

use Local::NamedArgs;
use Local::PerlcTest qw(temp_dir);

# A dependency loads from the same place under perlc as under perl -c, wherever
# perlc's own files are, and a plugin from where perlc found it:
#
#     root/
#         installed/      perlc's modules, Dep 1.0, App::perlc::Plugin::OnlyHere and
#                         the Third:: plugins
#         script/perlc    no ../lib/App/perlc.pm, so uses the perlc in @INC
#         dep_2/          Dep 2.0
#         older_perlc/    an App::perlc::Runtime that dies
#         extra/          Extra, in @INC only through a plugin's use lib
#         plugins/        Third::Elsewhere and App::perlc::Plugin::Elsewhere, plugins
#         older_plugin/   a Third::Plug that dies
#         repo/           a lib directory for each case
my $CHECKOUT = path($Bin)->parent(2)->realpath;
my $root     = temp_dir('root')->realpath;

my @perlc_modules = map { m{\Alib/(\S+[.]pm)} ? $1 : () } $CHECKOUT->child('MANIFEST')->lines_utf8( { chomp => 1 } );

for my $module (@perlc_modules) {
    $CHECKOUT->child("lib/$module")->copy( $root->child("installed/$module")->touchpath );
}

$CHECKOUT->child('bin/perlc')->copy( $root->child('script/perlc')->touchpath );

my $plugin = <<'END_OF_PM';
use strict;
use warnings;
use parent 'App::perlc::Plugin';
sub on_runtime_setup { return }
1;
END_OF_PM

my %files = (
    'installed/Dep.pm'                       => "package Dep;\nuse strict;\nuse warnings;\nour \$VERSION = '1.0';\n1;\n",
    'dep_2/Dep.pm'                           => "package Dep;\nuse strict;\nuse warnings;\nour \$VERSION = '2.0';\n1;\n",
    'installed/App/perlc/Plugin/OnlyHere.pm' => "package App::perlc::Plugin::OnlyHere;\nuse strict;\nuse warnings;\n1;\n",
    'older_perlc/App/perlc/Runtime.pm'       => qq{die "older perlc loaded\\n";\n},
    'extra/Extra.pm'                         => "package Extra;\nuse strict;\nuse warnings;\n1;\n",

    'installed/Third/Plug.pm'               => "package Third::Plug;\n$plugin",
    'installed/Third/UsesDep.pm'            => "package Third::UsesDep;\nuse Dep;\n$plugin",
    'installed/Third/UsesHelper.pm'         => "package Third::UsesHelper;\nuse Third::Helper;\n$plugin",
    'installed/Third/Helper.pm'             => "package Third::Helper;\nuse strict;\nuse warnings;\n1;\n",
    'plugins/Third/Elsewhere.pm'            => "package Third::Elsewhere;\n$plugin",
    'plugins/App/perlc/Plugin/Elsewhere.pm' => "package App::perlc::Plugin::Elsewhere;\n$plugin",
    'older_plugin/Third/Plug.pm'            => qq{die "older plugin loaded\\n";\n},

    'repo/needs_dep_2/NeedsDep.pm'   => "package NeedsDep;\nuse strict;\nuse warnings;\nuse Dep 2.0;\n1;\n",
    'repo/plugin_uses_dep/Plug.pm'   => "package Plug;\nuse Dep;\n$plugin",
    'repo/plugin_uses_dep/Needs.pm'  => "package Needs;\nuse strict;\nuse warnings;\nuse Dep 2.0;\n1;\n",
    'repo/plugin_use_lib/Plug.pm'    => "package Plug;\nuse lib '@{[ $root->child('extra') ]}';\n$plugin",
    'repo/plugin_use_lib/Needs.pm'   => "package Needs;\nuse strict;\nuse warnings;\nuse Extra;\n1;\n",
    'repo/perlc_class/UsesPlugin.pm' =>
        "package UsesPlugin;\nuse strict;\nuse warnings;\nuse App::perlc::Plugin::OnlyHere;\n1;\n",
    'repo/prints_inc/PrintsInc.pm' => <<'END_OF_PM',
package PrintsInc;
use strict;
use warnings;
BEGIN { print "module: $_\n" for @INC }
1;
END_OF_PM
    'repo/prints_inc/setup/inc.pl' => q{print "setup: $_\n" for @INC;},
);

for my $file ( sort keys %files ) {
    $root->child($file)->touchpath->spew_utf8( $files{$file} );
}

subtest 'a dependency loads as under perl -c' => sub {
    my @cases = (
        {   test_name => 'a newer copy before the one beside perlc',
            lib       => 'repo/needs_dep_2',
            perl5lib  => [ $root->child('dep_2'), $root->child('installed') ],
        },
        {   test_name      => 'an older copy, beside perlc, before a newer one',
            lib            => 'repo/needs_dep_2',
            perl5lib       => [ $root->child('installed'), $root->child('dep_2') ],
            expected_error => qr/^Dep version 2 required--this is only version 1\.0/m,
        },
        {   test_name => 'perlc found through a relative PERL5LIB',
            lib       => 'repo/needs_dep_2',
            perl5lib  => [ 'dep_2', 'installed' ],
        },
        {   test_name => 'a plugin loads the dependency first',
            lib       => 'repo/plugin_uses_dep',
            perl5lib  => [ $root->child('dep_2'), $root->child('installed') ],
            options   => [ '--plugin',            'Plug' ],
        },
    );

    plan 2 * @cases;

    run_case(%$_) for @cases;
};

subtest q{perlc's own modules load from where it runs, and a plugin's use lib lasts} => sub {
    my @cases = (
        {   test_name => 'run from a checkout, with an older perlc in PERL5LIB',
            script    => $CHECKOUT->child('bin/perlc'),
            lib       => 'repo/needs_dep_2',
            perl5lib  => [ $root->child('older_perlc'), $root->child('dep_2') ],
        },
        {   test_name => 'found with perl -I, with an older perlc before it in PERL5LIB',
            perl_args => [ '-I' . $root->child('installed') ],
            lib       => 'repo/needs_dep_2',
            perl5lib  => [ $root->child('older_perlc'), $root->child('dep_2'), $root->child('installed') ],
        },
        {   test_name => 'a plugin with its own use lib',
            lib       => 'repo/plugin_use_lib',
            perl5lib  => [ $root->child('installed') ],
            options   => [ '--plugin', 'Plug' ],
        },

        {   test_name      => 'a module using a perlc class that is not in @INC fails, as under perl -c',
            perl_args      => [ '-I' . $root->child('installed') ],
            lib            => 'repo/perlc_class',
            perl5lib       => [],
            expected_error => qr{^Can't locate App/perlc/Plugin/OnlyHere\.pm in \@INC}m,
        },
    );

    plan 2 * @cases;

    run_case(%$_) for @cases;
};

subtest 'a plugin found with perl -I loads from the same file in the check' => sub {
    my @cases = (
        {   test_name => 'beside perlc',
            perl_args => [ '-I' . $root->child('installed') ],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'Third::Plug' ],
        },
        {   test_name => 'beside perlc, with a relative -I',
            perl_args => ['-Iinstalled'],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'Third::Plug' ],
        },
        {   test_name => 'in another directory',
            perl_args => [ '-I' . $root->child('installed'), '-I' . $root->child('plugins') ],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'Third::Elsewhere' ],
        },
        {   test_name => 'in another directory, with a relative -I',
            perl_args => [ '-Iinstalled', '-Iplugins' ],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'Third::Elsewhere' ],
        },
        {   test_name => q{in another directory, named like perlc's own},
            perl_args => [ '-I' . $root->child('installed'), '-I' . $root->child('plugins') ],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'App::perlc::Plugin::Elsewhere' ],
        },
        {   test_name => 'with an older copy in PERL5LIB',
            perl_args => [ '-I' . $root->child('installed') ],
            perl5lib  => [ $root->child('older_plugin'), $root->child('dep_2') ],
            options   => [ '--plugin',                   'Third::Plug' ],
        },
        {   test_name => 'its dependency from PERL5LIB, not the older one beside it',
            perl_args => [ '-I' . $root->child('installed') ],
            perl5lib  => [ $root->child('dep_2') ],
            options   => [ '--plugin', 'Third::UsesDep' ],
        },
        {   test_name      => 'its helper module, only in the -I directory, fails',
            perl_args      => [ '-I' . $root->child('installed') ],
            perl5lib       => [ $root->child('dep_2') ],
            options        => [ '--plugin', 'Third::UsesHelper' ],
            expected_error => qr{^Can't locate Third/Helper\.pm in \@INC}m,
        },
    );

    plan 2 * @cases;

    run_case( lib => 'repo/needs_dep_2', %$_ ) for @cases;
};

subtest q{@INC while the lib directory's code runs} => sub {
    plan 5;

    my $result = run_perlc_with(
        perl5lib => [ $root->child('dep_2'), $root->child('installed') ],
        script   => $root->child('script/perlc'),
        lib      => 'repo/prints_inc',
        options  => [ '--setup-do', 'setup/inc.pl' ],
    );

    is( $result->{exit}, 0, 'passes' ) or diag $result->{stderr};

    for my $source (qw(setup module)) {
        my @inc = $result->{stdout} =~ /^$source: (.*)\n/mg;

        is( [ @inc[ 0 .. 2 ] ],
            [ map { $root->child($_)->stringify } qw(repo/prints_inc dep_2 installed) ],
            "$source: the lib directory, then PERL5LIB in order"
          );
        is( [ grep {/\ACODE/} @inc ], [], "$source: no code reference" );
    }
};

# Run a case of the subtests above: two assertions
sub run_case {    ## no critic (RequireArgUnpacking) named arguments, unpacked by Local::NamedArgs
    my $args = Local::NamedArgs->new(@_);

    my $test_name      = $args->get_r('test_name');
    my $lib            = $args->get_r('lib');
    my $perl5lib       = $args->get_r('perl5lib');
    my $script         = $args->get_o( 'script',    $root->child('script/perlc') );
    my $perl_args      = $args->get_o( 'perl_args', [] );
    my $options        = $args->get_o( 'options',   [] );
    my $expected_error = $args->get_o('expected_error');

    $args->done;

    my $result = run_perlc_with(
        script    => $script,
        perl_args => $perl_args,
        lib       => $lib,
        perl5lib  => $perl5lib,
        options   => $options,
    );

    if ($expected_error) {
        isnt( $result->{exit}, 0, "$test_name: fails" );
        like( $result->{stderr}, $expected_error, "$test_name: says why" );
    } else {
        is( $result->{exit}, 0, "$test_name: passes" );
        like( $result->{stderr}, qr/syntax OK/, "$test_name: syntax OK" );
    }

    return;
}

# Run $script from $root, with only $perl5lib and what this test's own perl needs
# in PERL5LIB, not the perlc being tested
sub run_perlc_with {    ## no critic (RequireArgUnpacking) named arguments, unpacked by Local::NamedArgs
    my $args      = Local::NamedArgs->new(@_);
    my $script    = $args->get_r('script');
    my $lib       = $args->get_r('lib');
    my $perl5lib  = $args->get_r('perl5lib');
    my $perl_args = $args->get_o( 'perl_args', [] );
    my $options   = $args->get_o( 'options',   [] );

    $args->done;

    my @given_dirs = split /\Q$Config{path_sep}\E/, defined $ENV{PERL5LIB} ? $ENV{PERL5LIB} : '';
    my @other_dirs = map { path($_)->absolute } grep { length && !-e "$_/App/perlc.pm" } @given_dirs;

    local $ENV{PERL5LIB} = join $Config{path_sep}, @$perl5lib, @other_dirs;

    my $cwd = App::perlc::Path->cwd;

    chdir $root or die "chdir $root: $!";
    my ( $stdout, $stderr, $status ) = capture {
        system args_for_spawn( $^X, @$perl_args, "$script", '--lib', $lib, @$options );
        $?;
    };
    chdir $cwd or die "chdir $cwd: $!";

    my $result = {
        stdout => $stdout,
        stderr => $stderr,
        exit   => $status >> 8,
    };

    return $result;
}
