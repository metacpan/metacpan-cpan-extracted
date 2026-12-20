package JSON::API::v1::JSONAPI;
our $VERSION = '0.004';
# ABSTRACT: A JSON API jsonapi object

use v5.26;
use Object::Pad;

class JSON::API::v1::JSONAPI :does(JSON::API::v1::Roles::TO_JSON)
    :does(JSON::API::v1::Roles::MetaObject);
use Carp qw(croak);

field $version :param = '1.1';
field $ext     :param = undef;
field $profile :param = undef;

method version { $version }

method TO_JSON {
    return {
        version => "$version",
        defined $ext     ? (ext => [ map { "$_" } @$ext ])         : (),
        defined $profile ? (profile => [ map { "$_" } @$profile ]) : (),
        $self->has_meta_object ? (meta => $self->meta_object) : (),
    };
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::JSONAPI - A JSON API jsonapi object

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use JSON::API::v1::JSONAPI;
    my $object = JSON::API::v1::JSONAPI->new(
        meta => JSON::API::v1::MetaObject->new(),
    );

=head1 DESCRIPTION

This module implements a JSON API object as defined by L<jsonapi.org>. This
object adheres to the v1 specification.

The C<version> is the highest version of the specification supported and
defaults to C<1.1>. C<ext> and C<profile> are lists of URIs of the applied
extensions and profiles.

=head1 ATTRIBUTES

=head1 METHODS

=head1 SEE ALSO

=over

=item * L<https://jsonapi.org/format/#document-resource-objects>

=back

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
