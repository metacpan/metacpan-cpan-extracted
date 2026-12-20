package JSON::API::v1::Roles::Links;
our $VERSION = '0.004';
# ABSTRACT: A role that implements the default links object

use v5.26;
use Object::Pad;

role JSON::API::v1::Roles::Links;
use Carp qw(croak);

field $links :reader :param = undef;

method has_links {
    return 1 if $links;
    return 0;
}

1;

__END__

=pod

=encoding UTF-8

=head1 NAME

JSON::API::v1::Roles::Links - A role that implements the default links object

=head1 VERSION

version 0.004

=head1 SYNOPSIS

=head1 DESCRIPTION

This role makes sure that you never have to implement a links attributes.

=head1 AUTHOR

Wesley Schwengle <waterkip@cpan.org>

=head1 COPYRIGHT AND LICENSE

This software is Copyright (c) 2020 by Wesley Schwengle.

This is free software, licensed under:

  The (three-clause) BSD License

=cut
