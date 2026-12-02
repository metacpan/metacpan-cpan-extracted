use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Path qw(make_path);
use File::Spec;
use Bioconda::Packages::Updater;
use Bioconda::Packages;

# End-to-end build of the JSON database from a tiny, local recipes/ tree.
# Deliberately offline: no git clone, no anaconda.org enrichment (api => 0),
# no network. This exercises build(), _find_meta(), the removed/reappeared
# merge logic, the content-signature short-circuit and db versioning.

my $root = tempdir(CLEANUP => 1);
my $repo = File::Spec->catdir($root, 'repo');
my $db   = File::Spec->catfile($root, 'db.json');

# Write a meta.yaml under recipes/<path>/meta.yaml.
sub recipe {
    my ($relpath, $yaml) = @_;
    my $dir = File::Spec->catdir($repo, 'recipes', split m{/}, $relpath);
    make_path($dir);
    my $file = File::Spec->catfile($dir, 'meta.yaml');
    open my $fh, '>', $file or die "write $file: $!";
    print {$fh} $yaml;
    close $fh;
}

# A normal recipe with dependencies.
recipe('samtools', <<'YAML');
package:
  name: samtools
  version: '1.25'
build:
  number: 0
requirements:
  host:
    - htslib
    - zlib
  run:
    - perl
about:
  summary: Tools for SAM/BAM/CRAM
  license: MIT
YAML

# A multi-output recipe: primary + a sub-package.
recipe('mypkg', <<'YAML');
package:
  name: mypkg
  version: '2.0'
requirements:
  run:
    - zlib
outputs:
  - name: mypkg
  - name: mypkg-utils
YAML

# A recipe with no top-level meta.yaml, only version subdirectories.
recipe('versioned/0.1', "package:\n  name: versioned\n  version: '0.1'\n");
recipe('versioned/0.3', "package:\n  name: versioned\n  version: '0.3'\n");
recipe('versioned/0.2', "package:\n  name: versioned\n  version: '0.2'\n");

# A recipe that will later be deleted to test removed-flagging.
recipe('oldtool', "package:\n  name: oldtool\n  version: '0.1'\n");

#--------------------------------------------------------------------------
# First build
#--------------------------------------------------------------------------
my $up = Bioconda::Packages::Updater->new(repo => $repo, db => $db);
my $r1 = $up->build;

ok(-f $db, 'database file written');
ok($r1->{changed}, 'first build reports a change');
is($r1->{removed}, 0, 'nothing removed on first build');
like($r1->{db_version}, qr/^\d+\.\d+\.\d+$/, 'db_version is CalVer-shaped');

# Load it back through the public API and check the parsed content.
my $bp = Bioconda::Packages->new(db => $db);
ok($bp->exists('samtools'), 'samtools present');
is($bp->get('samtools')->current_version, '1.25', 'version parsed from meta.yaml');
is_deeply([$bp->get('samtools')->dependency_names('host')],
          ['htslib','zlib'], 'host deps parsed');

# Multi-output: both names discoverable, sub-package flagged.
ok($bp->exists('mypkg'),       'primary output present');
ok($bp->exists('mypkg-utils'), 'sub-package output present');
ok(!$bp->get('mypkg')->data->{is_subpackage},      'primary not a subpackage');
ok($bp->get('mypkg-utils')->data->{is_subpackage}, 'secondary flagged as subpackage');

# Version subdirs, sorted, with no top-level meta.yaml.
ok($bp->exists('versioned'), 'recipe with only version subdirs picked up');
is_deeply([$bp->get('versioned')->recipe_versions],
          ['0.1','0.2','0.3'], 'version subdirs collected and sorted');

# meta section populated.
is($bp->meta->{package_count}, $r1->{total}, 'package_count matches report total');
is($bp->meta->{recipes_commit}, undef, 'no git checkout => recipes_commit is null');

#--------------------------------------------------------------------------
# Rebuild with no changes: signature short-circuit, version does not advance
#--------------------------------------------------------------------------
my $r2 = Bioconda::Packages::Updater->new(repo => $repo, db => $db)->build;
ok(!$r2->{changed}, 'unchanged rebuild reports no change');
is($r2->{db_version}, $r1->{db_version},
   'db_version unchanged when content is identical');

#--------------------------------------------------------------------------
# force: bump the version even though nothing changed
#--------------------------------------------------------------------------
my $r3 = Bioconda::Packages::Updater->new(repo => $repo, db => $db, force => 1)->build;
ok($r3->{changed}, 'force reports a change');
isnt($r3->{db_version}, $r1->{db_version}, 'force advances the db_version');

#--------------------------------------------------------------------------
# Remove a recipe: the package is retained and flagged removed
#--------------------------------------------------------------------------
unlink File::Spec->catfile($repo, 'recipes', 'oldtool', 'meta.yaml')
    or die "unlink: $!";

my $r4 = Bioconda::Packages::Updater->new(repo => $repo, db => $db)->build;
ok($r4->{changed}, 'removing a recipe is a change');
is($r4->{removed}, 1, 'one package newly removed');

my $bp2 = Bioconda::Packages->new(db => $db);
ok($bp2->exists('oldtool'),            'removed package is retained in the db');
ok($bp2->get('oldtool')->is_removed,   'retained package is flagged removed');
ok($bp2->get('oldtool')->removed_at,   'removed_at is stamped');
ok(!(grep { $_ eq 'oldtool' } $bp2->list), 'removed package excluded from list()');
is_deeply([$bp2->removed], ['oldtool'], 'removed() reports it');

#--------------------------------------------------------------------------
# Reappearance: restoring the recipe clears the removed flag
#--------------------------------------------------------------------------
recipe('oldtool', "package:\n  name: oldtool\n  version: '0.2'\n");
my $r5 = Bioconda::Packages::Updater->new(repo => $repo, db => $db)->build;
is($r5->{reappeared}, 1, 'reappearance counted');
ok(!Bioconda::Packages->new(db => $db)->get('oldtool')->is_removed,
   'reappeared package is no longer flagged removed');

#--------------------------------------------------------------------------
# limit: process at most N recipes
#--------------------------------------------------------------------------
my $db_lim = File::Spec->catfile($root, 'db-limited.json');
my $rl = Bioconda::Packages::Updater->new(repo => $repo, db => $db_lim, limit => 1)->build;
is($rl->{recipes_seen}, 1, 'limit caps the number of recipes processed');

#--------------------------------------------------------------------------
# build dies without a recipes/ directory
#--------------------------------------------------------------------------
my $empty_repo = tempdir(CLEANUP => 1);
eval {
    Bioconda::Packages::Updater->new(repo => $empty_repo, db => $db)->build;
};
like($@, qr/No recipes directory/, 'build croaks when recipes/ is missing');

done_testing;
