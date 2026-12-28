use v5.36;
use utf8;
use Test2::V0;
use Test2::Tools::FastCheck;

my $STRING_MATCHING = 'Test2::Tools::FastCheck::Arbitrary::StringMatching';

# Everything generated or shrunk by string_matching has to match the regex,
# according to the regex engine of Perl itself.

my @regexes = (
    qr/\A\z/,
    qr/\Aabc\z/,
    qr/^a|b$/,
    qr/x/,
    qr/^(?:a|bc|)$/,
    qr/^[a-c]{3}$/,
    qr/^[^a-y\d\s]$/,
    qr/^a{2,4}$/,
    qr/^a{3,}$/,
    qr/^a{0,}b?$/,
    qr/^.$/,
    qr/^.$/s,
    qr/^\w\W\d\D\s\S$/,
    qr/^\h\H\v\V$/,
    qr/^\R$/,
    qr/^\N$/,
    qr/^[\w.-]+\@[a-z]+\.(?:com|org)$/,
    qr/^\x41\x{263a}\101\o{102}\N{U+1F431}\cA\e$/,
    qr/^\t\n\r\f\a\0$/,
    qr/^\.\*\[\]\/\\$/,
    qr/^[\]\\\-a]$/,
    qr/^[]a]$/,
    qr/^[a\-z]$/,
    qr/^[+--]$/,
    qr/^[[:alpha:]][[:digit:]][[:^space:]]$/,
    qr/^[[:upper:]_-]+$/,
    qr/^\p{Lu}\p{Han}\P{L}$/,
    qr/^\p{Script=Greek}+$/,
    qr/^[\p{Hiragana}ー]+$/,
    qr/^\pL\p{^L}$/,
    qr/^(?<year>\d{4})-(?'month'\d{2})$/,
    qr/^(?|a(b)|c(d))$/,
    qr/^(a)(?:b)((c))$/,
    qr/^ a \s b   # comment
        [ ] c $/x,
    qr/^ [ a b ] $/xx,
    qr/^a(?#comment)b$/,
    qr/^a(?s).b$/,
    qr/^(?s:.)(?-s:.)$/,
    qr/^(?^:a.)$/s,
    qr/^(?^:a b)$/x,
    qr/^(?-x:a b)$/x,
    qr/^a$/m,
    qr/^a{ 1, 3 }$/,
    qr/^a{,3}$/,
    qr/^a+?b*?$/,
    qr/^(?:(?:a{2}){2}b)+$/,
    qr/^é+ü$/,
);

for my $regex (@regexes) {
    my $name = $regex =~ s/\n/\\n/gr;
    my $arb  = eval { fc->string_matching($regex) } or do {
        fail $name;
        diag $@;
        next;
    };

    ok lives {
        fc->assert(
            fc->property(
                $arb,
                fc->nat(9),
                sub ($s, $choice) {
                    die 'generated: ' . fc->stringify($s) . "\n" if $s !~ $regex;

                    my $current = $arb->generate(fc_random($choice), undef);

                    for (1 .. 15) {
                        my @shrunk =
                            $arb->shrink($current->value_, $current->context)->take(6)->to_list
                            or last;

                        for (@shrunk) {
                            die 'shrunk: ' . fc->stringify($_->value_) . "\n"
                                if $_->value_ !~ $regex;
                        }

                        $current = $shrunk[ $choice % @shrunk ];
                    }

                    return;
                }
            ),
            num_runs => 40
        );
    }, $name or diag $@;
}

sub fc_random ($seed) {
    return Test2::Tools::FastCheck::Random->new(
        Test2::Tools::FastCheck::Random::XorShift128Plus->new($seed)
    );
}

subtest 'length' => sub {
    ok !(grep { length > 5 }
        fc->sample(fc->string_matching(qr/^[a-z]*$/, max_length => 5), 300)), 'max_length';
    ok !(grep { length > 6 }
        fc->sample(fc->string_matching(qr/^(?:ab|cd)*$/, max_length => 6), 300)),
       'max_length with groups';

    # As many repetitions as max_length allows: most of the strings would be rejected with more.
    # As in fast-check, "*" does not take the length of what it repeats into account.
    for (
        [ 'a*', 5, '(a){0,5}' ],
        [ '(?:ab)*', 5, '((ab)){0,5}' ],
        [ 'a{3}', 5, '(a){3,3}' ],
        [ '(?:ab)+', 5, '((ab)){1,2}' ],
        [ '(?:ab){2,}', 7, '((ab)){2,3}' ],
        [ '(?:ab){1,3}', 6, '((ab)){1,3}' ],
        [ '(?:ab){1,3}', 5, '((ab)){1,2}' ],
        [ '(?:abc)?', 3, '((abc)){0,1}' ],
        [ '(?:abc)?', 2, '((abc)){0,0}' ],
        [ 'a{2}b*', 5, '(a){2,2}(b){0,3}' ],
        [ 'b*a{2}', 5, '(b){0,3}(a){2,2}' ],
        [ '(?:ab){2}c*', 7, '((ab)){2,2}(c){0,3}' ],
        [ '(?:a{2}b*){2}', 8, '(((a){2,2}(b){0,2})){2,2}' ],
        [ 'ab|c', 2, 'ab|c' ],
        [ 'ab|c', 1, 'c' ],
        [ 'c|ab', 1, 'c' ],
        [ 'ab|', 2, 'ab|' ],
        [ 'ab|', 1, '|' ],
        [ '|ab', 1, '|' ],
    ) {
        my ($pattern, $max_length, $expected) = @$_;

        my ($node)    = $STRING_MATCHING->can('parse_regex')->(qr/$pattern/);
        my ($clamped) = $STRING_MATCHING->can('_clamp')->($node, $max_length);
        is outline($clamped), $expected, "$pattern in $max_length characters";
    }
};

sub outline ($node) {
    return '' unless defined $node;
    my $type = $node->{type};
    return $node->{symbol} if $type eq 'char';
    return '(' . outline($node->{expression}) . ')' if $type eq 'group';
    return join '', map { outline($_) } @{ $node->{expressions} } if $type eq 'sequence';
    return outline($node->{left}) . '|' . outline($node->{right}) if $type eq 'disjunction';
    return '(' . outline($node->{expression}) . "){$node->{from},$node->{to}}";
}

subtest 'code points of the properties' => sub {
    my sub ranges_of ($negative, $name) {
        return $STRING_MATCHING->can('_property')->($negative, $name)->{ranges};
    }

    is ranges_of(0, 'ASCII_Hex_Digit'), [ [ 48, 57 ], [ 65, 70 ], [ 97, 102 ] ], 'only these ones';

    is ranges_of(1, 'ASCII_Hex_Digit'),
       [ [ 0, 47 ], [ 58, 64 ], [ 71, 96 ], [ 103, 0xd7ff ], [ 0xe000, 0x10ffff ] ],
       'the other ones, without the surrogates';

    is ranges_of(1, 'ASCII'), [ [ 128, 0xd7ff ], [ 0xe000, 0x10ffff ] ], 'without the first one';
    ok scalar(grep { $_->[0] == 0xaa && $_->[1] == 0xaa } @{ ranges_of(0, 'L') }), 'ranges of one';

    is $STRING_MATCHING->can('_posix_class')->('', 'alpha')->{ranges},
       [ [ 65, 90 ], [ 97, 122 ] ], 'a POSIX class';
};

subtest 'several lines' => sub {
    my sub samples ($regex) { fc->sample(fc->string_matching($regex), seed => 1) }

    is [ grep { $_ ne 'a' } samples(qr/^a$/) ], [], 'no other line without the flag m';
    my @texts = samples(qr/^a$/m);
    ok scalar(grep { /\n(?=a)/ } @texts), 'a line before';
    ok scalar(grep { /a\n/ } @texts), 'a line after';
};

subtest unsupported => sub {
    my %unsupported = (
        'the flag i'                 => [ qr/a/i, qr/(?i)a/, qr/(?i:a)/ ],
        'lookaheads and lookbehinds' => [ qr/a(?=b)/, qr/a(?!b)/, qr/(?<=a)b/, qr/(?<!a)b/ ],
        'backreferences'             => [ qr/(a)\1/, qr/(a)\g1/, qr/(?<x>a)\k<x>/ ],
        'possessive quantifiers'     => [ qr/a++b/ ],
        'the escape sequence \b'     => [ qr/a\b/ ],
    );

    for my $what (sort keys %unsupported) {
        like dies { fc->string_matching($_) },
             qr/^\Qfc->string_matching does not support $what\E.* at \Q$0\E line/, "$_"
                for @{ $unsupported{$what} };
    }

    like dies { fc->string_matching('a+') },
         qr/^fc->string_matching expects a regex built by qr/, 'a string';
};

done_testing;
