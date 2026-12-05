use strict;
use warnings;

use FindBin;
use File::Spec;

# Load the fresh checkout lib first, ahead of the node's blib build, so
# this process runs the tip's Perl modules exactly like the CLI
# subprocesses already do (prove's -I only names the blib). Same
# pattern as t/05.
use lib File::Spec->catdir( $FindBin::Bin, '..', 'lib' );

use Capture::Tiny qw(capture);
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use JSON::XS qw(decode_json);
use Test::More;

my $root = File::Spec->catdir( $FindBin::Bin, '..' );
my $home = tempdir( CLEANUP => 1 );

# _d2(@args)
# Runs bin/d2 in a child process with HOME set to the test home and
# this checkout's lib and blib first on the child's include path.
# Output: (stdout, exit code).
sub _d2 {
    my (@args) = @_;
    my $sep = $^O eq 'MSWin32' ? ';' : ':';
    my @inc = (
        File::Spec->catdir( $root, 'lib' ),
        File::Spec->catdir( $root, 'blib', 'lib' ),
        File::Spec->catdir( $root, 'blib', 'arch' ),
    );
    my ( $stdout, $stderr, $exit );
    {
        local $ENV{HOME} = $home;
        local $ENV{PERL5LIB} = join( $sep, @inc, ( $ENV{PERL5LIB} // () ) );
        local $ENV{DEVELOPER_DASHBOARD_LIFETIME_PID} = $$;
        ( $stdout, $stderr, $exit ) = capture {
            system( $^X, ( map { "-I$_" } @inc ), File::Spec->catfile( $root, 'bin', 'd2' ), @args );
        };
    }
    die "d2 @args failed with exit $exit: $stderr" if $exit != 0;
    return $stdout;
}

# _write_file($path, $content)
# Writes one fixture file, creating its parent directories.
sub _write_file {
    my ( $path, $content ) = @_;
    my ( $volume, $dir, $name ) = File::Spec->splitpath($path);
    make_path($dir);
    open my $fh, '>:raw', $path or die "write $path: $!";
    print {$fh} $content;
    close $fh or die "close $path: $!";
    return $path;
}

# _page_list()
# Runs d2 page list in the test home and returns the decoded id list.
sub _page_list {
    my $out = _d2( 'page', 'list' );
    return decode_json($out);
}

my $page_fixture = <<'PAGE';
TITLE: Fixture Page
:--------------------------------------------------------------------------------:
BOOKMARK: fixture
:--------------------------------------------------------------------------------:
HTML: <h1>fixture</h1>
PAGE

_d2('init');

is_deeply(
    _page_list(),
    [ 'project-context', 'system-status' ],
    'baseline: page list shows the seeded saved pages in a fresh home',
);

# A saved page whose bare id a skill page will share.
_write_file(
    File::Spec->catfile( $home, '.developer-dashboard', 'dashboards', 'fixture-overview' ),
    $page_fixture,
);

# An installed fixture skill shipping its own dashboards folder: two
# pages, one of them named exactly like the saved page above.
_write_file(
    File::Spec->catfile( $home, '.developer-dashboard', 'skills', 'pages-fixture', 'dashboards', 'fixture-overview' ),
    $page_fixture,
);
_write_file(
    File::Spec->catfile( $home, '.developer-dashboard', 'skills', 'pages-fixture', 'dashboards', 'fixture-detail' ),
    $page_fixture,
);

my $listed = _page_list();
my %listed = map { $_ => 1 } @{$listed};

ok( $listed{'project-context'}, 'the seeded saved pages still list' );
ok( $listed{'system-status'},   'the second seeded saved page still lists' );
is(
    scalar( grep { $_ eq 'fixture-overview' } @{$listed} ),
    1,
    'the saved page lists once under its bare id',
);
ok(
    $listed{'pages-fixture/fixture-overview'},
    'the skill dashboard page lists namespaced under its skill (R547)',
);
ok(
    $listed{'pages-fixture/fixture-detail'},
    'the second skill dashboard page lists namespaced under its skill (R547)',
);
ok(
    !$listed{'fixture-detail'},
    'the skill page never leaks into the list under a bare id',
);

done_testing();

__END__

=head1 NAME

t/1014-page-list-skill-dashboards.t - d2 page list must include
installed skill dashboards, namespaced by skill (item 46, R547).

=head1 PURPOSE

Michael asked whether d2 page list lists the pages inside the
dashboards folder, and whether it also lists installed skills
dashboards. The dashboards folder answer is yes; the skill answer was
no - a skill ships its own dashboards/ folder and those pages are
served in the browser, but page list never saw them. Ryan ruled that
a bug: page list must include installed skill dashboards, namespaced
so they cannot collide with saved page ids. This file pins that
contract at the CLI surface.

=head1 WHY IT EXISTS

PageResolver::list_pages draws only on saved pages and the builtin
providers, so skill dashboards were invisible to the one command a
user would use to inventory their pages. The namespaced form pinned
here is the one the product already uses for skill page documents:
the skill name, a slash, and the page's route id (SkillDispatcher's
_load_skill_page builds document ids exactly that way).

=head1 WHEN TO USE

Run this file when changing PageResolver::list_pages, the page list
command, or how installed skills and their dashboards folders are
enumerated. It is part of the standard test suite and runs wherever
t/ runs.

=head1 HOW TO USE

Run it like any other test file:

    prove -Ilib t/1014-page-list-skill-dashboards.t

The file builds an isolated home, seeds it with d2 init, installs a
fixture skill with a dashboards folder, and drives the real bin/d2
binary for every assertion.

=head1 WHAT USES IT

Nothing in lib/ uses this file. It is a test.

=head1 EXAMPLES

The fixture skill is called pages-fixture and ships fixture-overview
and fixture-detail; the pinned list entries are
pages-fixture/fixture-overview and pages-fixture/fixture-detail,
alongside a saved page that keeps the bare fixture-overview id.

=head1 EXPECTED STATE

On the master this pin was written against, the two namespaced
assertions fail: page list returns only the saved pages. Once skill
dashboards are included, the whole file passes.

=cut
