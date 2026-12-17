package RO::Crate;
use v5.14;
use strict;
use warnings;
use Moo;
use Carp qw(croak carp);
use Scalar::Util qw(blessed);
use JSON::PP ();
use Path::Tiny qw(path);
use RO::Crate::Entity;
use RO::Crate::Util qw(as_array today make_ref ref_to_id is_data_ref encode_id);

our $VERSION = '0.0.1';

# The spec versions we know how to emit. Reading is version-agnostic.
my %CONTEXT = (
    '1.0' => 'https://w3id.org/ro/crate/1.0/context',
    '1.1' => 'https://w3id.org/ro/crate/1.1/context',
    '1.2' => 'https://w3id.org/ro/crate/1.2/context',
    '1.3' => 'https://w3id.org/ro/crate/1.3/context',
);
my %CONFORMS = (
    '1.0' => 'https://w3id.org/ro/crate/1.0',
    '1.1' => 'https://w3id.org/ro/crate/1.1',
    '1.2' => 'https://w3id.org/ro/crate/1.2',
    '1.3' => 'https://w3id.org/ro/crate/1.3',
);

use constant {
    METADATA_FILE => 'ro-crate-metadata.json',
    LEGACY_FILE   => 'ro-crate-metadata.jsonld',
    ROOT_ID       => './',
};

# --- attributes -----------------------------------------------------------

has version => ( is => 'rw', default => sub { '1.1' } );
has context => ( is => 'rw' );               # string or arrayref
has _index  => ( is => 'ro', default => sub { {} } );   # @id => Entity
has _order  => ( is => 'ro', default => sub { [] } );   # @id in insertion order
has base_dir => ( is => 'rw' );              # on-disk directory, when known
has _bare   => ( is => 'ro', default => sub { 0 } );    # skip auto-init (internal)

sub BUILD {
    my ($self, $args) = @_;
    $self->context($CONTEXT{ $self->version } // $CONTEXT{'1.1'})
        unless defined $self->context;
    return if $self->_bare;
    $self->_ensure_core($args);
}

# Create the two mandatory entities (metadata descriptor + root dataset),
# filling defaults from constructor args without clobbering existing values.
sub _ensure_core {
    my ($self, $args) = @_;
    $args ||= {};

    my $root = $self->get_entity(ROOT_ID)
        || $self->add_entity(RO::Crate::Entity->new(id => ROOT_ID, type => 'Dataset'));
    $root->set_default('@type' => 'Dataset');
    $root->set_default(name          => $args->{name}        // 'My RO-Crate');
    $root->set_default(description    => $args->{description} // '');
    $root->set_default(datePublished  => $args->{datePublished} // today());
    $root->set_default(hasPart       => []);
    if (defined $args->{license}) { $self->set_license($args->{license}) }

    my $desc = $self->get_entity(METADATA_FILE)
        || $self->add_entity(RO::Crate::Entity->new(id => METADATA_FILE));
    $desc->set('@type' => 'CreativeWork');
    $desc->set(conformsTo => { '@id' => $CONFORMS{ $self->version } // $CONFORMS{'1.1'} });
    $desc->set(about      => { '@id' => $root->id });
    return $self;
}

# --- graph primitives -----------------------------------------------------

sub add_entity {
    my ($self, $thing, %opt) = @_;
    my $e = blessed($thing) && $thing->isa('RO::Crate::Entity')
        ? $thing
        : RO::Crate::Entity->new(ref $thing eq 'HASH' ? $thing : { '@id' => $thing });
    my $id = $e->id;
    croak "entity has no \@id" unless defined $id;

    if (exists $self->_index->{$id}) {
        if ($opt{replace}) {
            # keep position; swap stored object
        }
        elsif ($opt{merge}) {
            my $existing = $self->_index->{$id};
            $existing->set($_ => $e->get($_)) for grep { $_ ne '@id' } $e->keys;
            return $existing;
        }
        else {
            croak "duplicate \@id '$id' (use replace => 1 or merge => 1)";
        }
    }
    else {
        push @{ $self->_order }, $id;
    }
    $e->crate($self);
    $self->_index->{$id} = $e;
    return $e;
}

sub get_entity {
    my ($self, $id) = @_;
    $id = ref_to_id($id) if ref $id;
    return undef unless defined $id;
    return $self->_index->{$id};
}

sub has_entity { return defined $_[0]->get_entity($_[1]) }

sub remove_entity {
    my ($self, $id) = @_;
    $id = ref_to_id($id) if ref $id;
    return undef unless defined $id && exists $self->_index->{$id};
    @{ $self->_order } = grep { $_ ne $id } @{ $self->_order };
    return delete $self->_index->{$id};
}

# All entities in a stable order: descriptor, root, then insertion order.
sub entities {
    my ($self) = @_;
    my %special = (METADATA_FILE() => 1, $self->root_id => 1);
    my @ordered;
    push @ordered, $self->metadata_descriptor if $self->metadata_descriptor;
    push @ordered, $self->root                 if $self->root;
    for my $id (@{ $self->_order }) {
        next if $special{$id};
        push @ordered, $self->_index->{$id};
    }
    return @ordered;
}

sub count { return scalar @{ $_[0]->_order } }

# --- distinguished entities ----------------------------------------------

sub metadata_descriptor {
    my ($self) = @_;
    return $self->get_entity(METADATA_FILE) || $self->get_entity(LEGACY_FILE);
}

sub root_id {
    my ($self) = @_;
    my $desc = $self->metadata_descriptor;
    my $about = $desc ? ref_to_id($desc->get('about')) : undef;
    return $about // ROOT_ID;
}

sub root { return $_[0]->get_entity($_[0]->root_id) }

# --- classification -------------------------------------------------------

# Data entities: everything the root dataset references via hasPart.
sub data_entities {
    my ($self) = @_;
    my $root = $self->root or return ();
    my @out;
    for my $ref (as_array($root->get('hasPart'))) {
        my $e = $self->get_entity(ref_to_id($ref));
        push @out, $e if $e;
    }
    return @out;
}

# Contextual entities: not the descriptor, not the root, not data entities.
sub contextual_entities {
    my ($self) = @_;
    my %data = map { $_->id => 1 } $self->data_entities;
    my %skip = (METADATA_FILE() => 1, LEGACY_FILE() => 1, $self->root_id => 1, %data);
    return grep { !$skip{ $_->id } } map { $self->_index->{$_} } @{ $self->_order };
}

# --- high-level builders --------------------------------------------------

sub add_file {
    my ($self, $path, %props) = @_;
    my $id = delete $props{id} // encode_id($path);
    my $e  = $self->add_entity(
        RO::Crate::Entity->new(id => $id, type => 'File', %props),
        merge => 1,
    );
    $self->_attach_to_root($e);
    return $e;
}

sub add_dataset {
    my ($self, $path, %props) = @_;
    my $id = delete $props{id} // encode_id($path);
    $id .= '/' unless $id =~ m{/\z} || is_data_ref($id) == 0;
    my $e  = $self->add_entity(
        RO::Crate::Entity->new(id => $id, type => 'Dataset', %props),
        merge => 1,
    );
    $self->_attach_to_root($e);
    return $e;
}

sub add_person {
    my ($self, $id, %props) = @_;
    return $self->add_entity(
        RO::Crate::Entity->new(id => $id, type => 'Person', %props),
        merge => 1,
    );
}

sub add_organization {
    my ($self, $id, %props) = @_;
    return $self->add_entity(
        RO::Crate::Entity->new(id => $id, type => 'Organization', %props),
        merge => 1,
    );
}

sub add_contextual_entity {
    my ($self, $id, $type, %props) = @_;
    return $self->add_entity(
        RO::Crate::Entity->new(id => $id, type => $type, %props),
        merge => 1,
    );
}

sub _attach_to_root {
    my ($self, $entity) = @_;
    my $root = $self->root or return;
    my %have = map { ref_to_id($_) => 1 } as_array($root->get('hasPart'));
    $root->append(hasPart => { '@id' => $entity->id }) unless $have{ $entity->id };
    return;
}

# license may be a URL (-> reference + CreativeWork stub) or free text.
sub set_license {
    my ($self, $license) = @_;
    my $root = $self->root or croak "no root dataset";
    if (blessed($license) || ref $license eq 'HASH') {
        $root->set(license => make_ref($license));
    }
    elsif ($license =~ m{\Ahttps?://} || $license =~ m{\Aurn:}) {
        $root->set(license => { '@id' => $license });
        $self->add_entity(
            RO::Crate::Entity->new(id => $license, type => 'CreativeWork'),
            merge => 1,
        );
    }
    else {
        $root->set(license => $license);   # SPDX id / free text, as-is
    }
    return $self;
}

# --- metadata-level helpers ----------------------------------------------

sub name        { my $s = shift; $s->_root_prop('name',        @_) }
sub description { my $s = shift; $s->_root_prop('description', @_) }
sub date_published { my $s = shift; $s->_root_prop('datePublished', @_) }

sub _root_prop {
    my ($self, $key, @val) = @_;
    my $root = $self->root or return undef;
    return $root->set($key, $val[0]) if @val;
    return $root->get($key);
}

# --- serialisation --------------------------------------------------------

sub to_jsonld {
    my ($self) = @_;
    return {
        '@context' => $self->context,
        '@graph'   => [ map { $_->as_jsonld } $self->entities ],
    };
}

sub _json {
    return JSON::PP->new->utf8->canonical->pretty->space_before(0)->indent_length(4);
}

sub to_json {
    my ($self) = @_;
    return _json()->encode($self->to_jsonld);
}

# Write ro-crate-metadata.json into $dir. Options:
#   with_size     => 1   stat local data files and set contentSize
#   checksum      => 'sha256' | 'sha512' | 'sha1' | 'md5'   add hash property
sub write {
    my ($self, $dir, %opt) = @_;
    $dir = $self->base_dir unless defined $dir;
    croak "write() needs a target directory" unless defined $dir;
    my $root_dir = path($dir);
    $root_dir->mkpath unless $root_dir->is_dir;

    if ($opt{with_size} || $opt{checksum}) {
        $self->_stat_data_entities($root_dir, %opt);
    }

    my $out = $root_dir->child(METADATA_FILE);
    $out->spew_raw($self->to_json);
    $self->base_dir("$root_dir");
    return "$out";
}

sub _stat_data_entities {
    my ($self, $root_dir, %opt) = @_;
    for my $e ($self->data_entities) {
        next if $e->has_type('Dataset');
        my $id = $e->id;
        next unless is_data_ref($id);
        my $file = $root_dir->child($id);
        next unless $file->is_file;
        $e->set(contentSize => $file->stat->size . '') if $opt{with_size};
        if (my $algo = $opt{checksum}) {
            require RO::Crate::Bio;
            my ($prop, $hex) = RO::Crate::Bio::_checksum("$file", $algo);
            $e->set($prop => $hex) if defined $hex;
        }
    }
    return;
}

# --- reading --------------------------------------------------------------

sub from_jsonld {
    my ($class, $data, %opt) = @_;
    croak "from_jsonld expects a hashref" unless ref $data eq 'HASH';
    my $graph = $data->{'@graph'};
    croak "metadata has no \@graph array" unless ref $graph eq 'ARRAY';

    my $self = $class->new(_bare => 1, %opt);
    $self->context($data->{'@context'}) if exists $data->{'@context'};

    for my $node (@$graph) {
        next unless ref $node eq 'HASH';
        $self->add_entity(RO::Crate::Entity->new(properties => $node), merge => 1);
    }

    # Infer version from the descriptor's conformsTo, when recognisable.
    if (my $desc = $self->metadata_descriptor) {
        my $c = ref_to_id($desc->get('conformsTo')) // '';
        for my $v (sort keys %CONFORMS) {
            if ($c eq $CONFORMS{$v}) { $self->version($v); last }
        }
    }
    return $self;
}

sub from_json {
    my ($class, $json, %opt) = @_;
    my $data = JSON::PP->new->utf8->decode(
        utf8::is_utf8($json) ? do { my $c = $json; utf8::encode($c); $c } : $json
    );
    return $class->from_jsonld($data, %opt);
}

# Load from a file or a crate directory.
sub load {
    my ($class, $target, %opt) = @_;
    my $p = path($target);
    my ($file, $dir);
    if ($p->is_dir) {
        $dir  = $p;
        $file = $p->child(METADATA_FILE);
        $file = $p->child(LEGACY_FILE) if !$file->is_file && $p->child(LEGACY_FILE)->is_file;
    }
    else {
        $file = $p;
        $dir  = $p->parent;
    }
    croak "no metadata file at $target" unless $file->is_file;
    my $self = $class->from_json($file->slurp_raw, %opt);
    $self->base_dir("$dir");
    return $self;
}

# --- validation (delegates) ----------------------------------------------

sub validate {
    my ($self, %opt) = @_;
    require RO::Crate::Validator;
    return RO::Crate::Validator->validate($self, %opt);
}

1;

__END__

=head1 NAME

RO::Crate - read, build, and write RO-Crate (Research Object Crate) metadata

=head1 SYNOPSIS

    use RO::Crate;

    my $crate = RO::Crate->new(
        name        => 'E. coli variant calling',
        description => 'SNP calls from run 42',
        license     => 'https://creativecommons.org/licenses/by/4.0/',
    );

    my $author = $crate->add_person(
        'https://orcid.org/0000-0002-1825-0097',
        name => 'Josiah Carberry',
    );

    my $vcf = $crate->add_file('results/variants.vcf',
        encodingFormat => 'text/x-vcf',
    );
    $vcf->link(author => $author);

    $crate->write('my_crate/', with_size => 1, checksum => 'sha256');

    # Round-trip an existing crate, preserving every property.
    my $loaded = RO::Crate->load('my_crate/');
    say $loaded->name;
    my @issues = $loaded->validate;

=head1 DESCRIPTION

RO-Crate is a lightweight way to package research data with structured,
machine-readable metadata in a single C<ro-crate-metadata.json> file
(flattened JSON-LD). This module reads, builds and writes that file with no
reliance on heavyweight JSON-LD tooling.

The internal model mirrors the flattened graph exactly: an ordered set of
L<RO::Crate::Entity> nodes indexed by C<@id>. Because each entity keeps its raw
JSON-LD hash, properties this module does not model are preserved across a
read/modify/write cycle, so you can safely edit crates produced by other tools.

=head1 CONSTRUCTOR

=head2 new

    my $crate = RO::Crate->new(%args);

Creates a new crate, pre-populated with the two mandatory entities every
conforming crate must have: the metadata descriptor (C<@id>
C<ro-crate-metadata.json>) and the root dataset (C<@id> C<./>). Recognised
arguments, all optional:

=over 4

=item * C<name> - human-readable name of the root dataset (default C<My RO-Crate>).

=item * C<description> - free-text description of the root dataset.

=item * C<license> - a license; see C<set_license> for accepted forms.

=item * C<datePublished> - ISO-8601 date; defaults to today (UTC).

=item * C<version> - RO-Crate spec version to emit: C<1.0>, C<1.1> (default),
C<1.2> or C<1.3>. This sets the C<@context> and C<conformsTo> URIs.

=item * C<base_dir> - the on-disk directory associated with the crate, when
known. Usually set for you by C<load> and C<write>.

=back

=head1 METHODS

=head2 Graph primitives

=over 4

=item add_entity($thing, %opt)

Adds an entity to the graph and returns it. C<$thing> may be an
L<RO::Crate::Entity>, a hashref of JSON-LD properties, or a bare C<@id> string.
By default a duplicate C<@id> is fatal; pass C<< replace => 1 >> to overwrite
the stored object in place, or C<< merge => 1 >> to merge the new properties
into the existing entity (returning that existing entity).

=item get_entity($id)

Returns the L<RO::Crate::Entity> with the given C<@id>, or C<undef>. C<$id> may
be a string, a C<< {"@id"=>...} >> reference, or an Entity.

=item has_entity($id)

True if an entity with that C<@id> is present.

=item remove_entity($id)

Removes and returns the entity with that C<@id>, or C<undef> if absent.

=item entities

Returns all entities in a stable order: the metadata descriptor first, then the
root dataset, then everything else in insertion order. This is the order used
for serialisation.

=item count

Number of entities in the graph.

=back

=head2 Distinguished entities

=over 4

=item metadata_descriptor

Returns the metadata descriptor entity (C<ro-crate-metadata.json>, or the legacy
C<.jsonld> name), or C<undef>.

=item root

Returns the root data entity (the C<Dataset> the descriptor points at via
C<about>), or C<undef>.

=item root_id

Returns the C<@id> of the root data entity (C<./> by default).

=back

=head2 Classification

=over 4

=item data_entities

Returns the data entities: every entity the root dataset references through
C<hasPart>.

=item contextual_entities

Returns the contextual entities: everything that is not the descriptor, the
root, or a data entity (people, organizations, licenses, and so on).

=back

=head2 High-level builders

Each builder returns the L<RO::Crate::Entity> it created (or merged into), so
calls can be chained with the entity's own methods.

=over 4

=item add_file($path, %props)

Adds a C<File> data entity and links it into the root's C<hasPart>. The C<@id>
is derived from C<$path> (percent-encoded) unless you pass an explicit
C<< id => ... >>. Any remaining C<%props> become JSON-LD properties.

=item add_dataset($path, %props)

Like C<add_file> but adds a C<Dataset> (directory) data entity; a trailing
slash is added to the C<@id> when appropriate.

=item add_person($id, %props)

Adds (or merges) a C<Person> contextual entity. C<$id> is typically an ORCID
URL.

=item add_organization($id, %props)

Adds (or merges) an C<Organization> contextual entity, e.g. a ROR URL.

=item add_contextual_entity($id, $type, %props)

Adds (or merges) a contextual entity of an arbitrary C<$type>.

=item set_license($license)

Sets the root dataset's C<license>. If C<$license> is an Entity or a
C<< {"@id"=>...} >> hashref it is stored as a reference; if it is a URL (or a
C<urn:>) a C<< {"@id"=>...} >> reference is stored and a stub C<CreativeWork>
contextual entity is created for it; any other string (e.g. an SPDX id) is
stored verbatim. Returns the crate.

=back

=head2 Metadata helpers

=over 4

=item name, description, date_published

Get or set the corresponding property on the root dataset. Called with no
argument they return the current value; called with one they set it and return
it.

=back

=head2 Serialisation

=over 4

=item to_jsonld

Returns the crate as a Perl hashref with C<@context> and C<@graph> keys
(flattened JSON-LD).

=item to_json

Returns the crate as a canonical, pretty-printed JSON string (UTF-8).

=item write($dir, %opt)

Writes C<ro-crate-metadata.json> into C<$dir> (creating the directory if
needed), sets C<base_dir>, and returns the path written. C<$dir> defaults to
the crate's C<base_dir>. Options:

=over 4

=item * C<< with_size => 1 >> - stat each local data file and set its
C<contentSize>.

=item * C<< checksum => 'sha256' >> - compute a digest of each local data file
and record it (also C<sha1>, C<sha384>, C<sha512>, C<md5>).

=back

=back

=head2 Reading

=over 4

=item RO::Crate->load($target, %opt)

Loads a crate from a metadata file, or from a directory containing one, and
sets C<base_dir>. Returns a new C<RO::Crate>.

=item RO::Crate->from_json($json, %opt)

Parses a JSON string into a crate.

=item RO::Crate->from_jsonld($hashref, %opt)

Builds a crate from an already-decoded JSON-LD hashref (with C<@graph>). The
spec version is inferred from the descriptor's C<conformsTo> when recognisable.

=back

=head2 Validation

=over 4

=item validate(%opt)

Validates the crate's structure and returns a list of L<RO::Crate::Issue>
objects (empty when clean). Delegates to L<RO::Crate::Validator>; see there for
options such as C<base_dir>.

=back

=head1 SEE ALSO

L<RO::Crate::Entity>, L<RO::Crate::Validator>, L<RO::Crate::Bio>,
the C<rocrate> command-line tool, and L<https://www.researchobject.org/ro-crate/>.

=head1 AUTHOR

Andrea Telatin <andrea.telatin@quadram.ac.uk>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Quadram Institute Bioscience

This library is free software; you may redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file included with this
distribution for the full text.

=cut
