#!/usr/bin/env perl

use strict;
use warnings;

## no critic (RequireExtendedFormatting) the patterns match literal messages

use Test2::V0;

plan 1;

use FindBin qw($Bin);
use lib "$Bin/../lib", "$Bin/../../lib";

use Capture::Tiny qw(capture);
use File::Spec;

use App::perlc::Path qw(path);

use Local::PerlcTest qw(temp_dir);

my $ROOT = path($Bin)->parent(2)->realpath;

# CPAN distribution leaves out lib/.perlcrc; installing from a checkout doesn't,
# so Makefile.PL runs on a copy of the files it needs, plus a lib/.perlcrc
subtest 'lib/.perlcrc is not installed' => sub {
    my @cases = ( 'lib/.perlcrc', 'lib/App/.perlcrc' );

    plan 2 + @cases;

    my $dist = temp_dir('dist');

    for my $file ( 'Makefile.PL', 'bin/perlc', 'lib/App/perlc.pm' ) {
        $ROOT->child($file)->copy( $dist->child($file)->touchpath );
    }

    for my $case (@cases) {
        $dist->child($case)->touchpath->spew_utf8("# perlc\n");
    }

    my ( $stdout, $stderr, $exit ) = capture {
        my $cwd = App::perlc::Path->cwd;
        chdir $dist or die "chdir $dist: $!";
        system $^X, 'Makefile.PL';
        chdir $cwd or die "chdir $cwd: $!";
        $? >> 8;
    };

    is( $exit, 0, 'perl Makefile.PL succeeds' ) or diag $stdout, $stderr;

    my $makefile = $dist->child('Makefile')->slurp_utf8;

    # As MakeMaker writes it, with the platform's separators
    my $installed_module = File::Spec->catfile(qw(blib lib App perlc.pm));

    like( $makefile, qr{\Q$installed_module\E}, q{the modules are still installed} );

    for my $case (@cases) {
        unlike( $makefile, qr{\Q$case\E}, "$case is not installed" );
    }
};
