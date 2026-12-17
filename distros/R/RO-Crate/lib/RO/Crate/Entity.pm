package RO::Crate::Entity;
use v5.14;
use strict;
use warnings;
use Moo;
use Scalar::Util qw(blessed weaken);
use RO::Crate::Util qw(as_array make_ref ref_to_id);

our $VERSION = '0.0.1';

# ---------------------------------------------------------------------------
# An entity is a node in the flattened RO-Crate @graph. The raw JSON-LD hash
# (including @id and @type) is the single source of truth, so any property we
# do not model explicitly survives a read -> modify -> write round trip.
# ---------------------------------------------------------------------------

has properties => (
    is      => 'ro',
    default => sub { {} },
);

has crate => (
    is       => 'rw',
    weak_ref => 1,
    required => 0,
);

sub BUILDARGS {
    my ($class, @args) = @_;
    my %args = (@args == 1 && ref $args[0] eq 'HASH') ? %{ $args[0] } : @args;

    my $props = delete $args{properties};
    $props = { %{ $props || {} } };   # shallow copy so callers keep their hash

    if (defined(my $id = delete $args{id}))   { $props->{'@id'}   = $id }
    if (exists $args{type})                   { $props->{'@type'} = delete $args{type} }

    my $crate = delete $args{crate};

    # Any remaining named args are treated as JSON-LD properties.
    $props->{$_} = $args{$_} for keys %args;

    $props->{'@id'} = '#' . _gen_id() unless defined $props->{'@id'};

    return {
        properties => $props,
        (defined $crate ? (crate => $crate) : ()),
    };
}

my $counter = 0;
sub _gen_id { return sprintf('%s-%d', time, ++$counter) }

# --- identity -------------------------------------------------------------

sub id {
    my ($self, $new) = @_;
    if (@_ > 1) { $self->properties->{'@id'} = $new; return $self }
    return $self->properties->{'@id'};
}

# @type as a list (always), regardless of scalar/array storage.
sub types {
    my ($self) = @_;
    return as_array($self->properties->{'@type'});
}

sub type {
    my ($self, $new) = @_;
    if (@_ > 1) { $self->properties->{'@type'} = $new; return $self }
    return $self->properties->{'@type'};
}

sub has_type {
    my ($self, $want) = @_;
    return scalar grep { $_ eq $want } $self->types;
}

# --- generic property access ---------------------------------------------

sub get {
    my ($self, $key) = @_;
    return $self->properties->{$key};
}

sub has_property {
    my ($self, $key) = @_;
    return exists $self->properties->{$key};
}

sub set {
    my ($self, $key, $value) = @_;
    $self->properties->{$key} = $value;
    return $self;
}

# Set only if currently absent; returns the entity for chaining.
sub set_default {
    my ($self, $key, $value) = @_;
    $self->properties->{$key} = $value
        unless exists $self->properties->{$key} && defined $self->properties->{$key};
    return $self;
}

sub delete_property {
    my ($self, $key) = @_;
    return delete $self->properties->{$key};
}

sub keys {
    my ($self) = @_;
    return sort keys %{ $self->properties };
}

# Append a value to a (possibly scalar / absent) property, making it a list.
sub append {
    my ($self, $key, @values) = @_;
    my $cur = $self->properties->{$key};
    my $was_array = ref $cur eq 'ARRAY';
    my @list = defined $cur ? as_array($cur) : ();
    push @list, @values;
    # Stay an array if we already were one (e.g. hasPart => []), or if more
    # than one value now; a lone new value on an absent property stays scalar,
    # which is the idiomatic JSON-LD shape.
    $self->properties->{$key} = ($was_array || @list > 1) ? [@list] : $list[0];
    return $self;
}

# --- typed linking --------------------------------------------------------
# Link this entity to another via a property, storing a {"@id"=>...} node.
# $target may be an Entity, a {"@id"=>...} hash, or a bare id string.
sub link {
    my ($self, $property, $target, %opt) = @_;
    my $ref = make_ref($target);
    return $self unless defined $ref;
    if ($opt{multi}) { $self->append($property, $ref) }
    else             { $self->set($property, $ref) }
    return $self;
}

# Resolve a reference-valued property to Entity object(s), via the crate.
sub resolve {
    my ($self, $property) = @_;
    my $crate = $self->crate or return ();
    my @out;
    for my $v (as_array($self->properties->{$property})) {
        my $id = ref_to_id($v);
        next unless defined $id;
        my $e = $crate->get_entity($id);
        push @out, $e if $e;
    }
    return wantarray ? @out : $out[0];
}

# What we hand to the serializer.
sub as_jsonld { return $_[0]->properties }

1;

__END__

=head1 NAME

RO::Crate::Entity - a node in an RO-Crate metadata graph

=head1 SYNOPSIS

    my $e = RO::Crate::Entity->new(
        id   => 'reads/sample.fastq.gz',
        type => 'File',
        name => 'Sample reads',
    );
    $e->set(encodingFormat => 'application/gzip');
    $e->link(author => $person, multi => 1);

=head1 DESCRIPTION

An entity wraps the raw JSON-LD node hash. That hash is the single source of
truth, so properties this class does not model explicitly are preserved across
a read/modify/write cycle. C<@id> and C<@type> live in the hash alongside every
other property.

=head1 CONSTRUCTOR

=head2 new

    my $e = RO::Crate::Entity->new(
        id   => '@id string',       # defaults to an auto-generated "#..." id
        type => 'File',             # scalar or arrayref of @type values
        %other_json_ld_properties,
    );

    my $e = RO::Crate::Entity->new(properties => \%raw_jsonld_node);

Any named argument other than C<id>, C<type>, C<properties> and C<crate> is
stored as a JSON-LD property. The C<properties> hashref is shallow-copied, so
the caller's hash is left untouched.

=head1 METHODS

=head2 Identity and type

=over 4

=item id

=item id($new_id)

Get or set the C<@id>. The setter returns the entity for chaining.

=item type

=item type($new_type)

Get or set C<@type> (a scalar or arrayref).

=item types

Returns C<@type> as a list, whatever its stored shape.

=item has_type($type)

True if C<$type> is among the entity's types.

=back

=head2 Property access

=over 4

=item get($key)

Returns the raw value of a property, or C<undef>.

=item set($key, $value)

Sets a property; returns the entity.

=item set_default($key, $value)

Sets a property only if it is currently absent or undefined; returns the entity.

=item has_property($key)

True if the property exists (even if undef).

=item delete_property($key)

Deletes and returns the property's value.

=item append($key, @values)

Appends one or more values to a property, coercing a scalar or absent value
into a list as needed; returns the entity.

=item keys

Returns the property names, sorted.

=back

=head2 Linking and resolution

=over 4

=item link($property, $target, multi => 0|1)

Stores a C<{"@id"=>...}> reference to another entity under C<$property>.
C<$target> may be an Entity, a C<{"@id"=>...}> hashref, or a bare C<@id> string.
With C<< multi => 1 >> the reference is appended (building a list); otherwise it
replaces the property. Returns the entity.

=item resolve($property)

Follows reference-valued properties back to the L<RO::Crate::Entity> objects
they point at, via the owning crate (returns nothing if the entity has no
crate). Returns a list in list context, or the first match in scalar context.

=back

=head2 Serialisation

=over 4

=item as_jsonld

Returns the raw JSON-LD node hashref handed to the serialiser.

=item crate

=item crate($crate)

Get or set the owning L<RO::Crate> (held as a weak reference). Set for you when
the entity is added to a crate.

=back

=head1 AUTHOR

Andrea Telatin <andrea.telatin@quadram.ac.uk>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Quadram Institute Bioscience

This library is free software; you may redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file included with this
distribution for the full text.

=cut
