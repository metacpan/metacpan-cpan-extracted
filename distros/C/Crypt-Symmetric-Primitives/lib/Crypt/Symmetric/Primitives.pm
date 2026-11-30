package Crypt::Symmetric::Primitives;

use 5.010;
use strict;
use warnings;

use Ex::Op;

our $VERSION = '0.02';

our (@EXPORT_OK, %EXPORT_TAGS);

BEGIN {
    %EXPORT_TAGS = (
        all => [qw(blake2b argon2id seal open_sealed random_bytes equal)],
    );
    @EXPORT_OK = @{ $EXPORT_TAGS{all} };
}

require XSLoader;
XSLoader::load('Crypt::Symmetric::Primitives', $VERSION);

1;

__END__

=head1 NAME

Crypt::Symmetric::Primitives - a hash, a password hash and a seal

=head1 VERSION

Version 0.02

=head1 SYNOPSIS

    use Crypt::Symmetric::Primitives qw(blake2b argon2id seal open_sealed random_bytes equal);

    my $digest = blake2b($data, 32);

    my $salt = random_bytes(16);
    my $key  = argon2id(password => $password, salt => $salt, memory => 65536, passes => 3);

    my $nonce  = random_bytes(24);
    my $sealed = seal($key, $nonce, $plaintext, $header);
    my $plain  = open_sealed($key, $nonce, $sealed, $header);

    print "same\n" if equal($tag, $stored);

=head1 DESCRIPTION

Crypt::Symmetric::Primitives is for three jobs.

Hashing some bytes. L</blake2b> gives a digest of 1 to 64 bytes, and with a
key gives one that only a holder of the key can make or check.
L<Crypt::Symmetric::Primitives::BLAKE2b> does the same for input that arrives
in pieces.

Turning a password into a key. L</argon2id> is slow and needs a set amount of
memory by design, so that guessing the password is expensive.

Sealing a message. L</seal> encrypts it under a key so that nothing in it can
be read or changed, and L</open_sealed> gives it back or refuses.

Beside those are the two things each of them needs: L</random_bytes> for a
salt, a nonce or a key, and L</equal> to compare a tag with one that was kept.

It links no library. What can be imported is in L</EXPORTS>. An extension
written in C can call all of it with no Perl call in between: see
L</CALLING FROM C>.

=head1 FUNCTIONS

=head2 blake2b

    my $digest = blake2b($data);
    my $digest = blake2b($data, $bytes);
    my $digest = blake2b($data, $bytes, $key);

The BLAKE2b hash of C<$data>, as RFC 7693 defines it, returned as bytes.

C<$bytes> is the length of the digest, 1 to 64, and 64 if it is left out or
undef. The length is part of what is hashed: a 32 byte digest is not the first
half of the 64 byte one.

C<$key> is up to 64 bytes. With a key the digest is a message authentication
code: only someone holding the key can make it or check it.

C<$data> and C<$key> are bytes. A string holding a character above 255 croaks.
Encode text first.

For input that arrives in pieces, or for a salt or a personalisation string,
see L<Crypt::Symmetric::Primitives::BLAKE2b>.

=head2 argon2id

    my $tag = argon2id(
        password => $password,
        salt     => $salt,
        memory   => 65536,
        passes   => 3,
        lanes    => 1,
        bytes    => 32,
        secret   => $secret,
        data     => $context,
    );

Argon2id version 1.3, as RFC 9106 defines it: a key or a password hash that is
slow to compute and needs a set amount of memory to compute at all, so that
guessing the password is expensive however much hardware is brought to it.
Returns the tag as bytes.

=over 4

=item password

Required. Any bytes, the empty string included.

=item salt

Required, at least 8 bytes. Use 16 random bytes, new for every password, and
store them beside the tag. A salt is not a secret.

=item memory

Required. Kibibytes, at least 8 for each lane. The whole amount is held for
the length of the call. It is rounded down to a multiple of four times the
number of lanes for use, but the number as given is part of what is hashed:
16 and 17 give two tags.

=item passes

Required, at least 1. How many times the memory is gone over.

=item lanes

1 to 16777215, and 1 if left out. Lanes are computed one after another, never
at once: the tag is the same as a threaded implementation gives, and four lanes
take as long as one lane over the same memory.

=item bytes

The length of the tag, 4 bytes to 1 MiB, and 32 if left out. The length is
part of what is hashed.

=item secret

Optional. A key mixed into the derivation that is kept apart from the stored
tag, so that the tag and salt alone are not enough to test a guess.

=item data

Optional. Context bound into the tag: the same password and salt under
different data give unrelated tags.

=back

Every value is bytes. A string holding a character above 255 croaks.

A missing or out of range option croaks naming it, and so does a name that is
not one of these. If the memory cannot be had the call croaks with
C<argon2id could not get N KiB of memory>, which a lower C<memory> cures.

B<The cost is taken as given. A caller who reads a cost from somewhere it does
not trust must bound it before it is passed here.> A cost is an instruction to
take that much memory and that much time.

RFC 9106 suggests 65536 KiB with 3 passes where memory is short, and 2 GiB
with 1 pass where it is not, each with 4 lanes. Either takes a noticeable part
of a second. Lanes are 1 here unless asked for, and another number of lanes is
another tag.

=head2 seal

    my $sealed = seal($key, $nonce, $plaintext);
    my $sealed = seal($key, $nonce, $plaintext, $data);

Encrypts C<$plaintext> with XChaCha20-Poly1305 and returns the ciphertext with
a 16 byte tag after it, so the result is 16 bytes longer than what went in.
Without the key nothing can be read from it, and nothing in it can be changed
without L</open_sealed> noticing.

C<$key> is 32 bytes. C<$nonce> is 24 bytes.

C<$data> is optional. It is not encrypted and is not part of the result, but
it is covered by the tag: C<open_sealed> must be given the same bytes or it
refuses. Use it for a header that has to stay readable and must not be
swapped for another.

B<A key and nonce pair must seal one message and never a second.> Two messages
sealed under the same pair give away both of them and let tags be forged.
Nothing here stops it. 24 random bytes for each message is enough: the chance
of two alike is negligible however many are sealed.

What is sealed is as long as what went in. The length is not hidden.

=head2 open_sealed

    my $plaintext = open_sealed($key, $nonce, $sealed);
    my $plaintext = open_sealed($key, $nonce, $sealed, $data);

The plaintext, or undef.

Undef means the tag did not match: the key, the nonce or the data is not the
one it was sealed with, or the sealed bytes have been changed, cut short or
added to. Those cases cannot be told apart and nothing is decrypted in any of
them.

B<An empty plaintext is the empty string, which is defined, so test the
result with C<defined> and never for truth.>

A key or nonce of the wrong length croaks, in both functions. That is a
mistake in the caller, not a failed check.

=head2 random_bytes

    my $bytes = random_bytes($n);

C<$n> bytes from the operating system, where C<$n> is 0 to 16777216. Use them
for a salt, a nonce or a key.

The source is C<getrandom>, C<getentropy>, C<arc4random_buf>,
C</dev/urandom> or C<BCryptGenRandom>, whichever the build found first in
that order. If the source fails the call croaks. There is no weaker source to
fall back on.

=head2 equal

    print "same\n" if equal($tag, $stored);

Answers 1 when the two strings hold the same bytes. Otherwise it answers as
C<eq> does, with the empty string, which is false and is 0 as a number.

Use it wherever one of the two is a secret or is checked against one. C<eq>
stops at the first byte that differs, and how long it took says where that
was. Two strings of one length are read whole here, wherever they differ.

Two strings of different lengths are not equal, and that is answered at once.
A length is not a secret.

Both are bytes. A string holding a character above 255 croaks.

=head1 EXPORTS

Nothing is exported unless it is asked for.

    use Crypt::Symmetric::Primitives qw(blake2b seal open_sealed);
    use Crypt::Symmetric::Primitives qw(:all);

C<:all> is the six: C<blake2b>, C<argon2id>, C<seal>, C<open_sealed>,
C<random_bytes> and C<equal>.

Each can also be called by its full name, as
C<Crypt::Symmetric::Primitives::blake2b>, with nothing imported.

The importing is done by L<Ex::Op>, which takes what L<Exporter> takes: a
tag, a name left out with C<!>, a pattern, a version.

=head1 WHAT A FUNCTION TAKES

=head2 Bytes

Wherever data, a key, a salt, a nonce, a password or a secret is asked for,
it is a string of bytes. A string holding a character above 255 croaks with
perl's C<Wide character>, so encode text first. undef is the empty string,
with perl's usual warning.

An object that turns itself into a string is asked for it, once. Any other
reference croaks. Its text would be an address in memory, which as a password
is one nobody can give twice.

=head2 Whole numbers

Wherever a length or a cost is asked for, it is a whole number, and nothing is
rounded to make it one. C<32>, C<32.0>, C<'32'> and C<'32.0'> are 32. C<32.5>
is not a number here, nor is C<'32.00000000000000001'>, nor text with an
exponent in it, a word, the empty string, undef or a reference of any kind.
Each croaks. Where a number may be left out, undef leaves it out.

=head2 Names

A function that takes names and values croaks for a name it does not know
and for a list with a value missing. A name given twice counts once, the last
one standing. A value of undef is a name left out.

=head1 CALLING FROM C

An extension written in C can call the hash, the password hash and the seal
with no Perl call in between, and links nothing to do it. It compiles against
one header, F<symprim_abi.h>, which is installed with this module, and is
handed a table of functions when it loads.

Its F<Makefile.PL> finds the header through L<ExtUtils::Depends>:

    use ExtUtils::MakeMaker;
    use ExtUtils::Depends;

    my $pkg = ExtUtils::Depends->new('My::Module', 'Crypt::Symmetric::Primitives');

    WriteMakefile(
        NAME               => 'My::Module',
        VERSION_FROM       => 'lib/My/Module.pm',
        CONFIGURE_REQUIRES => { 'ExtUtils::Depends' => '0.404', 'Crypt::Symmetric::Primitives' => '0.01' },
        PREREQ_PM          => { 'Crypt::Symmetric::Primitives' => '0.01' },
        $pkg->get_makefile_vars,
    );

And this is the whole of its F<Module.xs>, with one function, which hashes
what it is given:

    #include "EXTERN.h"
    #include "perl.h"
    #include "XSUB.h"
    #include "symprim_abi.h"

    static const symprim_abi *SYMPRIM = NULL;

    MODULE = My::Module  PACKAGE = My::Module

    BOOT:
    {
        SV *at = eval_pv(Perl_form(aTHX_
            "require Crypt::Symmetric::Primitives;"
            " Crypt::Symmetric::Primitives::_abi_ptr(%lu, %lu)",
            (unsigned long)SYMPRIM_ABI_VERSION,
            (unsigned long)sizeof(symprim_abi)), TRUE);
        SYMPRIM = INT2PTR(const symprim_abi *, SvUV(at));
    }

    SV *
    fingerprint(data)
        SV *data
      PREINIT:
        STRLEN len;
        const char *bytes;
        unsigned char out[32];
      CODE:
        if (!SYMPRIM)
            croak("My::Module did not load");
        bytes = SvPVbyte(data, len);
        if ((SYMPRIM->blake2b)(out, sizeof out, bytes, len, NULL, 0) != SYMPRIM_ABI_OK)
            croak("fingerprint could not hash");
        RETVAL = newSVpvn((const char *)out, sizeof out);
      OUTPUT:
        RETVAL

The two numbers it asks with are the version of the table that its header has
and the size the table has in that header. Where this module's table is of an
earlier version, or is shorter, the call croaks naming both numbers and the
extension does not load. Any later table is handed over. The table only ever
grows at its end: a member is never taken out of it, moved or given another
meaning, and a release that adds one adds one to the version.

B<Every function that calls through the table tests the pointer first>, as
C<fingerprint> does. Perl is given all the functions of an extension before
its C<BOOT> block runs. So where the load is refused, the functions are still
there for a program that caught the refusal, and one that went through the
table then would follow a pointer that was never set. An extension with many
such functions can set the pointer, before it asks, to a table of its own
whose every member croaks, and then test nowhere.

The brackets in C<< (SYMPRIM->blake2b)(...) >> keep a member's name from
being read as a macro of the same name, which perl's own headers make of a
number of ordinary names.

Version 1 of the table has thirteen members:

    blake2b            a hash of 1 to 64 bytes, with a key or without
    blake2b_init       the same for input that comes in pieces, with a salt
    blake2b_update     and a personalisation, in a state that the caller
    blake2b_final      holds
    argon2id           a key or a password hash
    aead_seal          sealing with XChaCha20-Poly1305
    aead_open          and opening
    random_bytes       bytes from the system
    wipe               zero bytes that a compiler cannot leave out
    equal              whether two buffers are the same, in constant time
    lock_memory        keep bytes out of swap, where the system will
    unlock_memory      and let them go
    error_message      words for an answer

None takes anything of perl's and none calls Perl. None keeps a pointer after
it returns, and none frees one. A NULL where bytes are needed is refused. One
that makes something answers 0, or one of five numbers that the header names:
the caller's mistake, memory that could not be had, no random bytes, memory
that could not be locked, and a seal that does not open. The header says what
each takes and answers.

=head1 AUTHOR

LNATION <email@lnation.org>

=head1 BUGS

Please report any bugs or feature requests to
C<bug-crypt-symmetric-primitives at rt.cpan.org>, or through the web interface at
L<https://rt.cpan.org/NoAuth/ReportBug.html?Queue=Crypt-Symmetric-Primitives>.

=head1 SUPPORT

You can find documentation for this module with the perldoc command.

    perldoc Crypt::Symmetric::Primitives

=head1 LICENSE AND COPYRIGHT

This software is Copyright (c) 2026 by LNATION <email@lnation.org>.

This is free software, licensed under:

  The Artistic License 2.0 (GPL Compatible)

=cut
