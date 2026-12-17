use strict;
use warnings;
use Test::More;
use Path::Tiny qw(path tempdir);
use RO::Crate;
use RO::Crate::CLI;

$ENV{NO_COLOR} = 1;   # deterministic output

# Capture STDOUT from a CLI invocation; return (exit_code, stdout).
sub run_cli {
    my (@argv) = @_;
    my $out = '';
    my $err = '';
    my $rc;
    {
        local (*STDOUT, *STDERR);
        open STDOUT, '>', \$out or die;
        open STDERR, '>', \$err or die;
        $rc = RO::Crate::CLI->run(@argv);
    }
    return ($rc, $out);
}

my $dir = tempdir;
path($dir, 'ref.fasta')->spew_raw(">s\nACGT\n");
path($dir, 'reads.fastq')->spew_raw("\@r\nACGT\n+\nIIII\n");

# init
my ($rc) = run_cli('init', "$dir",
    '--name', 'CLI test', '--description', 'd', '--license', 'CC-BY-4.0',
    '--author', 'https://orcid.org/0000-0002-1825-0097=Josiah Carberry');
is($rc, 0, 'init exits 0');
ok(path($dir, 'ro-crate-metadata.json')->is_file, 'metadata written');

# add with checksum + format detection
($rc) = run_cli('add', 'ref.fasta', 'reads.fastq', '-C', "$dir", '--checksum', 'sha256');
is($rc, 0, 'add exits 0');

my $crate = RO::Crate->load($dir);
ok($crate->get_entity('ref.fasta'), 'ref.fasta entity exists');
is($crate->get_entity('ref.fasta')->get('encodingFormat')->[0], 'text/x-fasta', 'format detected');
ok($crate->get_entity('reads.fastq')->get('sha256'), 'checksum computed');
ok(!$crate->get_entity('ref.fasta')->has_property('merge'), 'no stray merge property leaked');

# person as author
($rc) = run_cli('person', '-C', "$dir",
    '--orcid', 'https://orcid.org/0000-0001-0002-0003', '--name', 'Second Author', '--author');
is($rc, 0, 'person exits 0');
$crate = RO::Crate->load($dir);
my @authors = $crate->root->resolve('author');
is(scalar @authors, 2, 'two authors after person --author');

# validate
my ($vrc, $vout) = run_cli('validate', "$dir");
is($vrc, 0, 'validate of good crate exits 0');

# describe
my ($drc, $dout) = run_cli('describe', "$dir");
is($drc, 0, 'describe exits 0');
like($dout, qr/CLI test/, 'describe shows name');
like($dout, qr/ref\.fasta/, 'describe lists a file');

# json whole + single
my ($jrc, $jout) = run_cli('json', "$dir");
is($jrc, 0, 'json exits 0');
like($jout, qr/"\@graph"/, 'json prints the graph');
(my $j2rc, my $j2out) = run_cli('json', "$dir", '--id', 'reads.fastq');
like($j2out, qr/reads\.fastq/, 'json --id prints one entity');

# unknown command -> non-zero
my ($urc) = run_cli('frobnicate');
isnt($urc, 0, 'unknown command returns non-zero');

# validate a structurally broken crate -> non-zero
my $bad = tempdir;
path($bad, 'ro-crate-metadata.json')->spew_raw('{"@context":"x","@graph":[{"@id":"ro-crate-metadata.json","@type":"CreativeWork","about":{"@id":"./"}}]}');
my ($brc) = run_cli('validate', "$bad");
isnt($brc, 0, 'validate of broken crate returns non-zero');

done_testing;
