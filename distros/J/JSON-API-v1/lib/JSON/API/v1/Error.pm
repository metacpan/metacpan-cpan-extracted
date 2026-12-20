package JSON::API::v1::Error;
our $VERSION = '0.004';
# ABSTRACT: A JSON API error object according to jsonapi.org v1 specification

use v5.26;
use Object::Pad;

class JSON::API::v1::Error :does(JSON::API::v1::Roles::TO_JSON)
    :does(JSON::API::v1::Roles::MetaObject)
    :does(JSON::API::v1::Roles::Links);

use Carp qw(croak);

field $id :reader :param = undef;
field $status :reader :param = undef;
field $code :reader :param = undef;
field $title :reader :param = undef;
field $detail :reader :param = undef;
field $source :reader :param = undef;

method TO_JSON {
    my %rv;
    foreach (qw(id status code title detail source links)) {
        my $has = 'has_' . $_;
        if ($self->$has) {
            $rv{$_} = $self->$_;
        }
    }
    $rv{status} = "$rv{status}" if exists $rv{status};
    $rv{meta} = $self->meta_object if $self->has_meta_object;

    croak("Unable to represent an error object, it needs at least one member")
        unless %rv;
    return \%rv;
}

method has_id {
    return 1 if defined $id;
    return 0;
}

method has_status {
    return 1 if defined $status;
    return 0;
}

method has_code {
    return 1 if defined $code;
    return 0;
}

method has_title {
    return 1 if defined $title;
    return 0;
}

method has_detail {
    return 1 if defined $detail;
    return 0;
}

method has_source {
    return 1 if defined $source;
    return 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Error - A JSON API error object according to jsonapi.org v1 specification

=head1 VERSION

version 0.004

=head1 SYNOPSIS

=head1 DESCRIPTION

This module attempts to make an object behave like a JSON API object as defined
by L<jsonapi.org>. This object adheres to the v1 specification

=head1 ATTRIBUTES

=head1 METHODS

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
