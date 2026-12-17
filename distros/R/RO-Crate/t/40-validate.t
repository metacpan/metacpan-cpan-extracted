use strict;
use warnings;
use Test::More;
use RO::Crate;

# A freshly built crate with all recommended metadata is clean.
my $good = RO::Crate->new(
    name => 'Good', description => 'ok',
    license => 'CC-BY-4.0',
);
my @i = $good->validate;
is(scalar(grep { $_->is_error } @i), 0, 'well-formed crate has no errors');

# Missing recommended root metadata -> warnings, not errors.
my $bare = RO::Crate->new(_bare => 1);
$bare->add_entity({ '@id' => 'ro-crate-metadata.json', '@type' => 'CreativeWork',
    about => { '@id' => './' }, conformsTo => { '@id' => 'https://w3id.org/ro/crate/1.1' } });
$bare->add_entity({ '@id' => './', '@type' => 'Dataset' });
@i = $bare->validate;
is(scalar(grep { $_->is_error } @i), 0, 'bare-but-structural crate has no errors');
ok(scalar(grep { $_->is_warning } @i) >= 3, 'missing name/description/datePublished/license warn');

# Structural breakage -> errors.
my $broken = RO::Crate->new(_bare => 1);
$broken->add_entity({ '@id' => 'ro-crate-metadata.json', '@type' => 'CreativeWork',
    about => { '@id' => './' } });   # no conformsTo, no root
@i = $broken->validate;
my @errs = grep { $_->is_error } @i;
ok(scalar(@errs) >= 2, 'missing conformsTo and root produce errors');
like("@errs", qr/conformsTo/, 'conformsTo error reported');
like("@errs", qr/root/,       'missing root reported');

# Dangling hasPart reference warns.
my $dangle = RO::Crate->new(name => 'd', description => 'd', license => 'CC0-1.0');
$dangle->root->append(hasPart => { '@id' => 'ghost.txt' });
@i = $dangle->validate;
ok(scalar(grep { "$_" =~ /ghost\.txt/ && $_->is_warning } @i), 'dangling hasPart warns');

# Issue stringification is readable and severity-tagged.
my ($one) = grep { $_->is_warning } @i;
like("$one", qr/^WARNING/, 'issue stringifies with severity');

done_testing;
