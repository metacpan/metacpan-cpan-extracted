#!perl

use v5.24;
use warnings;

use Test2::V0;
use Test2::Require::Module 'Test::LeakTrace';

use HTTP::libsfparse qw( parse_dictionary parse_item );

# A field value stored as utf8 internally is downgraded into a private copy
# before it is parsed.  That copy must be released again, whether the parse
# succeeds, the value turns out to hold a wide character, or it is too large:
# a server that parses one such header per request must not grow.

# What releasing the copy must not change.

subtest 'ASCII' => sub {
    my $text  = 'a=1, b="x";q=:aGk=:, c=(1 2)';
    my $field = $text;
    my $bytes = parse_dictionary($field);

    utf8::upgrade($field);

    my $chars = parse_dictionary($field);

    is $chars, $bytes, 'a utf8-flagged field parses to the same structure';
    is $chars->[1][1][1], 'x', '... whose values outlive the call';
    ok utf8::is_utf8($field), '... and the input is still flagged';
    is $field, $text, '... and unmodified';
};

subtest 'wide characters refused' => sub {
    my $latin1 = "\"caf\x{e9}\"";
    utf8::upgrade($latin1);

    ok !eval { parse_item($latin1); 1 }, 'a character in U+0080..U+00FF is downgraded and is then a parse error';
    like $@, qr/parse error at offset 4\b/, '... reported at its byte offset';

    ok !eval { parse_item("\x{263a}"); 1 }, 'a wide character is refused';
    like $@, qr/must be a byte string/, '... with an explanation';

    my $big = 'x' x 40_000;

    ok !eval { parse_item($big); 1 }, 'an oversized byte string is refused';
    like $@, qr/field is too large/, '... as too large';

    utf8::upgrade($big);

    ok !eval { parse_item($big); 1 }, 'an oversized utf8-flagged string is refused';
    like $@, qr/field is too large/, '... as too large';
};

subtest 'input leaks' => sub {

    my $valid = 'a=1, b="x";q=:aGk=:, c=(1 2)';
    my $wide  = "a=1, \x{263a}";
    my $big   = 'x' x 40_000;

    my @case = (
        # The control: a byte string never had a copy made of it.
        [ 'a byte string that parses',                  $valid, 0, 1 ],
        [ 'a utf8-flagged string that parses',          $valid, 1, 1 ],
        [ 'a string refused for a wide character',      $wide,  0, 0 ],
        [ 'a utf8-flagged string refused as too large', $big,   1, 0 ],
    );

    for my $case (@case) {
        my ( $name, $input, $upgrade, $parses ) = @$case;

        utf8::upgrade($input) if $upgrade;

        # Check that the case takes the path it is named for.
        my $parsed = eval { parse_dictionary($input); 1 } ? 1 : 0;
        die "test is broken: '$name' parsed=$parsed\n" unless $parsed == $parses;

        my $call = sub { eval { parse_dictionary($input); 1 } };

        $call->();    # one-off allocations happen before counting

        is &Test::LeakTrace::leaked_count($call), 0, "$name: nothing is leaked";
    }

};

done_testing;
