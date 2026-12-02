use strict;
use warnings;
use Test::More;
use Bioconda::Packages::Package;

# Direct unit tests for the read-only record wrapper. No database or I/O: just
# construct a Package from a hashref (as Bioconda::Packages->get would) and
# exercise every accessor.

# --- a fully-populated record ---------------------------------------------
my $rec = {
    name            => 'samtools',
    current_version => '1.25',
    build_number    => 0,
    noarch          => undef,
    summary         => 'SAM/BAM/CRAM tools',
    license         => 'MIT',
    license_family  => 'MIT',
    home            => 'https://github.com/samtools/samtools',
    dev_url         => 'https://github.com/samtools/samtools',
    doc_url         => 'http://www.htslib.org/doc/',
    downloads       => 123456,
    recipe_path     => 'recipes/samtools',
    recipe_versions    => ['1.24', '1.25'],
    published_versions => ['1.23', '1.24', '1.25'],
    identifiers     => ['biotools:samtools', 'doi:10.1093/bioinformatics/btp352'],
    outputs         => ['samtools'],
    is_removed      => 0,
    removed_at      => undef,
    depends => {
        build => [ { name => 'make' }, { name => 'gcc' } ],
        host  => [ { name => 'htslib', constraint => '>=1.10' }, { name => 'zlib' } ],
        run   => [ { name => 'perl' } ],
    },
};
my $p = Bioconda::Packages::Package->new($rec);
isa_ok($p, 'Bioconda::Packages::Package');

# scalar accessors
is($p->name,            'samtools', 'name');
is($p->current_version, '1.25',     'current_version');
is($p->build_number,    0,          'build_number (zero preserved)');
is($p->license,         'MIT',      'license');
is($p->license_family,  'MIT',      'license_family');
is($p->summary,  'SAM/BAM/CRAM tools', 'summary');
is($p->home,     'https://github.com/samtools/samtools', 'home');
is($p->doc_url,  'http://www.htslib.org/doc/', 'doc_url');
is($p->downloads, 123456, 'downloads');
is($p->recipe_path, 'recipes/samtools', 'recipe_path');

# data() exposes the raw hashref
is($p->data, $rec, 'data() returns the backing hashref');

# removed flag normalises to 1/0
ok(!$p->is_removed, 'is_removed false');
is($p->is_removed, 0, 'is_removed returns 0, not undef/empty');

# list accessors
is_deeply([$p->recipe_versions],    ['1.24','1.25'],          'recipe_versions');
is_deeply([$p->published_versions], ['1.23','1.24','1.25'],   'published_versions');
is_deeply([$p->identifiers],
          ['biotools:samtools','doi:10.1093/bioinformatics/btp352'], 'identifiers');
is_deeply([$p->outputs], ['samtools'], 'outputs');

# versions() prefers published over recipe
is_deeply([$p->versions], ['1.23','1.24','1.25'],
          'versions() uses published_versions when present');

# dependencies by kind
is_deeply([$p->dependency_names('run')],   ['perl'],          'run dep names (explicit)');
is_deeply([$p->dependency_names],          ['perl'],          'run is the default kind');
is_deeply([$p->dependency_names('host')],  ['htslib','zlib'], 'host dep names');
is_deeply([$p->dependency_names('build')], ['make','gcc'],    'build dep names');
is_deeply([$p->dependency_names('all')],
          ['make','gcc','htslib','zlib','perl'],
          'all = build + host + run, in that order');

# dependency hashrefs carry the constraint
my ($htslib) = grep { $_->{name} eq 'htslib' } $p->dependencies('host');
is($htslib->{constraint}, '>=1.10', 'dependency constraint preserved');

# scalar context counts (dependencies returns a list)
is(scalar($p->dependencies('all')), 5, 'dependencies count in scalar context');

# --- a removed package ----------------------------------------------------
my $gone = Bioconda::Packages::Package->new({
    name => 'oldtool', is_removed => 1, removed_at => '2026-01-01T00:00:00Z',
    recipe_versions => ['0.1'],
});
ok($gone->is_removed, 'removed package flagged');
is($gone->removed_at, '2026-01-01T00:00:00Z', 'removed_at');
is_deeply([$gone->versions], ['0.1'],
          'versions() falls back to recipe_versions when no published');

# --- a minimal/empty record must not die ----------------------------------
my $empty = Bioconda::Packages::Package->new();
isa_ok($empty, 'Bioconda::Packages::Package');
is($empty->name, undef, 'missing scalar field is undef, not an error');
is($empty->is_removed, 0, 'is_removed defaults to 0');
is_deeply([$empty->recipe_versions], [], 'missing list field is empty list');
is_deeply([$empty->dependency_names('all')], [],
          'no depends key yields no dependency names');
is_deeply([$empty->versions], [], 'versions() empty with no data');

done_testing;
