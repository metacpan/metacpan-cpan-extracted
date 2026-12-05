use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use File::Spec;
use FindBin qw($Bin);
use IPC::Open3;
use JSON::PP;
use Bioconda::Packages::DB;

# Smoke-test the bin/bioconda-packages CLI as a real subprocess, driven against
# a small fixture database via --db. Offline and self-contained.

my $bin = File::Spec->catfile($Bin, File::Spec->updir, 'bin', 'bioconda-packages');
plan skip_all => "CLI $bin not found" unless -f $bin;

# Build a fixture database.
my $dir  = tempdir(CLEANUP => 1);
my $dbf  = File::Spec->catfile($dir, 'fixture.json');
Bioconda::Packages::DB->save($dbf, {
    meta => {
        db_version => '2026.11.1', generated_at => '2026-11-24T00:00:00Z',
        recipes_commit => 'deadbeef', package_count => 3, removed_count => 1,
        generator => 'test',
    },
    packages => {
        samtools => {
            name => 'samtools', current_version => '1.25',
            summary => 'SAM/BAM/CRAM tools', license => 'MIT',
            is_removed => JSON::PP::false,
            recipe_versions => ['1.24','1.25'],
            depends => { build => [], host => [{name=>'zlib',constraint=>'>=1.2'}],
                         run => [{name=>'perl'}] },
        },
        multiqc => {
            name => 'multiqc', current_version => '1.35',
            summary => 'Aggregate results', license => 'GPL-3.0',
            is_removed => JSON::PP::false,
            depends => { build => [], host => [], run => [{name=>'zlib'}] },
        },
        oldtool => {
            name => 'oldtool', current_version => '0.1', summary => 'gone',
            is_removed => JSON::PP::true, removed_at => '2026-01-01T00:00:00Z',
            depends => { build => [], host => [], run => [] },
        },
    },
});

# Run the CLI; returns (stdout+stderr, exit_code). The bin adds ../lib itself
# via FindBin, so we only need to pass --db. We spawn the child directly with a
# list (no shell), so argument quoting is irrelevant and this works the same on
# Windows (cmd.exe) as on Unix shells. stderr is merged into stdout by handing
# open3 the same pre-declared handle for CHLD_OUT and CHLD_ERR (the 2>&1 above).
sub run_cli {
    my @args = @_;
    my $rdr;  # must be pre-declared to share it as the merged out+err handle
    my $pid = open3(my $wtr, $rdr, $rdr, $^X, $bin, '--db', $dbf, @args);
    close $wtr;
    my $out = do { local $/; <$rdr> };
    $out = '' unless defined $out;
    waitpid($pid, 0);
    return ($out, $? >> 8);
}

# info
my ($out, $rc) = run_cli('info', 'samtools');
is($rc, 0, 'info exits 0');
like($out, qr/samtools/,       'info names the package');
like($out, qr/1\.25/,          'info shows the version');
like($out, qr/MIT/,            'info shows the license');

# deps (default run)
($out, $rc) = run_cli('deps', 'samtools');
is($rc, 0, 'deps exits 0');
like($out, qr/^perl$/m, 'deps lists the run dependency');

# deps --kind host shows the constraint
($out, $rc) = run_cli('deps', 'samtools', '--kind', 'host');
like($out, qr/zlib >=1\.2/, 'deps --kind host shows constraint');

# versions
($out, $rc) = run_cli('versions', 'samtools');
like($out, qr/1\.24/, 'versions lists 1.24');
like($out, qr/1\.25/, 'versions lists 1.25');

# search
($out, $rc) = run_cli('search', 'aggregate');
like($out, qr/^multiqc$/m, 'search matches summary text');

# search excludes removed by default, --all includes them
($out, $rc) = run_cli('search', 'gone');
unlike($out, qr/oldtool/, 'search excludes removed by default');
($out, $rc) = run_cli('search', 'gone', '--all');
like($out, qr/^oldtool$/m, 'search --all includes removed');

# rdeps
($out, $rc) = run_cli('rdeps', 'zlib', '--kind', 'run');
like($out, qr/^multiqc$/m, 'rdeps finds a run-time user');

# list / removed
($out, $rc) = run_cli('list');
like($out,   qr/^samtools$/m, 'list includes current packages');
unlike($out, qr/^oldtool$/m,  'list excludes removed by default');
($out, $rc) = run_cli('removed');
like($out, qr/^oldtool$/m, 'removed lists the removed package');

# stats
($out, $rc) = run_cli('stats');
like($out, qr/Total packages:\s+3/, 'stats total');
like($out, qr/Removed:\s+1/,        'stats removed count');

# version works and reports the db version
($out, $rc) = run_cli('version');
is($rc, 0, 'version exits 0');
like($out, qr/bioconda-packages/,   'version banner');
like($out, qr/2026\.11\.1/,         'version shows the database version');

# error handling
($out, $rc) = run_cli('info', 'does-not-exist');
isnt($rc, 0, 'unknown package is a non-zero exit');
like($out, qr/not found/, 'unknown package reports not found');

($out, $rc) = run_cli('bogus-command');
isnt($rc, 0, 'unknown command is a non-zero exit');
like($out, qr/Unknown command/, 'unknown command is reported');

done_testing;
