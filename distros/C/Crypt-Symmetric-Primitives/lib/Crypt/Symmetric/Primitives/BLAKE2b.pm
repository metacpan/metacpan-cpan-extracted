package Crypt::Symmetric::Primitives::BLAKE2b;

use 5.010;
use strict;
use warnings;

our $VERSION = '0.03';

use Crypt::Symmetric::Primitives ();

1;

__END__

=head1 NAME

Crypt::Symmetric::Primitives::BLAKE2b - BLAKE2b over data that arrives in pieces

=head1 VERSION

Version 0.03

=head1 SYNOPSIS

    use Crypt::Symmetric::Primitives::BLAKE2b;

    my $hash = Crypt::Symmetric::Primitives::BLAKE2b->new;
    while (read $fh, my $chunk, 65536) {
        $hash->add($chunk);
    }
    my $digest = $hash->digest;

    my $tag = Crypt::Symmetric::Primitives::BLAKE2b->new(bytes => 32, key => $key)
        ->add($header, $body)
        ->hexdigest;

=head1 DESCRIPTION

BLAKE2b as RFC 7693 defines it, for input too large or too scattered to hold
as one string. For a string already in hand
L<Crypt::Symmetric::Primitives/blake2b> is shorter.

Everything given to an object is bytes. A string holding a character above
255 croaks.

=head1 METHODS

=head2 new

    my $hash = Crypt::Symmetric::Primitives::BLAKE2b->new(%options);

Options, all optional:

=over 4

=item bytes

The length of the digest, 1 to 64. The default is 64. The length is part of
what is hashed: 32 bytes is not the first half of 64.

=item key

Up to 64 bytes. With a key the digest is a message authentication code.

=item salt

Up to 16 bytes, padded with zero bytes.

=item personal

Up to 16 bytes, padded with zero bytes. Two digests of the same input under
different personalisation strings are unrelated, which is how one key is
turned into several.

=back

An unknown option croaks, and so does a value out of range.

=head2 add

    $hash->add($data, ...);

Hashes each argument in turn and returns the object, so that calls can be
strung together. How the input is cut into calls makes no difference to the
digest. Every argument is read before any is hashed: when one of them cannot
be, nothing has been added.

An object belongs to the thread it was made in. A new thread gets a copy of
its own. One shared between threads is refused.

=head2 digest

    my $bytes = $hash->digest;

The digest of everything added so far, as bytes. The object is left as it
was: more can be added, and a later C<digest> covers all of it.

=head2 hexdigest

The same as lowercase hexadecimal.

=head1 SEE ALSO

L<Crypt::Symmetric::Primitives>

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
