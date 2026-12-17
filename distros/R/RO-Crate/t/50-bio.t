use strict;
use warnings;
use Test::More;
use Path::Tiny;
use RO::Crate::Bio qw(detect annotate);
use RO::Crate::Entity;

# Filename-based detection, including compression peeling.
my %expect = (
    'sample.fastq'       => [ 'fastq', 'text/x-fastq', undef ],
    'sample.fq.gz'       => [ 'fastq', 'text/x-fastq', 'gzip' ],
    'ref.fasta'          => [ 'fasta', 'text/x-fasta', undef ],
    'genome.fna'         => [ 'fasta', 'text/x-fasta', undef ],
    'aln.sam'            => [ 'sam',   'text/x-sam',   undef ],
    'aln.bam'            => [ 'bam',   'application/x-bam', undef ],
    'reads.cram'         => [ 'cram',  'application/x-cram', undef ],
    'calls.vcf'          => [ 'vcf',   'text/x-vcf',   undef ],
    'calls.vcf.gz'       => [ 'vcf',   'text/x-vcf',   'gzip' ],
    'ann.gff3'           => [ 'gff',   'text/x-gff3',  undef ],
    'genes.gtf'          => [ 'gtf',   'text/x-gtf',   undef ],
    'regions.bed'        => [ 'bed',   'text/x-bed',   undef ],
    'tree.nwk'           => [ 'newick','text/x-nh',    undef ],
    'table.tsv'          => [ 'tsv',   'text/tab-separated-values', undef ],
);

for my $name (sort keys %expect) {
    my ($fmt, $mime, $comp) = @{ $expect{$name} };
    my $info = detect($name);
    ok($info, "detect $name") or next;
    is($info->{format}, $fmt, "  format $name");
    is($info->{encodingFormat}, $mime, "  mime $name");
    like($info->{edam}, qr{^http://edamontology\.org/format_\d+$}, "  edam uri $name");
    is($info->{compression}, $comp, "  compression $name");
}

is(detect('notes.readme'), undef, 'unknown extension -> undef');
is(detect(''), undef, 'empty path -> undef');

# Magic-byte fallback when the extension is unknown.
my $tmp = Path::Tiny->tempfile;
$tmp->spew_raw(">seq1\nACGTACGT\n");
my $magic = detect("$tmp");
ok($magic && $magic->{format} eq 'fasta', 'magic-byte FASTA detection by content');

# annotate() writes encodingFormat as [mime, {@id=>EDAM}].
my $e = RO::Crate::Entity->new(id => 'x.fastq.gz', type => 'File');
my $got = annotate($e, 'x.fastq.gz');
ok($got, 'annotate returns info');
my $ef = $e->get('encodingFormat');
is(ref $ef, 'ARRAY', 'encodingFormat is an array');
is($ef->[0], 'text/x-fastq', 'first element is the media type');
is($ef->[1]{'@id'}, 'http://edamontology.org/format_1930', 'second element is the EDAM term');

# checksum helper
my $cf = Path::Tiny->tempfile;
$cf->spew_raw('hello');
my ($prop, $hex) = RO::Crate::Bio::checksum("$cf", 'sha256');
is($prop, 'sha256', 'checksum property name');
is($hex, '2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824',
    'sha256 of "hello" is correct');

done_testing;
