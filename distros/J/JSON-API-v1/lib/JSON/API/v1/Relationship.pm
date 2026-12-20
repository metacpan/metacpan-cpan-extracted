package JSON::API::v1::Relationship;
our $VERSION = '0.004';
# ABSTRACT: A JSON API Relationship object according to jsonapi v1 specification

use v5.26;
use Object::Pad;

class JSON::API::v1::Relationship :does(JSON::API::v1::Roles::TO_JSON)
    :does(JSON::API::v1::Roles::MetaObject)
    :does(JSON::API::v1::Roles::Links);

use Carp qw(croak);

field $data;
field $null;

method has_data {
    return 0 unless defined $data;
    return 1 if ref $data eq 'ARRAY';
    return 1 if keys %$data;
    return 0;
}

method add_data {
    croak "Unable to add members to a to-many relationship" if ref $data eq 'ARRAY';
    my %args = @_;
    $data //= {};
    $null = 0;
    foreach (keys %args) {
        $data->{$_} = $args{$_};
    }
    return;
}

sub _identifier {
    my $identifier = shift;
    my %rv = %$identifier;
    foreach (qw(id type)) {
        croak("Unable to represent a resource identifier, $_ is missing")
            unless defined $rv{$_} && length $rv{$_};
    }
    $rv{id} = "$rv{id}";
    return \%rv;
}

method TO_JSON {
    if (!$self->has_data && !defined $data && !$null && !$self->has_links && !$self->has_meta_object) {
        croak("Unable to continue, you don't have data, links or meta set");
    }
    my @data;
    @data = (data => undef) if $null;
    if (defined $data) {
        @data = (data => ref $data eq 'ARRAY' ? [ map { _identifier($_) } @$data ] : _identifier($data))
            if $self->has_data || ref $data eq 'ARRAY';
    }
    return {
        $self->has_links       ? (links => $self->links)  : (),
        @data,
        $self->has_meta_object ? (meta  => $self->meta_object) : (),
    };
}

ADJUSTPARAMS {
    my $args = shift;
    if (exists $args->{data}) {
        my $given = delete $args->{data};
        $null = !defined $given;
        $data = ref $given eq 'ARRAY' ? [ @$given ] : $given ? { %$given } : undef;
    }
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Relationship - A JSON API Relationship object according to jsonapi v1 specification

=head1 VERSION

version 0.004

=head1 SYNOPSIS

=head1 DESCRIPTION

This module implements a JSON API object as defined by L<jsonapi.org>. This
object adheres to the v1 specification

=head1 ATTRIBUTES

=head1 METHODS

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
