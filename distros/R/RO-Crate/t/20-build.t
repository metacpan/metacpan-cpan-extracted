use strict;
use warnings;
use Test::More;
use RO::Crate;

my $c = RO::Crate->new(
    name        => 'Build test',
    description => 'a crate',
    license     => 'https://creativecommons.org/licenses/by/4.0/',
);

# mandatory core entities exist
ok($c->metadata_descriptor, 'metadata descriptor present');
ok($c->root, 'root present');
is($c->root->id, './', 'root id is ./');
ok($c->root->has_type('Dataset'), 'root is a Dataset');
is($c->metadata_descriptor->get('about')->{'@id'}, './', 'descriptor about -> root');
is($c->name, 'Build test', 'name helper reads root name');

# license as URL creates a reference + contextual CreativeWork stub
is_deeply($c->root->get('license'),
    { '@id' => 'https://creativecommons.org/licenses/by/4.0/' },
    'URL license stored as reference');
ok($c->get_entity('https://creativecommons.org/licenses/by/4.0/'), 'license entity added');

# SPDX / free-text license stays a plain string
my $c2 = RO::Crate->new(name => 'x', description => 'y', license => 'CC-BY-4.0');
is($c2->root->get('license'), 'CC-BY-4.0', 'string license kept as-is');

# add a file: appears in hasPart exactly once, even if re-added
my $f = $c->add_file('results/variants.vcf', encodingFormat => 'text/x-vcf');
ok($c->get_entity('results/variants.vcf'), 'file entity added');
my @parts = @{ $c->root->get('hasPart') };
is(scalar(grep { $_->{'@id'} eq 'results/variants.vcf' } @parts), 1, 'file in hasPart once');
$c->add_file('results/variants.vcf', name => 'Variants');
@parts = @{ $c->root->get('hasPart') };
is(scalar(grep { $_->{'@id'} eq 'results/variants.vcf' } @parts), 1, 're-add does not duplicate hasPart');
is($c->get_entity('results/variants.vcf')->get('name'), 'Variants', 're-add merges new props');

# people / linking
my $p = $c->add_person('https://orcid.org/0000-0002-1825-0097', name => 'JC');
$f->link(author => $p);
is($f->get('author')->{'@id'}, 'https://orcid.org/0000-0002-1825-0097', 'link stores reference');
my ($resolved) = $f->resolve('author');
is($resolved->get('name'), 'JC', 'resolve returns linked entity');

# classification
my %data = map { $_->id => 1 } $c->data_entities;
ok($data{'results/variants.vcf'}, 'file is a data entity');
my %ctx = map { $_->id => 1 } $c->contextual_entities;
ok($ctx{'https://orcid.org/0000-0002-1825-0097'}, 'person is contextual');
ok(!$ctx{'./'}, 'root is not contextual');

# duplicate id without merge/replace dies
eval { $c->add_entity({ '@id' => './', '@type' => 'Dataset' }); };
like($@, qr/duplicate/, 'duplicate id croaks by default');

# serialisation shape: descriptor first, root second
my $g = $c->to_jsonld->{'@graph'};
is($g->[0]{'@id'}, 'ro-crate-metadata.json', 'descriptor serialised first');
is($g->[1]{'@id'}, './', 'root serialised second');

done_testing;
