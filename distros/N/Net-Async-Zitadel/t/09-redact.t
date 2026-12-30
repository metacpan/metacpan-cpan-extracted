#!/usr/bin/env perl
use strict;
use warnings;

use Test::More;

use Net::Async::Zitadel::ErrorText ();

sub redact { Net::Async::Zitadel::ErrorText::redact(@_) }

# The time a redaction takes grows with the length of the text, not with the
# ways a run of characters could be read. The inputs are large and the limit
# is generous: it only ends a run that would never come back. A running regex
# is not interrupted by a perl handler, so the signal keeps its default.
{
    local $SIG{ALRM} = 'DEFAULT';
    alarm 30;
    my $run = '\\' x 2000;
    is redact($run . 'x', ('\\' x 1000) . 'y'), $run . 'x', 'a long run of backslashes';
    is redact(('a' x 5000) . 'b', ('a' x 100) . 'c'), ('a' x 5000) . 'b', 'a long run of one letter';
    is redact('%25' x 3000, ('%' x 500) . 'z'), '%25' x 3000, 'a long run of escapes';
    my $page = ('<p>\\\\\\\\ %41 &amp; ' x 3000) . 'the-secret';
    is redact($page, 'the-secret'), ('<p>\\\\\\\\ %41 &amp; ' x 3000) . '[redacted]', 'a large page';
    alarm 0;
}

# Secrets that overlap in the text are replaced as a whole.
is redact('x abcdefghi y', 'abcdef', 'defghi'), 'x [redacted] y', 'two overlapping secrets';
is redact('x abcabcab y', 'abcab'), 'x [redacted] y', 'a secret that overlaps itself';
is redact('abcdef', 'abcdef', 'cd'), '[redacted]', 'one secret inside another';
is redact('token t', 't', 'redacted'), '[redacted]oken [redacted]',
    'the replacement is not searched again';

# The forms a server can send a secret back in.
my $secret = "p\@ ss\\w\"r%d/+&\x{fc}";
my $bytes  = $secret;
utf8::encode($bytes);
my %form = (
    'as it is'         => $secret,
    'UTF-8 bytes'      => $bytes,
    'URL, form style'  => 'p%40+ss%5Cw%22r%25d%2F%2B%26%C3%BC',
    'URL, lower case'  => 'p%40%20ss%5cw%22r%25d%2f%2b%26%c3%bc',
    'URL, latin-1'     => 'p%40%20ss%5Cw%22r%25d%2F%2B%26%FC',
    'URL, partly'      => 'p@%20ss\\w"r%25d/+&%C3%BC',
    'JSON'             => "p\@ ss\\\\w\\\"r%d\\/+&\x{fc}",
    'JSON, \\u'        => 'p\\u0040 ss\\u005cw\\u0022r%d/+\\u0026\\u00fc',
    'HTML'             => "p\@ ss\\w&quot;r%d/+&amp;\x{fc}",
    'HTML, numeric'    => 'p&#64; ss&#x5C;w&#34;r%d/+&#38;&#252;',
);
for my $name (sort keys %form) {
    is redact("<$form{$name}>", $secret), '<[redacted]>', $name;
}

is redact('\\\\\\\\ and \\\\', '\\\\'), '[redacted] and [redacted]',
    'a secret of two backslashes, each occurrence';
is redact('a%25b', 'a%25b'), '[redacted]', 'a secret that looks URL-encoded';
is redact(undef, 'x'), undef, 'no text';
is redact('plain', undef, ''), 'plain', 'no secrets';

# Only the first 64 KiB are looked at and kept. Where that cuts the text, the
# end is shortened further, so that no beginning of a secret stays.
{
    my $limit = 64 * 1024;
    is length redact('x' x 200_000), $limit, 'a long text is cut';
    ok length redact('x' x 200_000, 'a-secret') <= $limit, 'and with a secret';
    is redact('x' x $limit, 'a-secret'), 'x' x $limit, 'a text of the limit is whole';

    my $umlauts = "\x{fc}" x 40;
    my %form = (
        'as it is'  => [ 'SECRET-abcdefghij', 'SECRET-abcdefghij' ],
        'URL'       => [ $umlauts, '%C3%BC' x 40 ],
        'JSON'      => [ $umlauts, '\\u00fc' x 40 ],
        'entities'  => [ $umlauts, '&#x00FC;' x 40 ],
    );
    for my $name (sort keys %form) {
        my ($secret, $sent) = @{ $form{$name} };
        for my $inside (1, 5, int(length($sent) / 2), length($sent) - 1) {
            my $text = ('x' x ($limit - $inside)) . $sent . ('y' x 100);
            unlike redact($text, $secret), qr/[^x\[\]redacted]/,
                "$name, $inside characters before the limit: no part of it stays";
        }
    }

    my $whole = ('x' x ($limit - 200)) . 'SECRET-abcdefghij' . ('y' x 1000);
    like redact($whole, 'SECRET-abcdefghij'), qr/x\[redacted\]y*\z/,
        'a whole secret near the limit is replaced';
}

done_testing;
