package Infisical::SDK::Types;

use strict;
use warnings;

use Type::Library -base, -declare => qw(
    NonEmptyString
    SecretValue
    SecretPath
    PositiveInteger
    WholeNumber
    Flag
    StringList
    SecretMetadata
    SiteUrl
    PositiveNumber
    UserAgent
);
use Type::Utils -all;
use Types::Standard qw(Any ArrayRef Bool Dict HasMethods Int Num Optional Str);

declare NonEmptyString, as Str, where { length }, message { 'must be a non-empty string' };

declare SecretValue, as Str, message { 'must be a string' };

declare SecretPath, as Str,
    where { m{\A/} },
    message { q{must be a folder path that starts with '/', such as '/' or '/backend'} };

declare PositiveInteger, as Int, where { $_ > 0 }, message { 'must be a positive integer' };

declare WholeNumber, as Int, where { $_ >= 0 }, message { 'must be zero or a positive integer' };

declare Flag, as Bool, message { 'must be a boolean' };

coerce Flag, from Any, via { $_ ? 1 : 0 };

declare StringList, as ArrayRef [NonEmptyString], message { 'must be an array reference of non-empty strings' };

declare SecretMetadata,
    as ArrayRef [
    Dict [
        key          => NonEmptyString,
        value        => Optional [Str],
        is_encrypted => Optional [Any],
    ]
    ],
    message { 'must be an array reference of hashes with a key and an optional value and is_encrypted' };

declare SiteUrl, as Str,
    where { m{\Ahttps?://[^/?#]}i },
    message { q{must be an http:// or https:// URL, such as 'https://app.infisical.com'} };

declare PositiveNumber, as Num, where { $_ > 0 }, message { 'must be a positive number' };

declare UserAgent, as HasMethods ['request'],
    message { q{must be an object with a 'request' method, such as an HTTP::Tiny instance} };

1;

__END__

=encoding utf8

=head1 NAME

Infisical::SDK::Types - Type constraints for Infisical::SDK arguments

=head1 DESCRIPTION

A L<Type::Library> of the constraints L<Infisical::SDK> uses to validate
method arguments. Each type carries the message shown to the caller when an
argument fails it. This module is internal; its types may change without
notice.

=head1 TYPES

=over 4

=item NonEmptyString

=item SecretValue

Any defined, non-reference string, including the empty string.

=item SecretPath

A folder path that starts with C</>.

=item PositiveInteger

=item WholeNumber

An integer that is zero or greater.

=item Flag

A boolean. Any value is coerced by its truthiness, so C<1>, C<0>,
C<JSON::PP::true> and the like all work.

=item StringList

An array reference of non-empty strings.

=item SecretMetadata

An array reference of C<< { key => ..., value => ..., is_encrypted => ... } >>
hashes.

=item SiteUrl

A URL that starts with C<http://> or C<https://> and names a host.

=item PositiveNumber

A number greater than zero.

=item UserAgent

An object with a C<request> method, such as an L<HTTP::Tiny> instance.

=back

=cut
