package RO::Crate::Validator;
use v5.14;
use strict;
use warnings;
use Path::Tiny qw(path);
use RO::Crate::Util qw(as_array ref_to_id is_data_ref);

our $VERSION = '0.0.1';

# ---------------------------------------------------------------------------
# Structural validation of the RO-Crate model. This is deliberately *not* a
# JSON-LD / SHACL validator: it checks the invariants the specification places
# on any conforming crate, and reports issues as a list of RO::Crate::Issue
# objects (error | warning | notice), each pointing at the offending entity.
# ---------------------------------------------------------------------------

sub validate {
    my ($class, $crate, %opt) = @_;
    my @issues;

    _check_descriptor($crate, \@issues);
    _check_root($crate, \@issues);
    _check_unique_types($crate, \@issues);
    _check_references($crate, \@issues);
    _check_files_on_disk($crate, \@issues, %opt);

    return wantarray ? @issues : \@issues;
}

sub _issue {
    my ($list, $severity, $id, $message) = @_;
    push @$list, RO::Crate::Issue->new(
        severity => $severity,
        id       => $id,
        message  => $message,
    );
}

sub _check_descriptor {
    my ($crate, $issues) = @_;
    my $desc = $crate->metadata_descriptor;
    unless ($desc) {
        _issue($issues, 'error', undef,
            'missing metadata descriptor (an entity with @id "ro-crate-metadata.json")');
        return;
    }
    _issue($issues, 'error', $desc->id, 'metadata descriptor is not of @type CreativeWork')
        unless $desc->has_type('CreativeWork');
    my $conforms = ref_to_id($desc->get('conformsTo'));
    if (!defined $conforms) {
        _issue($issues, 'error', $desc->id,
            'metadata descriptor has no conformsTo pointing at an RO-Crate version');
    }
    elsif ($conforms !~ m{w3id\.org/ro/crate/}) {
        _issue($issues, 'warning', $desc->id,
            "conformsTo '$conforms' is not a recognised RO-Crate profile URI");
    }
    my $about = ref_to_id($desc->get('about'));
    if (!defined $about) {
        _issue($issues, 'error', $desc->id, 'metadata descriptor has no "about" pointing at the root');
    }
    elsif (!$crate->get_entity($about)) {
        _issue($issues, 'error', $desc->id,
            "metadata descriptor 'about' refers to '$about', which is not in the graph");
    }
    return;
}

sub _check_root {
    my ($crate, $issues) = @_;
    my $root = $crate->root;
    unless ($root) {
        _issue($issues, 'error', undef, 'no root data entity (usually @id "./")');
        return;
    }
    _issue($issues, 'error', $root->id, 'root data entity must include @type Dataset')
        unless $root->has_type('Dataset');

    for my $required (qw(name description datePublished)) {
        my $v = $root->get($required);
        _issue($issues, 'warning', $root->id, "root is missing recommended property '$required'")
            unless defined $v && (ref $v || length "$v");
    }
    _issue($issues, 'warning', $root->id, "root is missing a 'license'")
        unless defined $root->get('license');

    my $dp = $root->get('datePublished');
    if (defined $dp && !ref $dp && $dp !~ /\A\d{4}-\d{2}-\d{2}/) {
        _issue($issues, 'warning', $root->id,
            "datePublished '$dp' is not an ISO-8601 date");
    }
    return;
}

sub _check_unique_types {
    my ($crate, $issues) = @_;
    for my $e ($crate->entities) {
        _issue($issues, 'warning', $e->id, 'entity has no @type')
            unless defined $e->type;
    }
    return;
}

# Every {"@id"=>...} reference inside hasPart must resolve to an entity;
# other local references that dangle are reported as notices.
sub _check_references {
    my ($crate, $issues) = @_;
    my $root = $crate->root or return;
    for my $ref (as_array($root->get('hasPart'))) {
        my $id = ref_to_id($ref);
        next unless defined $id;
        _issue($issues, 'warning', $root->id,
            "hasPart references '$id', which is not described in the graph")
            unless $crate->get_entity($id);
    }

    for my $e ($crate->entities) {
        for my $key ($e->keys) {
            next if $key eq 'hasPart';
            for my $v (as_array($e->get($key))) {
                next unless ref $v eq 'HASH' && exists $v->{'@id'};
                my $id = $v->{'@id'};
                next unless is_data_ref($id);
                next if $crate->get_entity($id);
                _issue($issues, 'notice', $e->id,
                    "property '$key' references '$id', not described in the graph");
            }
        }
    }
    return;
}

sub _check_files_on_disk {
    my ($crate, $issues, %opt) = @_;
    my $dir = $opt{base_dir} // $crate->base_dir;
    return unless defined $dir;
    my $root_dir = path($dir);
    for my $e ($crate->data_entities) {
        next if $e->has_type('Dataset');
        my $id = $e->id;
        next unless is_data_ref($id);
        my $file = $root_dir->child($id);
        _issue($issues, 'warning', $id, "data entity file not found on disk: $id")
            unless $file->is_file;
    }
    return;
}

# ---------------------------------------------------------------------------

package RO::Crate::Issue;
use v5.14;
use strict;
use warnings;
use Moo;
use overload '""' => \&to_string, fallback => 1;

has severity => ( is => 'ro', default => sub { 'notice' } );  # error|warning|notice
has id       => ( is => 'ro' );
has message  => ( is => 'ro', required => 1 );

sub is_error   { $_[0]->severity eq 'error' }
sub is_warning { $_[0]->severity eq 'warning' }

sub to_string {
    my ($self) = @_;
    my $where = defined $self->id ? '[' . $self->id . '] ' : '';
    return sprintf('%-7s %s%s', uc $self->severity, $where, $self->message);
}

1;

__END__

=head1 NAME

RO::Crate::Validator - structural validation of an RO-Crate

=head1 SYNOPSIS

    my @issues = RO::Crate::Validator->validate($crate, base_dir => 'my_crate');
    my @errors = grep { $_->is_error } @issues;
    print "$_\n" for @issues;

=head1 DESCRIPTION

Checks the invariants the RO-Crate specification requires of any conforming
crate: a metadata descriptor with C<conformsTo>/C<about>, a root C<Dataset>
with recommended metadata, resolvable C<hasPart> references, and (when a
C<base_dir> is known) the presence of described files on disk. Returns a list
of L<RO::Crate::Issue> objects, each stringifying to a readable line.

This is not a JSON-LD or SHACL validator; profile-specific rules belong in
profile modules.

=head1 METHODS

=over 4

=item RO::Crate::Validator->validate($crate, %opt)

Runs every structural check against C<$crate> and returns the issues found: a
list in list context, or an arrayref in scalar context. An empty result means
the crate passed every check. Options:

=over 4

=item * C<< base_dir => $dir >> - directory to resolve data-entity files
against when checking that described files exist on disk. Defaults to the
crate's own C<base_dir>; if neither is set, the on-disk check is skipped.

=back

The checks performed are: a metadata descriptor of C<@type> C<CreativeWork>
with C<conformsTo> and C<about>; a root C<Dataset> carrying the recommended
C<name>, C<description>, C<datePublished> (ISO-8601) and C<license>; every
entity having a C<@type>; resolvable C<hasPart> references; and the presence of
described data files on disk.

=back

=head1 RO::Crate::Issue

C<validate> returns objects of this class. Each represents one finding and
stringifies (via overloaded C<"">) to a readable one-line report such as
C<< WARNING [./] root is missing a 'license' >>.

=over 4

=item severity

The severity: C<error>, C<warning> or C<notice>.

=item id

The C<@id> of the offending entity, or C<undef> when the issue is not tied to a
specific entity.

=item message

The human-readable description of the issue.

=item is_error

=item is_warning

Convenience predicates for the two most significant severities.

=back

=head1 AUTHOR

Andrea Telatin <andrea.telatin@quadram.ac.uk>

=head1 COPYRIGHT AND LICENSE

Copyright (C) 2026 Quadram Institute Bioscience

This library is free software; you may redistribute it and/or modify it under
the terms of the MIT License. See the F<LICENSE> file included with this
distribution for the full text.

=cut
