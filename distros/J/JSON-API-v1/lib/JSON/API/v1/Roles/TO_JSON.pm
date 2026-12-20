package JSON::API::v1::Roles::TO_JSON;
our $VERSION = '0.004';
# ABSTRACT: A role for objects that can be encoded as JSON

use v5.26;
use Object::Pad;
use Carp qw(croak);

role JSON::API::v1::Roles::TO_JSON;

method TO_JSON;

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Roles::TO_JSON - A role for objects that can be encoded as JSON

=head1 VERSION

version 0.004

=head1 SYNOPSIS

    use Foo;

=head1 DESCRIPTION

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
